--------------------------------------------------------------------------------
-- Module Name: activation_sigmoid
-- Description: Sigmoid activation function (piecewise linear approximation)
--              Output = 1 / (1 + exp(-x)) ≈ piecewise linear
--              - Pipelined implementation (1 clock cycle latency)
--              - Supports Q4.11 fixed-point format
--              - Uses piecewise linear approximation for efficiency
--
-- Approximation regions:
--   x < -4:         output = 0
--   -4 <= x < -2:   output = 0.125 + 0.0625*x
--   -2 <= x < 2:    output = 0.5 + 0.125*x
--   2 <= x < 4:     output = 0.875 + 0.0625*x
--   x >= 4:         output = 1
--
-- Revision History:
--   v1.0 - Initial creation
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.fixed_point_pkg.all;

entity activation_sigmoid is
    generic (
        G_DATA_WIDTH : positive := 16  -- Q4.11
    );
    port (
        clk       : in  std_logic;
        rst       : in  std_logic;
        i_enable  : in  std_logic;
        i_data    : in  std_logic_vector(G_DATA_WIDTH-1 downto 0);
        o_data    : out std_logic_vector(G_DATA_WIDTH-1 downto 0);
        o_valid   : out std_logic
    );
end entity activation_sigmoid;

architecture rtl of activation_sigmoid is

    -- Threshold constants (Q4.11 format)
    constant C_NEG4 : signed(15 downto 0) := to_signed(-8192, 16);  -- -4.0
    constant C_NEG2 : signed(15 downto 0) := to_signed(-4096, 16);  -- -2.0
    constant C_POS2 : signed(15 downto 0) := to_signed(4096, 16);   -- +2.0
    constant C_POS4 : signed(15 downto 0) := to_signed(8192, 16);   -- +4.0

    -- Output constants
    constant C_ZERO  : signed(15 downto 0) := to_signed(0, 16);     -- 0.0
    constant C_ONE   : signed(15 downto 0) := to_signed(2048, 16);  -- 1.0
    constant C_HALF  : signed(15 downto 0) := to_signed(1024, 16);  -- 0.5
    constant C_0125  : signed(15 downto 0) := to_signed(256, 16);   -- 0.125
    constant C_0875  : signed(15 downto 0) := to_signed(1792, 16);  -- 0.875

    -- Slope constants (multiplied values)
    constant C_SLOPE_0625 : signed(15 downto 0) := to_signed(128, 16);  -- 0.0625
    constant C_SLOPE_125  : signed(15 downto 0) := to_signed(256, 16);  -- 0.125

    signal r_data_reg  : signed(G_DATA_WIDTH-1 downto 0);
    signal r_valid_reg : std_logic;

begin

    process(clk)
        variable v_input    : signed(15 downto 0);
        variable v_product  : signed(31 downto 0);
        variable v_scaled   : signed(15 downto 0);
        variable v_result   : signed(15 downto 0);
    begin
        if rising_edge(clk) then
            if rst = '1' then
                r_data_reg  <= (others => '0');
                r_valid_reg <= '0';
            elsif i_enable = '1' then
                v_input := signed(i_data);

                -- Piecewise linear sigmoid approximation
                if v_input < C_NEG4 then
                    -- Region 1: x < -4, output = 0
                    v_result := C_ZERO;

                elsif v_input < C_NEG2 then
                    -- Region 2: -4 <= x < -2, output = 0.125 + 0.0625*x
                    v_product := v_input * C_SLOPE_0625;
                    v_scaled := resize(shift_right(v_product, 11), 16);
                    v_result := C_0125 + v_scaled;
                    -- Saturate
                    if v_result < C_ZERO then
                        v_result := C_ZERO;
                    elsif v_result > C_ONE then
                        v_result := C_ONE;
                    end if;

                elsif v_input < C_POS2 then
                    -- Region 3: -2 <= x < 2, output = 0.5 + 0.125*x
                    v_product := v_input * C_SLOPE_125;
                    v_scaled := resize(shift_right(v_product, 11), 16);
                    v_result := C_HALF + v_scaled;
                    -- Saturate
                    if v_result < C_ZERO then
                        v_result := C_ZERO;
                    elsif v_result > C_ONE then
                        v_result := C_ONE;
                    end if;

                elsif v_input < C_POS4 then
                    -- Region 4: 2 <= x < 4, output = 0.875 + 0.0625*x
                    v_product := v_input * C_SLOPE_0625;
                    v_scaled := resize(shift_right(v_product, 11), 16);
                    v_result := C_0875 + v_scaled;
                    -- Saturate
                    if v_result < C_ZERO then
                        v_result := C_ZERO;
                    elsif v_result > C_ONE then
                        v_result := C_ONE;
                    end if;

                else
                    -- Region 5: x >= 4, output = 1
                    v_result := C_ONE;
                end if;

                r_data_reg  <= v_result;
                r_valid_reg <= '1';
            else
                r_valid_reg <= '0';
            end if;
        end if;
    end process;

    -- Output assignments
    o_data  <= std_logic_vector(r_data_reg);
    o_valid <= r_valid_reg;

end architecture rtl;
