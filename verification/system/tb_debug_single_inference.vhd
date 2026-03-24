--------------------------------------------------------------------------------
-- Single Inference Debug Testbench
-- Runs one inference and monitors progress
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

entity tb_debug_single_inference is
end entity tb_debug_single_inference;

architecture behavioral of tb_debug_single_inference is

    constant C_CLK_PERIOD : time := 10 ns;

    signal clk      : std_logic := '0';
    signal rst      : std_logic := '1';
    signal i_start  : std_logic := '0';
    signal o_done   : std_logic;
    signal o_ready  : std_logic;
    signal i_input  : std_logic_vector(192-1 downto 0);
    signal o_output : std_logic_vector(15 downto 0);
    signal o_valid  : std_logic;

    signal test_running : boolean := true;
    signal cycle_count  : integer := 0;
    signal inference_started : boolean := false;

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

    -- Set test input (all zeros for simplicity)
    i_input <= (others => '0');

    process(clk)
        variable v_line : line;
    begin
        if rising_edge(clk) then
            if rst = '0' then
                cycle_count <= cycle_count + 1;

                -- Print status every 10 cycles
                if cycle_count mod 10 = 0 then
                    write(v_line, string'("Cycle "));
                    write(v_line, cycle_count);
                    write(v_line, string'(": o_ready="));
                    write(v_line, std_logic'image(o_ready));
                    write(v_line, string'(" o_done="));
                    write(v_line, std_logic'image(o_done));
                    write(v_line, string'(" o_valid="));
                    write(v_line, std_logic'image(o_valid));
                    writeline(output, v_line);
                end if;

                -- Start inference after cycle 10
                if cycle_count = 10 and not inference_started then
                    i_start <= '1';
                    inference_started <= true;
                    write(v_line, string'("*** Starting inference at cycle "));
                    write(v_line, cycle_count);
                    write(v_line, string'(" ***"));
                    writeline(output, v_line);
                elsif cycle_count = 11 then
                    i_start <= '0';
                end if;

                -- Check for completion
                if o_done = '1' then
                    write(v_line, string'("*** Inference completed at cycle "));
                    write(v_line, cycle_count);
                    write(v_line, string'(" ***"));
                    writeline(output, v_line);
                    write(v_line, string'("Output value: "));
                    write(v_line, to_integer(signed(o_output)));
                    writeline(output, v_line);
                    test_running <= false;
                end if;

                -- Timeout after 500 cycles
                if cycle_count > 500 then
                    write(v_line, string'("TIMEOUT: Inference did not complete in 500 cycles"));
                    writeline(output, v_line);
                    report "TIMEOUT: inference too slow" severity error;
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
        report "Reset released";
        wait;
    end process;

end architecture behavioral;
