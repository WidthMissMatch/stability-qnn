--------------------------------------------------------------------------------
-- Module Name: layer_engine_1_32_parallel
-- Description: Optimized parallel version of layer_engine_1_32
--              Computes output in parallel (pipelined)
--
-- Architecture: 32 inputs → 1 output
--   Layer 2 (output layer) of fault detection QNN
--
-- Revision History:
--   v1.0 - Parallel implementation for simulation efficiency
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.fixed_point_pkg.all;

entity layer_engine_1_32_parallel is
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
end entity layer_engine_1_32_parallel;

architecture rtl of layer_engine_1_32_parallel is

    -- Input vector array
    type t_input_array is array (0 to 31) of signed(G_DATA_WIDTH-1 downto 0);
    signal s_input_vec : t_input_array;

    -- Weight array
    type t_weight_array is array (0 to 31) of signed(G_DATA_WIDTH-1 downto 0);
    signal s_weights : t_weight_array;

    -- Bias
    signal s_bias : signed(G_DATA_WIDTH-1 downto 0);

    -- Output registers
    signal r_output : signed(G_DATA_WIDTH-1 downto 0);
    signal r_valid  : std_logic;
    signal r_done   : std_logic;

begin

    -- Extract inputs
    gen_input: for i in 0 to 31 generate
        s_input_vec(i) <= signed(i_input((i+1)*G_DATA_WIDTH-1 downto i*G_DATA_WIDTH));
    end generate;

    -- Extract weights
    gen_weights: for i in 0 to 31 generate
        s_weights(i) <= signed(i_weights((i+1)*G_DATA_WIDTH-1 downto i*G_DATA_WIDTH));
    end generate;

    -- Extract bias
    s_bias <= signed(i_bias);

    -- Parallel computation process (pipelined with 3 stages)
    process(clk)
        variable v_accum   : signed(31 downto 0);
        variable v_temp    : signed(G_DATA_WIDTH-1 downto 0);
        variable v_product : signed(31 downto 0);

        -- Pipeline stages
        variable v_stage1_valid : std_logic;
        variable v_stage2_valid : std_logic;
        variable v_stage3_valid : std_logic;
        variable v_stage2_accum : signed(G_DATA_WIDTH-1 downto 0);
    begin
        if rising_edge(clk) then
            if rst = '1' then
                r_output <= (others => '0');
                r_valid <= '0';
                r_done <= '0';
                v_stage1_valid := '0';
                v_stage2_valid := '0';
                v_stage3_valid := '0';

            else
                -- Stage 1: Compute MAC (dot product)
                if i_start = '1' and i_weights_loaded = '1' then
                    v_accum := (others => '0');
                    for i in 0 to 31 loop
                        v_product := s_input_vec(i) * s_weights(i);
                        v_accum := v_accum + v_product;
                    end loop;
                    v_stage1_valid := '1';
                else
                    v_stage1_valid := '0';
                end if;

                -- Stage 2: Add bias
                if v_stage1_valid = '1' then
                    -- Shift accumulator to align with bias (Q8.22 -> Q4.11)
                    v_temp := resize(shift_right(v_accum, 11), G_DATA_WIDTH);
                    v_stage2_accum := v_temp + s_bias;
                    v_stage2_valid := '1';
                else
                    v_stage2_valid := '0';
                end if;

                -- Stage 3: Apply sigmoid
                if v_stage2_valid = '1' then
                    r_output <= sigmoid_approx(v_stage2_accum);
                    v_stage3_valid := '1';
                else
                    v_stage3_valid := '0';
                end if;

                -- Output control
                r_valid <= v_stage3_valid;
                r_done  <= v_stage3_valid;
            end if;
        end if;
    end process;

    -- Output assignment
    o_output <= std_logic_vector(r_output);
    o_valid  <= r_valid;
    o_done   <= r_done;

end architecture rtl;
