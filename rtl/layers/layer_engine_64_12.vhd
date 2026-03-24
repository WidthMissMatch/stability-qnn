--------------------------------------------------------------------------------
-- Module Name: layer_engine_64_12_pipelined
-- Description: **PIPELINED** Neural network layer: 12 inputs -> 64 outputs
--              Implements: y = ReLU(W*x + b)
--              - 3-stage pipelined MAC for 100 MHz timing closure
--              - 12x64 weight matrix (768 total weights)
--              - Q4.11 fixed-point format
--
-- Pipeline Stages:
--   Stage 0: Read weight & input (address decode)
--   Stage 1: Register operands (maps to DSP48E1 AREG/BREG)
--   Stage 2: Multiply (maps to DSP48E1 MREG)
--   Stage 3: Accumulate (maps to DSP48E1 PREG/accumulator)
--
-- Timing: 12 inputs x 64 outputs x 1 cycle/MAC = 768 cycles per layer
--
-- Revision History:
--   v1.0 - Initial creation for stability_qnn
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.fixed_point_pkg.all;

entity layer_engine_64_12 is
    generic (
        G_DATA_WIDTH  : positive := 16;  -- Q4.11
        G_ACCUM_WIDTH : positive := 64;  -- Q16.47
        G_INPUT_SIZE  : positive := 12;
        G_OUTPUT_SIZE : positive := 64
    );
    port (
        clk         : in  std_logic;
        rst         : in  std_logic;

        -- Control
        i_start     : in  std_logic;
        o_done      : out std_logic;
        o_valid     : out std_logic;

        -- Input vector (12 elements)
        i_input     : in  std_logic_vector(G_INPUT_SIZE*G_DATA_WIDTH-1 downto 0);

        -- Weight loading interface
        i_weights_loaded : in std_logic;

        -- Output vector (64 elements)
        o_output    : out std_logic_vector(G_OUTPUT_SIZE*G_DATA_WIDTH-1 downto 0);

        -- Weight and bias memory interface
        -- Weights split by OUTPUT columns: a = cols 0-31, b = cols 32-63
        i_weights_a : in  std_logic_vector(12*32*G_DATA_WIDTH-1 downto 0);
        i_weights_b : in  std_logic_vector(12*32*G_DATA_WIDTH-1 downto 0);
        i_bias      : in  std_logic_vector(64*G_DATA_WIDTH-1 downto 0)
    );
end entity layer_engine_64_12;

architecture rtl of layer_engine_64_12 is

    -- FSM states
    type t_state is (
        IDLE,
        MAC_COMPUTE,
        PIPELINE_FLUSH,
        ADD_BIAS,
        OUTPUT_READY
    );
    signal r_state : t_state;

    -- Accumulators (64 outputs)
    type t_accum_array_64 is array (0 to 63) of signed(G_ACCUM_WIDTH-1 downto 0);
    signal r_accumulator : t_accum_array_64;

    -- Output storage
    type t_output_array_64 is array (0 to 63) of signed(G_DATA_WIDTH-1 downto 0);
    signal r_output : t_output_array_64;

    -- MAC counters
    signal r_input_counter  : unsigned(3 downto 0);  -- 0-11
    signal r_output_counter : unsigned(6 downto 0);  -- 0-63

    -- Input vector storage
    type t_input_array is array (0 to 11) of signed(G_DATA_WIDTH-1 downto 0);
    signal r_input_vec : t_input_array;

    --------------------------------------------------------------------------------
    -- Pipeline registers for DSP48E1 mapping
    --------------------------------------------------------------------------------
    signal r_pipe1_input  : signed(G_DATA_WIDTH-1 downto 0);
    signal r_pipe1_weight : signed(G_DATA_WIDTH-1 downto 0);
    signal r_pipe1_output_idx : integer range 0 to 63;
    signal r_pipe1_valid : std_logic;

    signal r_pipe2_product : signed(31 downto 0);
    signal r_pipe2_output_idx : integer range 0 to 63;
    signal r_pipe2_valid : std_logic;

    signal r_pipe3_product_ext : signed(G_ACCUM_WIDTH-1 downto 0);
    signal r_pipe3_output_idx : integer range 0 to 63;
    signal r_pipe3_valid : std_logic;

    signal r_flush_counter : unsigned(2 downto 0);
    signal r_accum_clear   : std_logic;

    attribute use_dsp : string;
    attribute use_dsp of r_pipe2_product : signal is "yes";

begin

    gen_input_extract: for i in 0 to 11 generate
        r_input_vec(i) <= signed(i_input((i+1)*G_DATA_WIDTH-1 downto i*G_DATA_WIDTH));
    end generate;

    --------------------------------------------------------------------------------
    -- Main FSM and Control Logic
    --------------------------------------------------------------------------------
    process(clk)
        variable v_bias : signed(G_DATA_WIDTH-1 downto 0);
        variable v_temp : signed(G_DATA_WIDTH-1 downto 0);
        variable v_weight_idx : integer;
        variable v_weight : signed(G_DATA_WIDTH-1 downto 0);
        variable v_output_idx : integer;
    begin
        if rising_edge(clk) then
            if rst = '1' then
                r_state <= IDLE;
                o_done <= '0';
                o_valid <= '0';
                r_input_counter <= (others => '0');
                r_output_counter <= (others => '0');
                r_output <= (others => (others => '0'));
                r_pipe1_valid <= '0';
                r_flush_counter <= (others => '0');
                r_accum_clear <= '1';

            else
                case r_state is
                    when IDLE =>
                        o_done <= '0';
                        o_valid <= '0';
                        r_pipe1_valid <= '0';
                        r_accum_clear <= '0';

                        if i_start = '1' and i_weights_loaded = '1' then
                            r_state <= MAC_COMPUTE;
                            r_input_counter <= (others => '0');
                            r_output_counter <= (others => '0');
                            r_accum_clear <= '1';
                        end if;

                    when MAC_COMPUTE =>
                        r_accum_clear <= '0';
                        -- Process one MAC per cycle: 12 inputs x 64 outputs = 768 MACs
                        v_output_idx := to_integer(r_output_counter);

                        if r_input_counter < 12 then
                            -- Determine which weight block (split by output columns)
                            if v_output_idx < 32 then
                                -- Use weights_a (outputs 0-31)
                                v_weight_idx := to_integer(r_input_counter) * 32 + v_output_idx;
                                v_weight := signed(i_weights_a((v_weight_idx+1)*G_DATA_WIDTH-1
                                                              downto v_weight_idx*G_DATA_WIDTH));
                            else
                                -- Use weights_b (outputs 32-63)
                                v_weight_idx := to_integer(r_input_counter) * 32 + (v_output_idx - 32);
                                v_weight := signed(i_weights_b((v_weight_idx+1)*G_DATA_WIDTH-1
                                                              downto v_weight_idx*G_DATA_WIDTH));
                            end if;

                            -- Pipeline Stage 1
                            r_pipe1_input <= r_input_vec(to_integer(r_input_counter));
                            r_pipe1_weight <= v_weight;
                            r_pipe1_output_idx <= v_output_idx;
                            r_pipe1_valid <= '1';

                            r_input_counter <= r_input_counter + 1;

                        else
                            -- Finished all 12 inputs for current output
                            r_pipe1_valid <= '0';

                            if r_output_counter < 63 then
                                r_output_counter <= r_output_counter + 1;
                                r_input_counter <= (others => '0');
                            else
                                -- All MACs complete
                                r_state <= PIPELINE_FLUSH;
                                r_flush_counter <= (others => '0');
                            end if;
                        end if;

                    when PIPELINE_FLUSH =>
                        r_pipe1_valid <= '0';

                        if r_flush_counter < 3 then
                            r_flush_counter <= r_flush_counter + 1;
                        else
                            r_state <= ADD_BIAS;
                            r_output_counter <= (others => '0');
                        end if;

                    when ADD_BIAS =>
                        if r_output_counter < 64 then
                            v_output_idx := to_integer(r_output_counter);

                            v_bias := signed(i_bias((v_output_idx+1)*G_DATA_WIDTH-1
                                                   downto v_output_idx*G_DATA_WIDTH));

                            -- Match parallel: truncate to 32-bit, shift right by 11, resize to 16-bit
                            v_temp := resize(shift_right(resize(r_accumulator(v_output_idx), 32), C_FRAC_BITS), G_DATA_WIDTH);
                            v_temp := v_temp + v_bias;

                            -- Apply ReLU
                            if v_temp < 0 then
                                r_output(v_output_idx) <= (others => '0');
                            else
                                r_output(v_output_idx) <= v_temp;
                            end if;

                            r_output_counter <= r_output_counter + 1;
                        else
                            r_state <= OUTPUT_READY;
                        end if;

                    when OUTPUT_READY =>
                        o_valid <= '1';
                        o_done <= '1';
                        if i_start = '0' then
                            r_state <= IDLE;
                        end if;

                    when others =>
                        r_state <= IDLE;

                end case;
            end if;
        end if;
    end process;

    --------------------------------------------------------------------------------
    -- Pipelined Multiply-Accumulate Datapath
    --------------------------------------------------------------------------------
    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                r_pipe2_product <= (others => '0');
                r_pipe2_output_idx <= 0;
                r_pipe2_valid <= '0';
                r_pipe3_product_ext <= (others => '0');
                r_pipe3_output_idx <= 0;
                r_pipe3_valid <= '0';
            else
                -- Clear accumulators when requested by FSM
                if r_accum_clear = '1' then
                    r_accumulator <= (others => (others => '0'));
                end if;

                -- Stage 2: Multiply
                if r_pipe1_valid = '1' then
                    r_pipe2_product <= r_pipe1_input * r_pipe1_weight;
                    r_pipe2_output_idx <= r_pipe1_output_idx;
                    r_pipe2_valid <= '1';
                else
                    r_pipe2_valid <= '0';
                end if;

                -- Stage 3: Extend
                if r_pipe2_valid = '1' then
                    r_pipe3_product_ext <= resize(r_pipe2_product, G_ACCUM_WIDTH);
                    r_pipe3_output_idx <= r_pipe2_output_idx;
                    r_pipe3_valid <= '1';
                else
                    r_pipe3_valid <= '0';
                end if;

                -- Accumulate
                if r_pipe3_valid = '1' then
                    r_accumulator(r_pipe3_output_idx) <=
                        r_accumulator(r_pipe3_output_idx) + r_pipe3_product_ext;
                end if;
            end if;
        end if;
    end process;

    gen_output_pack: for i in 0 to 63 generate
        o_output((i+1)*G_DATA_WIDTH-1 downto i*G_DATA_WIDTH) <= std_logic_vector(r_output(i));
    end generate;

end architecture rtl;
