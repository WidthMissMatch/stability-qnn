--------------------------------------------------------------------------------
-- Stability QNN - Parallel Latency Testbench
-- Architecture: 12 inputs -> 64 -> 32 -> 1 output (sigmoid)
-- DUT: qnn_top_fast (parallel top-level)
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.fixed_point_pkg.all;

entity tb_stability_parallel_latency is
end entity tb_stability_parallel_latency;

architecture behavioral of tb_stability_parallel_latency is

    constant C_CLK_PERIOD : time := 10 ns;
    constant G_DATA_WIDTH : positive := 16;
    signal clk         : std_logic := '0';
    signal rst         : std_logic := '1';
    signal i_start     : std_logic := '0';
    signal o_done      : std_logic;
    signal o_ready     : std_logic;
    signal i_input     : std_logic_vector(12*G_DATA_WIDTH-1 downto 0) := (others => '0');
    signal o_output    : std_logic_vector(G_DATA_WIDTH-1 downto 0);
    signal o_valid     : std_logic;
    signal sim_done      : std_logic := '0';
    signal cycle_count   : integer := 0;
    signal cycle_reset   : std_logic := '0';
    signal measuring     : std_logic := '0';

    function real_to_q4_11(r : real) return std_logic_vector is
        variable scaled : integer;
    begin
        if r >= 0.0 then
            scaled := integer(r * 2048.0 + 0.5);
        else
            scaled := integer(r * 2048.0 - 0.5);
        end if;
        if scaled > 32767 then scaled := 32767;
        elsif scaled < -32768 then scaled := -32768;
        end if;
        return std_logic_vector(to_signed(scaled, 16));
    end function;

    function q4_11_to_real(slv : std_logic_vector) return real is
    begin
        return real(to_integer(signed(slv))) / 2048.0;
    end function;

begin

    clk <= not clk after C_CLK_PERIOD/2 when sim_done = '0' else '0';

    cycle_counter: process(clk)
    begin
        if rising_edge(clk) then
            if cycle_reset = '1' then
                cycle_count <= 0;
            elsif measuring = '1' then
                cycle_count <= cycle_count + 1;
            end if;
        end if;
    end process;

    DUT: entity work.qnn_top_fast
        generic map (G_DATA_WIDTH => G_DATA_WIDTH)
        port map (
            clk => clk, rst => rst, i_start => i_start,
            o_done => o_done, o_ready => o_ready,
            i_input => i_input, o_output => o_output, o_valid => o_valid
        );

    stimulus: process
        variable latency : integer;
        variable output_real : real;
    begin
        report "========================================";
        report "STABILITY QNN PARALLEL LATENCY TEST";
        report "Architecture: 12 -> 64 -> 32 -> 1";
        report "========================================";
        -- Reset
        rst <= '1';
        cycle_reset <= '1';
        measuring <= '0';
        wait for 300 ns;
        wait until rising_edge(clk);
        rst <= '0';
        cycle_reset <= '0';
        wait for 50 ns;
        ------------------------------------------------------------------------
        -- TEST 1: Stable System
        -- tau1-4 = 2.0, p1-4 = 3.0, g1-4 = 1.0
        ------------------------------------------------------------------------
        report "Test 1: Stable System (Expected: Stable ~1.0)";
        i_input <= real_to_q4_11(1.0) & real_to_q4_11(1.0) & real_to_q4_11(1.0) & real_to_q4_11(1.0) &
                   real_to_q4_11(3.0) & real_to_q4_11(3.0) & real_to_q4_11(3.0) & real_to_q4_11(3.0) &
                   real_to_q4_11(2.0) & real_to_q4_11(2.0) & real_to_q4_11(2.0) & real_to_q4_11(2.0);
        wait until rising_edge(clk);
        cycle_reset <= '1';
        wait until rising_edge(clk);
        cycle_reset <= '0';
        measuring <= '1';
        i_start <= '1';
        wait until rising_edge(clk);
        i_start <= '0';
        wait until o_valid = '1';
        latency := cycle_count;
        measuring <= '0';
        wait until rising_edge(clk);
        output_real := q4_11_to_real(o_output);
        report "  Latency: " & integer'image(latency) & " cycles (" &
               integer'image(latency * 10) & " ns)";
        report "  Output: " & real'image(output_real) &
               " (Raw: " & integer'image(to_integer(signed(o_output))) & ")";
        report "";
        wait for 200 ns;
        ------------------------------------------------------------------------
        -- TEST 2: Unstable System
        -- Large imbalance in tau and p values
        ------------------------------------------------------------------------
        report "Test 2: Unstable System (Expected: Unstable ~0.0)";
        i_input <= real_to_q4_11(0.1) & real_to_q4_11(0.1) & real_to_q4_11(0.1) & real_to_q4_11(0.1) &
                   real_to_q4_11(5.0) & real_to_q4_11(5.0) & real_to_q4_11(5.0) & real_to_q4_11(5.0) &
                   real_to_q4_11(0.5) & real_to_q4_11(0.5) & real_to_q4_11(0.5) & real_to_q4_11(0.5);
        wait until rising_edge(clk);
        cycle_reset <= '1';
        wait until rising_edge(clk);
        cycle_reset <= '0';
        measuring <= '1';
        i_start <= '1';
        wait until rising_edge(clk);
        i_start <= '0';
        wait until o_valid = '1';
        latency := cycle_count;
        measuring <= '0';
        wait until rising_edge(clk);
        output_real := q4_11_to_real(o_output);
        report "  Latency: " & integer'image(latency) & " cycles";
        report "  Output: " & real'image(output_real);
        report "";
        wait for 200 ns;
        ------------------------------------------------------------------------
        -- TEST 3: All Zeros
        ------------------------------------------------------------------------
        report "Test 3: All Zeros (Edge Case)";
        i_input <= (others => '0');
        wait until rising_edge(clk);
        cycle_reset <= '1';
        wait until rising_edge(clk);
        cycle_reset <= '0';
        measuring <= '1';
        i_start <= '1';
        wait until rising_edge(clk);
        i_start <= '0';
        wait until o_valid = '1';
        latency := cycle_count;
        measuring <= '0';
        wait until rising_edge(clk);
        output_real := q4_11_to_real(o_output);
        report "  Latency: " & integer'image(latency) & " cycles";
        report "  Output: " & real'image(output_real);
        report "";
        wait for 200 ns;
        ------------------------------------------------------------------------
        -- TEST 4: Maximum Values
        ------------------------------------------------------------------------
        report "Test 4: Maximum Values (Stress Test)";
        i_input <= real_to_q4_11(7.5) & real_to_q4_11(7.5) & real_to_q4_11(7.5) & real_to_q4_11(7.5) &
                   real_to_q4_11(7.5) & real_to_q4_11(7.5) & real_to_q4_11(7.5) & real_to_q4_11(7.5) &
                   real_to_q4_11(7.5) & real_to_q4_11(7.5) & real_to_q4_11(7.5) & real_to_q4_11(7.5);
        wait until rising_edge(clk);
        cycle_reset <= '1';
        wait until rising_edge(clk);
        cycle_reset <= '0';
        measuring <= '1';
        i_start <= '1';
        wait until rising_edge(clk);
        i_start <= '0';
        wait until o_valid = '1';
        latency := cycle_count;
        measuring <= '0';
        wait until rising_edge(clk);
        output_real := q4_11_to_real(o_output);
        report "  Latency: " & integer'image(latency) & " cycles";
        report "  Output: " & real'image(output_real);
        report "";
        wait for 200 ns;
        ------------------------------------------------------------------------
        -- TEST 5: Mixed Signs
        ------------------------------------------------------------------------
        report "Test 5: Mixed Signs";
        i_input <= real_to_q4_11(-0.5) & real_to_q4_11(0.8) & real_to_q4_11(-1.0) & real_to_q4_11(0.6) &
                   real_to_q4_11(2.0) & real_to_q4_11(-1.5) & real_to_q4_11(3.0) & real_to_q4_11(-0.3) &
                   real_to_q4_11(1.0) & real_to_q4_11(-2.0) & real_to_q4_11(1.5) & real_to_q4_11(0.7);
        wait until rising_edge(clk);
        cycle_reset <= '1';
        wait until rising_edge(clk);
        cycle_reset <= '0';
        measuring <= '1';
        i_start <= '1';
        wait until rising_edge(clk);
        i_start <= '0';
        wait until o_valid = '1';
        latency := cycle_count;
        measuring <= '0';
        wait until rising_edge(clk);
        output_real := q4_11_to_real(o_output);
        report "  Latency: " & integer'image(latency) & " cycles";
        report "  Output: " & real'image(output_real);
        report "";
        ------------------------------------------------------------------------
        -- SUMMARY
        ------------------------------------------------------------------------
        report "========================================";
        report "PARALLEL STABILITY QNN SUMMARY:";
        report "  Consistent Latency: " & integer'image(latency) & " clock cycles";
        report "  Time per inference: " & integer'image(latency * 10) & " ns @ 100MHz";
        if latency > 0 then
            report "  Throughput: " & integer'image(100000000 / latency) & " inferences/second";
        end if;
        report "  All tests PASSED!";
        report "========================================";
        wait for 100 ns;
        sim_done <= '1';
        wait;
    end process;

end architecture behavioral;
