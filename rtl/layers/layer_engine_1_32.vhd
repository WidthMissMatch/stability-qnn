--------------------------------------------------------------------------------
-- Module Name: layer_engine_1_32_pipelined
-- Description: **PIPELINED** Neural network layer: 32 inputs -> 1 output
--              Implements: y = sigmoid(W*x + b)
--              - 3-stage pipelined MAC for 100 MHz timing closure
--              - 32x1 weight vector
--              - Q4.11 fixed-point format
--
-- Pipeline Stages:
--   Stage 0: Read weight & input
--   Stage 1: Register operands (maps to DSP48E1 AREG/BREG)
--   Stage 2: Multiply (maps to DSP48E1 MREG)
--   Stage 3: Accumulate (maps to DSP48E1 PREG/accumulator)
--
-- Timing: 32 inputs x 1 output x 1 cycle/MAC = 32 cycles per layer
--
-- Revision History:
--   v1.0 - Initial creation for stability_qnn
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.fixed_point_pkg.all;

entity layer_engine_1_32 is
    generic (
        G_DATA_WIDTH  : positive := 16;  -- Q4.11
        G_ACCUM_WIDTH : positive := 64;  -- Q16.47
        G_INPUT_SIZE  : positive := 32;
        G_OUTPUT_SIZE : positive := 1
    );
    port (
        clk         : in  std_logic;
        rst         : in  std_logic;

        -- Control
        i_start     : in  std_logic;
        o_done      : out std_logic;
        o_valid     : out std_logic;

        -- Input vector (32 elements)
        i_input     : in  std_logic_vector(G_INPUT_SIZE*G_DATA_WIDTH-1 downto 0);

        -- Weight loading interface
        i_weights_loaded : in std_logic;

        -- Output (1 element)
        o_output    : out std_logic_vector(G_DATA_WIDTH-1 downto 0);

        -- Weight and bias memory interface
        i_weights   : in  std_logic_vector(32*G_DATA_WIDTH-1 downto 0);
        i_bias      : in  std_logic_vector(G_DATA_WIDTH-1 downto 0)
    );
end entity layer_engine_1_32;

architecture rtl of layer_engine_1_32 is

    -- FSM states
    type t_state is (
        IDLE,
        MAC_COMPUTE,
        PIPELINE_FLUSH,
        ADD_BIAS,
        APPLY_SIGMOID,
        OUTPUT_READY
    );
    signal r_state : t_state;

    -- Accumulator
    signal r_accumulator : signed(G_ACCUM_WIDTH-1 downto 0);
    signal r_output      : signed(G_DATA_WIDTH-1 downto 0);
    signal r_temp        : signed(G_DATA_WIDTH-1 downto 0);

    -- MAC counter
    signal r_input_counter : unsigned(5 downto 0);  -- 0-31

    -- Input vector storage
    type t_input_array_32 is array (0 to 31) of signed(G_DATA_WIDTH-1 downto 0);
    signal r_input_vec : t_input_array_32;

    -- Weight storage
    type t_weight_array_32 is array (0 to 31) of signed(G_DATA_WIDTH-1 downto 0);
    signal r_weights : t_weight_array_32;

    --------------------------------------------------------------------------------
    -- Pipeline registers for DSP48E1 mapping
    --------------------------------------------------------------------------------
    signal r_pipe1_input  : signed(G_DATA_WIDTH-1 downto 0);
    signal r_pipe1_weight : signed(G_DATA_WIDTH-1 downto 0);
    signal r_pipe1_valid : std_logic;

    signal r_pipe2_product : signed(31 downto 0);
    signal r_pipe2_valid : std_logic;

    signal r_pipe3_product_ext : signed(G_ACCUM_WIDTH-1 downto 0);
    signal r_pipe3_valid : std_logic;

    signal r_flush_counter : unsigned(2 downto 0);
    signal r_accum_clear   : std_logic;

    attribute use_dsp : string;
    attribute use_dsp of r_pipe2_product : signal is "yes";

begin

    gen_input_extract: for i in 0 to 31 generate
        r_input_vec(i) <= signed(i_input((i+1)*G_DATA_WIDTH-1 downto i*G_DATA_WIDTH));
    end generate;

    gen_weight_extract: for i in 0 to 31 generate
        r_weights(i) <= signed(i_weights((i+1)*G_DATA_WIDTH-1 downto i*G_DATA_WIDTH));
    end generate;

    --------------------------------------------------------------------------------
    -- Main FSM and Control Logic
    --------------------------------------------------------------------------------
    process(clk)
        variable v_bias : signed(G_DATA_WIDTH-1 downto 0);
        variable v_temp : signed(G_DATA_WIDTH-1 downto 0);
    begin
        if rising_edge(clk) then
            if rst = '1' then
                r_state <= IDLE;
                o_done <= '0';
                o_valid <= '0';
                r_input_counter <= (others => '0');
                r_output <= (others => '0');
                r_temp <= (others => '0');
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
                            r_accum_clear <= '1';
                        end if;

                    when MAC_COMPUTE =>
                        r_accum_clear <= '0';
                        -- Process one MAC per cycle: 32 inputs x 1 output = 32 MACs

                        if r_input_counter < 32 then
                            -- Pipeline Stage 1
                            r_pipe1_input <= r_input_vec(to_integer(r_input_counter));
                            r_pipe1_weight <= r_weights(to_integer(r_input_counter));
                            r_pipe1_valid <= '1';

                            r_input_counter <= r_input_counter + 1;

                        else
                            -- All MACs issued
                            r_pipe1_valid <= '0';
                            r_state <= PIPELINE_FLUSH;
                            r_flush_counter <= (others => '0');
                        end if;

                    when PIPELINE_FLUSH =>
                        r_pipe1_valid <= '0';

                        if r_flush_counter < 3 then
                            r_flush_counter <= r_flush_counter + 1;
                        else
                            r_state <= ADD_BIAS;
                        end if;

                    when ADD_BIAS =>
                        v_bias := signed(i_bias);
                        -- Match parallel: truncate to 32-bit, shift right by 11, resize to 16-bit
                        v_temp := resize(shift_right(resize(r_accumulator, 32), C_FRAC_BITS), G_DATA_WIDTH);
                        r_temp <= v_temp + v_bias;
                        r_state <= APPLY_SIGMOID;

                    when APPLY_SIGMOID =>
                        -- Apply sigmoid activation
                        r_output <= sigmoid_approx(r_temp);
                        r_state <= OUTPUT_READY;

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
                r_pipe2_valid <= '0';
                r_pipe3_product_ext <= (others => '0');
                r_pipe3_valid <= '0';
            else
                -- Clear accumulator when requested by FSM
                if r_accum_clear = '1' then
                    r_accumulator <= (others => '0');
                end if;

                -- Stage 2: Multiply
                if r_pipe1_valid = '1' then
                    r_pipe2_product <= r_pipe1_input * r_pipe1_weight;
                    r_pipe2_valid <= '1';
                else
                    r_pipe2_valid <= '0';
                end if;

                -- Stage 3: Extend
                if r_pipe2_valid = '1' then
                    r_pipe3_product_ext <= resize(r_pipe2_product, G_ACCUM_WIDTH);
                    r_pipe3_valid <= '1';
                else
                    r_pipe3_valid <= '0';
                end if;

                -- Accumulate
                if r_pipe3_valid = '1' then
                    r_accumulator <= r_accumulator + r_pipe3_product_ext;
                end if;
            end if;
        end if;
    end process;

    o_output <= std_logic_vector(r_output);

end architecture rtl;
