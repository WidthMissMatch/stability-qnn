--------------------------------------------------------------------------------
-- Module Name: activation_relu
-- Description: ReLU (Rectified Linear Unit) activation function
--              Output = max(0, input)
--              - Pipelined implementation (1 clock cycle latency)
--              - Supports Q4.11 fixed-point format
--
-- Revision History:
--   v1.0 - Initial creation
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.fixed_point_pkg.all;

entity activation_relu is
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
end entity activation_relu;

architecture rtl of activation_relu is

    signal r_data_reg  : signed(G_DATA_WIDTH-1 downto 0);
    signal r_valid_reg : std_logic;

begin

    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                r_data_reg  <= (others => '0');
                r_valid_reg <= '0';
            elsif i_enable = '1' then
                -- Apply ReLU: if negative, output 0, else output input
                if signed(i_data) < 0 then
                    r_data_reg <= (others => '0');
                else
                    r_data_reg <= signed(i_data);
                end if;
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
