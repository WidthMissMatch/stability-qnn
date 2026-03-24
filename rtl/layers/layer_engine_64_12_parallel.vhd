--------------------------------------------------------------------------------
-- Module Name: layer_engine_64_12_parallel
-- Description: Parallel layer engine: 12 inputs → 64 outputs
--              Implements: y = ReLU(W*x + b)
--              Optimized for simulation efficiency
--
-- Architecture: 12 inputs → 64 outputs
--   Layer 0 of stability QNN
--
-- Revision History:
--   v1.0 - Initial creation
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.fixed_point_pkg.all;

entity layer_engine_64_12_parallel is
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
        -- 12×64 weights split into two 12×32 blocks
        i_weights_a : in  std_logic_vector(12*32*G_DATA_WIDTH-1 downto 0);
        i_weights_b : in  std_logic_vector(12*32*G_DATA_WIDTH-1 downto 0);
        i_bias      : in  std_logic_vector(64*G_DATA_WIDTH-1 downto 0)
    );
end entity layer_engine_64_12_parallel;

architecture rtl of layer_engine_64_12_parallel is

    -- Input vector array
    type t_input_array is array (0 to 11) of signed(G_DATA_WIDTH-1 downto 0);
    signal s_input_vec : t_input_array;

    -- Weight arrays
    type t_weight_matrix is array (0 to 11, 0 to 63) of signed(G_DATA_WIDTH-1 downto 0);
    signal s_weights : t_weight_matrix;

    -- Bias array
    type t_bias_array is array (0 to 63) of signed(G_DATA_WIDTH-1 downto 0);
    signal s_bias : t_bias_array;

    -- Output registers
    type t_output_array is array (0 to 63) of signed(G_DATA_WIDTH-1 downto 0);
    signal r_output : t_output_array;
    signal r_valid  : std_logic;
    signal r_done   : std_logic;

begin

    -- Extract inputs
    gen_input: for i in 0 to 11 generate
        s_input_vec(i) <= signed(i_input((i+1)*G_DATA_WIDTH-1 downto i*G_DATA_WIDTH));
    end generate;

    -- Extract weights (combine weights_a and weights_b)
    gen_weights: for row in 0 to 11 generate
        gen_cols_a: for col in 0 to 31 generate
            s_weights(row, col) <= signed(i_weights_a((row*32 + col + 1)*G_DATA_WIDTH-1
                                                   downto (row*32 + col)*G_DATA_WIDTH));
        end generate;
        gen_cols_b: for col in 0 to 31 generate
            s_weights(row, col + 32) <= signed(i_weights_b((row*32 + col + 1)*G_DATA_WIDTH-1
                                                        downto (row*32 + col)*G_DATA_WIDTH));
        end generate;
    end generate;

    -- Extract biases
    gen_bias: for i in 0 to 63 generate
        s_bias(i) <= signed(i_bias((i+1)*G_DATA_WIDTH-1 downto i*G_DATA_WIDTH));
    end generate;

    -- Parallel computation process (pipelined)
    process(clk)
        type t_accum_array is array (0 to 63) of signed(31 downto 0);
        variable v_accum : t_accum_array;
        variable v_temp  : signed(G_DATA_WIDTH-1 downto 0);
        variable v_product : signed(31 downto 0);

        -- Pipeline stages
        variable v_stage1_valid : std_logic;
        variable v_stage2_valid : std_logic;
    begin
        if rising_edge(clk) then
            if rst = '1' then
                r_output <= (others => (others => '0'));
                r_valid <= '0';
                r_done <= '0';
                v_stage1_valid := '0';
                v_stage2_valid := '0';

            else
                -- Stage 1: Compute MAC operations
                if i_start = '1' and i_weights_loaded = '1' then
                    -- Compute all 64 outputs in parallel
                    for col in 0 to 63 loop
                        v_accum(col) := (others => '0');
                        for row in 0 to 11 loop
                            v_product := s_input_vec(row) * s_weights(row, col);
                            v_accum(col) := v_accum(col) + v_product;
                        end loop;
                    end loop;
                    v_stage1_valid := '1';
                else
                    v_stage1_valid := '0';
                end if;

                -- Stage 2: Add bias and ReLU
                if v_stage1_valid = '1' then
                    for col in 0 to 63 loop
                        -- Shift accumulator to align with bias (Q8.22 -> Q4.11)
                        v_temp := resize(shift_right(v_accum(col), 11), G_DATA_WIDTH);
                        v_temp := v_temp + s_bias(col);

                        -- Apply ReLU
                        if v_temp < 0 then
                            r_output(col) <= (others => '0');
                        else
                            r_output(col) <= v_temp;
                        end if;
                    end loop;
                    v_stage2_valid := '1';
                else
                    v_stage2_valid := '0';
                end if;

                -- Stage 3: Output
                r_valid <= v_stage2_valid;
                r_done  <= v_stage2_valid;
            end if;
        end if;
    end process;

    -- Output assignments
    gen_output: for i in 0 to 63 generate
        o_output((i+1)*G_DATA_WIDTH-1 downto i*G_DATA_WIDTH) <= std_logic_vector(r_output(i));
    end generate;

    o_valid <= r_valid;
    o_done  <= r_done;

end architecture rtl;
