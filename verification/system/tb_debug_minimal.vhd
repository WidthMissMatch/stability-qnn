--------------------------------------------------------------------------------
-- Minimal Debug Testbench
-- Tests if o_ready ever asserts and how long weight loading takes
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

entity tb_debug_minimal is
end entity tb_debug_minimal;

architecture behavioral of tb_debug_minimal is

    constant C_CLK_PERIOD : time := 10 ns;

    signal clk      : std_logic := '0';
    signal rst      : std_logic := '1';
    signal i_start  : std_logic := '0';
    signal o_done   : std_logic;
    signal o_ready  : std_logic;
    signal i_input  : std_logic_vector(192-1 downto 0) := (others => '0');
    signal o_output : std_logic_vector(15 downto 0);
    signal o_valid  : std_logic;

    signal test_running : boolean := true;
    signal cycle_count  : integer := 0;

begin

    clk <= not clk after C_CLK_PERIOD/2 when test_running else '0';

    DUT : entity work.qnn_top_fast
        generic map (G_DATA_WIDTH => 16)
        port map (
            clk      => clk,
            rst      => rst,
            i_start  => i_start,
            o_done   => o_done,
            o_ready  => o_ready,
            i_input  => i_input,
            o_output => o_output,
            o_valid  => o_valid
        );

    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '0' then
                cycle_count <= cycle_count + 1;

                if cycle_count mod 100 = 0 then
                    report "Cycle " & integer'image(cycle_count) & ": o_ready=" & std_logic'image(o_ready);
                end if;

                if o_ready = '1' then
                    report "*** o_ready asserted at cycle " & integer'image(cycle_count) & " ***";
                    test_running <= false;
                end if;

                if cycle_count > 10000 then
                    report "TIMEOUT: o_ready never asserted after 10000 cycles" severity error;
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
        report "Reset released, waiting for o_ready...";
        wait;
    end process;

end architecture behavioral;
