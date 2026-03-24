--------------------------------------------------------------------------------
-- Weight Loading Debug Testbench
-- Monitors when weight memory asserts weights_loaded
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

library work;
use work.fixed_point_pkg.all;

entity tb_debug_weights is
end entity tb_debug_weights;

architecture behavioral of tb_debug_weights is

    constant C_CLK_PERIOD : time := 10 ns;

    signal clk      : std_logic := '0';
    signal rst      : std_logic := '1';
    signal s_weights_loaded : std_logic;

    signal s_layer0_weights_a : std_logic_vector(12*32*16-1 downto 0);
    signal s_layer0_weights_b : std_logic_vector(12*32*16-1 downto 0);
    signal s_layer0_bias      : std_logic_vector(64*16-1 downto 0);
    signal s_layer2_weights_a : std_logic_vector(32*32*16-1 downto 0);
    signal s_layer2_weights_b : std_logic_vector(32*32*16-1 downto 0);
    signal s_layer2_bias      : std_logic_vector(32*16-1 downto 0);
    signal s_layer4_weights   : std_logic_vector(32*16-1 downto 0);
    signal s_layer4_bias      : std_logic_vector(16-1 downto 0);

    signal test_running : boolean := true;
    signal cycle_count  : integer := 0;

begin

    clk <= not clk after C_CLK_PERIOD/2 when test_running else '0';

    DUT : entity work.qnn_weight_memory
        generic map (G_DATA_WIDTH => 16)
        port map (
            clk                => clk,
            rst                => rst,
            o_layer0_weights_a => s_layer0_weights_a,
            o_layer0_weights_b => s_layer0_weights_b,
            o_layer0_bias      => s_layer0_bias,
            o_layer2_weights_a => s_layer2_weights_a,
            o_layer2_weights_b => s_layer2_weights_b,
            o_layer2_bias      => s_layer2_bias,
            o_layer4_weights   => s_layer4_weights,
            o_layer4_bias      => s_layer4_bias,
            o_weights_loaded   => s_weights_loaded
        );

    process(clk)
        variable v_line : line;
    begin
        if rising_edge(clk) then
            if rst = '0' then
                cycle_count <= cycle_count + 1;

                if cycle_count mod 10 = 0 then
                    write(v_line, string'("Cycle "));
                    write(v_line, cycle_count);
                    write(v_line, string'(": weights_loaded="));
                    write(v_line, std_logic'image(s_weights_loaded));
                    writeline(output, v_line);
                end if;

                if s_weights_loaded = '1' then
                    write(v_line, string'("*** weights_loaded asserted at cycle "));
                    write(v_line, cycle_count);
                    write(v_line, string'(" ***"));
                    writeline(output, v_line);
                    test_running <= false;
                end if;

                if cycle_count > 100 then
                    write(v_line, string'("TIMEOUT: weights_loaded never asserted after 100 cycles"));
                    writeline(output, v_line);
                    report "TIMEOUT: weight loading too slow" severity error;
                    test_running <= false;
                end if;
            end if;
        end if;
    end process;

    process
    begin
        rst <= '1';
        wait for 200 ns;
        rst <= '0';
        report "Reset released, monitoring weights_loaded...";
        wait;
    end process;

end architecture behavioral;
