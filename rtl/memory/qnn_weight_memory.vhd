--------------------------------------------------------------------------------
-- Module Name: qnn_weight_memory
-- Description: Weight and bias memory for Stability QNN
--              Provides weights and biases to layer engines
--              - Layer 0: 12×64 weights + 64 biases
--              - Layer 2: 64×32 weights + 32 biases
--              - Layer 4: 32×1 weights + 1 bias
--              - Uses VHDL package for weight storage
--
-- Revision History:
--   v1.0 - Initial creation
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.fixed_point_pkg.all;
use work.stability_weights_pkg.all;

entity qnn_weight_memory is
    generic (
        G_DATA_WIDTH : positive := 16  -- Q4.11
    );
    port (
        clk         : in  std_logic;
        rst         : in  std_logic;

        -- Layer 0 weights/biases output (12×64 + 64)
        o_layer0_weights_a : out std_logic_vector(12*32*G_DATA_WIDTH-1 downto 0);
        o_layer0_weights_b : out std_logic_vector(12*32*G_DATA_WIDTH-1 downto 0);
        o_layer0_bias      : out std_logic_vector(64*G_DATA_WIDTH-1 downto 0);

        -- Layer 2 weights/biases output (64×32 + 32)
        o_layer2_weights_a : out std_logic_vector(32*32*G_DATA_WIDTH-1 downto 0);
        o_layer2_weights_b : out std_logic_vector(32*32*G_DATA_WIDTH-1 downto 0);
        o_layer2_bias      : out std_logic_vector(32*G_DATA_WIDTH-1 downto 0);

        -- Layer 4 weights/biases output (32×1 + 1)
        o_layer4_weights   : out std_logic_vector(32*G_DATA_WIDTH-1 downto 0);
        o_layer4_bias      : out std_logic_vector(G_DATA_WIDTH-1 downto 0);

        -- Status
        o_weights_loaded   : out std_logic
    );
end entity qnn_weight_memory;

architecture rtl of qnn_weight_memory is

    signal r_weights_loaded : std_logic;

begin

    -- Layer 0 weights packing (12×64 split into two 12×32 blocks)
    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                r_weights_loaded <= '0';
            else
                -- Pack Layer 0 weights A (first 32 columns)
                for row in 0 to 11 loop
                    for col in 0 to 31 loop
                        o_layer0_weights_a((row*32 + col + 1)*G_DATA_WIDTH-1 downto
                                          (row*32 + col)*G_DATA_WIDTH) <=
                            std_logic_vector(to_signed(C_LAYER0_WEIGHTS(row, col), G_DATA_WIDTH));
                    end loop;
                end loop;

                -- Pack Layer 0 weights B (second 32 columns)
                for row in 0 to 11 loop
                    for col in 0 to 31 loop
                        o_layer0_weights_b((row*32 + col + 1)*G_DATA_WIDTH-1 downto
                                          (row*32 + col)*G_DATA_WIDTH) <=
                            std_logic_vector(to_signed(C_LAYER0_WEIGHTS(row, col + 32), G_DATA_WIDTH));
                    end loop;
                end loop;

                -- Pack Layer 0 biases
                for i in 0 to 63 loop
                    o_layer0_bias((i+1)*G_DATA_WIDTH-1 downto i*G_DATA_WIDTH) <=
                        std_logic_vector(to_signed(C_LAYER0_BIASES(i), G_DATA_WIDTH));
                end loop;

                -- Pack Layer 2 weights A (first 32 rows)
                for row in 0 to 31 loop
                    for col in 0 to 31 loop
                        o_layer2_weights_a((row*32 + col + 1)*G_DATA_WIDTH-1 downto
                                          (row*32 + col)*G_DATA_WIDTH) <=
                            std_logic_vector(to_signed(C_LAYER2_WEIGHTS(row, col), G_DATA_WIDTH));
                    end loop;
                end loop;

                -- Pack Layer 2 weights B (second 32 rows)
                for row in 0 to 31 loop
                    for col in 0 to 31 loop
                        o_layer2_weights_b((row*32 + col + 1)*G_DATA_WIDTH-1 downto
                                          (row*32 + col)*G_DATA_WIDTH) <=
                            std_logic_vector(to_signed(C_LAYER2_WEIGHTS(row + 32, col), G_DATA_WIDTH));
                    end loop;
                end loop;

                -- Pack Layer 2 biases
                for i in 0 to 31 loop
                    o_layer2_bias((i+1)*G_DATA_WIDTH-1 downto i*G_DATA_WIDTH) <=
                        std_logic_vector(to_signed(C_LAYER2_BIASES(i), G_DATA_WIDTH));
                end loop;

                -- Pack Layer 4 weights
                for i in 0 to 31 loop
                    o_layer4_weights((i+1)*G_DATA_WIDTH-1 downto i*G_DATA_WIDTH) <=
                        std_logic_vector(to_signed(C_LAYER4_WEIGHTS(i), G_DATA_WIDTH));
                end loop;

                -- Pack Layer 4 bias
                o_layer4_bias <= std_logic_vector(to_signed(C_LAYER4_BIAS, G_DATA_WIDTH));

                r_weights_loaded <= '1';
            end if;
        end if;
    end process;

    o_weights_loaded <= r_weights_loaded;

end architecture rtl;
