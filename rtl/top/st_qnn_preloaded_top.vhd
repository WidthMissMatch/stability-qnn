--------------------------------------------------------------------------------
-- Module Name:    st_qnn_preloaded_top
-- Description:    Stability QNN (12->64->32->1) with PRE-LOADED weights
--                 driving compute_subsystem_32x32 (1024-DSP MAC array) directly
--                 via parallel I/O.  No serial weight loading overhead.
--
-- Tiling Strategy (5 tiles):
--   Tile 0: L1a  32x12 (outputs 0-31,  12 inputs)   -> layer1_buf(0..31)
--   Tile 1: L1b  32x12 (outputs 32-63, 12 inputs)   -> layer1_buf(32..63)
--   Tile 2: L2a  32x32 (outputs 0-31, inputs 0-31)   -> col_accum
--   Tile 3: L2b  32x32 (outputs 0-31, inputs 32-63)  -> layer2_buf (accumulated)
--   Tile 4: L3   1x32  (1 output, 32 inputs)          -> final output
--
-- Per tile: ~12 cycles (1 start + 10 MAC + 1 complete)
-- Total: 5 tiles x 12 = ~65 cycles input-to-output
--
-- Target Device:  Zynq UltraScale+ (ZCU106 - xczu7ev-ffvc1156-2-e)
-- VHDL Standard:  VHDL-2008
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.stability_weights_pkg.all;

entity st_qnn_preloaded_top is
    generic (
        G_DATA_WIDTH : positive := 16  -- Q4.11
    );
    port (
        clk          : in  std_logic;
        rst          : in  std_logic;

        -- Control interface
        i_start      : in  std_logic;
        o_done       : out std_logic;
        o_ready      : out std_logic;

        -- Input vector (12 elements x 16 bits = 192 bits)
        i_input      : in  std_logic_vector(12*G_DATA_WIDTH-1 downto 0);

        -- Output (1 element x 16 bits)
        o_output     : out std_logic_vector(G_DATA_WIDTH-1 downto 0);
        o_valid      : out std_logic;

        -- Cycle counter
        o_cycle_count : out std_logic_vector(31 downto 0)
    );
end entity st_qnn_preloaded_top;

architecture rtl of st_qnn_preloaded_top is

    attribute DONT_TOUCH : string;

    constant C_ACCUM_WIDTH : positive := 64;
    constant TILE          : positive := 32;

    ---------------------------------------------------------------------------
    -- Types
    ---------------------------------------------------------------------------
    type t_weight_array is array (0 to 31, 0 to 31) of
        std_logic_vector(G_DATA_WIDTH-1 downto 0);
    type t_vec_array is array (0 to 31) of
        std_logic_vector(G_DATA_WIDTH-1 downto 0);
    type t_res_array is array (0 to 31) of
        std_logic_vector(C_ACCUM_WIDTH-1 downto 0);

    ---------------------------------------------------------------------------
    -- Compute subsystem interface signals
    ---------------------------------------------------------------------------
    signal eng_start   : std_logic;
    signal eng_m_dim   : std_logic_vector(5 downto 0);
    signal eng_k_dim   : std_logic_vector(5 downto 0);
    signal eng_done    : std_logic;
    signal eng_weights : t_weight_array;
    signal eng_inputs  : t_vec_array;
    signal eng_results : t_res_array;

    attribute DONT_TOUCH of eng_weights : signal is "TRUE";
    attribute DONT_TOUCH of eng_inputs  : signal is "TRUE";

    ---------------------------------------------------------------------------
    -- FSM
    ---------------------------------------------------------------------------
    type state_t is (ST_IDLE, ST_TILE_WAIT, ST_TILE_COMPLETE, ST_DONE);
    signal state : state_t := ST_IDLE;

    signal tile_idx : integer range 0 to 4 := 0;

    ---------------------------------------------------------------------------
    -- Layer buffers
    ---------------------------------------------------------------------------
    type t_layer_buf_64 is array (0 to 63) of signed(G_DATA_WIDTH-1 downto 0);
    type t_layer_buf_32 is array (0 to 31) of signed(G_DATA_WIDTH-1 downto 0);
    type t_accum_buf    is array (0 to 31) of signed(C_ACCUM_WIDTH-1 downto 0);

    signal input_buf  : t_layer_buf_32 := (others => (others => '0'));  -- 12 inputs padded to 32
    signal layer1_buf : t_layer_buf_64 := (others => (others => '0'));  -- L1 output (64)
    signal layer2_buf : t_layer_buf_32 := (others => (others => '0'));  -- L2 output (32)
    signal col_accum  : t_accum_buf    := (others => (others => '0'));  -- accumulator

    ---------------------------------------------------------------------------
    -- Cycle counter
    ---------------------------------------------------------------------------
    signal cycle_counter : unsigned(31 downto 0) := (others => '0');
    signal counting      : std_logic := '0';

    ---------------------------------------------------------------------------
    -- Helper
    ---------------------------------------------------------------------------
    function to_slv16(v : integer) return std_logic_vector is
    begin
        return std_logic_vector(to_signed(v, 16));
    end function;

begin

    o_ready <= '1' when state = ST_IDLE else '0';

    ---------------------------------------------------------------------------
    -- Weight MUX
    ---------------------------------------------------------------------------
    proc_weight_mux : process(all)
    begin
        for r in 0 to 31 loop
            for c in 0 to 31 loop
                eng_weights(r, c) <= (others => '0');
            end loop;
        end loop;

        case tile_idx is

            -- Tile 0: L1 rows 0-31, W1[r][c] = C_LAYER0_WEIGHTS(c, r) for c<12
            when 0 =>
                for r in 0 to 31 loop
                    for c in 0 to 11 loop
                        eng_weights(r, c) <= to_slv16(C_LAYER0_WEIGHTS(c, r));
                    end loop;
                end loop;

            -- Tile 1: L1 rows 32-63, W1[r][c] = C_LAYER0_WEIGHTS(c, 32+r) for c<12
            when 1 =>
                for r in 0 to 31 loop
                    for c in 0 to 11 loop
                        eng_weights(r, c) <= to_slv16(C_LAYER0_WEIGHTS(c, 32 + r));
                    end loop;
                end loop;

            -- Tile 2: L2 first col-tile, W2[r][c] = C_LAYER2_WEIGHTS(c, r)
            when 2 =>
                for r in 0 to 31 loop
                    for c in 0 to 31 loop
                        eng_weights(r, c) <= to_slv16(C_LAYER2_WEIGHTS(c, r));
                    end loop;
                end loop;

            -- Tile 3: L2 second col-tile, W2[r][c] = C_LAYER2_WEIGHTS(32+c, r)
            when 3 =>
                for r in 0 to 31 loop
                    for c in 0 to 31 loop
                        eng_weights(r, c) <= to_slv16(C_LAYER2_WEIGHTS(32 + c, r));
                    end loop;
                end loop;

            -- Tile 4: L3, W3[0][c] = C_LAYER4_WEIGHTS(c)
            when 4 =>
                for c in 0 to 31 loop
                    eng_weights(0, c) <= to_slv16(C_LAYER4_WEIGHTS(c));
                end loop;

            when others => null;
        end case;
    end process;

    ---------------------------------------------------------------------------
    -- Input MUX
    ---------------------------------------------------------------------------
    proc_input_mux : process(all)
    begin
        for i in 0 to 31 loop
            eng_inputs(i) <= (others => '0');
        end loop;

        case tile_idx is
            -- Tiles 0,1: L1 input (12 elements from external)
            when 0 | 1 =>
                for i in 0 to 31 loop
                    eng_inputs(i) <= std_logic_vector(input_buf(i));
                end loop;

            -- Tile 2: L2 first col-tile, inputs from layer1_buf(0..31)
            when 2 =>
                for i in 0 to 31 loop
                    eng_inputs(i) <= std_logic_vector(layer1_buf(i));
                end loop;

            -- Tile 3: L2 second col-tile, inputs from layer1_buf(32..63)
            when 3 =>
                for i in 0 to 31 loop
                    eng_inputs(i) <= std_logic_vector(layer1_buf(32 + i));
                end loop;

            -- Tile 4: L3, inputs from layer2_buf(0..31)
            when 4 =>
                for i in 0 to 31 loop
                    eng_inputs(i) <= std_logic_vector(layer2_buf(i));
                end loop;

            when others => null;
        end case;
    end process;

    ---------------------------------------------------------------------------
    -- Engine dimension MUX
    ---------------------------------------------------------------------------
    eng_m_dim <= std_logic_vector(to_unsigned(32, 6)) when tile_idx <= 3 else
                std_logic_vector(to_unsigned(1, 6));
    eng_k_dim <= std_logic_vector(to_unsigned(12, 6)) when tile_idx <= 1 else
                std_logic_vector(to_unsigned(32, 6));

    ---------------------------------------------------------------------------
    -- Cycle counter
    ---------------------------------------------------------------------------
    proc_cyc : process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                cycle_counter <= (others => '0');
                counting <= '0';
            elsif state = ST_IDLE and i_start = '1' then
                cycle_counter <= (others => '0');
                counting <= '1';
            elsif counting = '1' then
                cycle_counter <= cycle_counter + 1;
                if state = ST_DONE then
                    counting <= '0';
                end if;
            end if;
        end if;
    end process;
    o_cycle_count <= std_logic_vector(cycle_counter);

    ---------------------------------------------------------------------------
    -- Main FSM: 4 states, processes 5 tiles sequentially
    ---------------------------------------------------------------------------
    proc_fsm : process(clk)
        variable v_accum  : signed(C_ACCUM_WIDTH-1 downto 0);
        variable v_biased : signed(C_ACCUM_WIDTH-1 downto 0);
        variable v_trunc  : signed(G_DATA_WIDTH-1 downto 0);
    begin
        if rising_edge(clk) then
            if rst = '1' then
                state     <= ST_IDLE;
                eng_start <= '0';
                o_done    <= '0';
                o_valid   <= '0';
                o_output  <= (others => '0');
                tile_idx  <= 0;
                input_buf  <= (others => (others => '0'));
                layer1_buf <= (others => (others => '0'));
                layer2_buf <= (others => (others => '0'));
                col_accum  <= (others => (others => '0'));
            else
                eng_start <= '0';
                o_done    <= '0';
                o_valid   <= '0';

                case state is

                -- IDLE: latch inputs and fire first tile
                when ST_IDLE =>
                    if i_start = '1' then
                        -- Latch 12 external inputs (zero-padded to 32)
                        for i in 0 to 11 loop
                            input_buf(i) <= signed(i_input((i+1)*G_DATA_WIDTH-1 downto i*G_DATA_WIDTH));
                        end loop;
                        for i in 12 to 31 loop
                            input_buf(i) <= (others => '0');
                        end loop;
                        tile_idx   <= 0;
                        col_accum  <= (others => (others => '0'));
                        eng_start  <= '1';
                        state      <= ST_TILE_WAIT;
                    end if;

                -- WAIT: engine computing (~10 cycles)
                when ST_TILE_WAIT =>
                    if eng_done = '1' then
                        state <= ST_TILE_COMPLETE;
                    end if;

                -- COMPLETE: capture results, apply bias/ReLU, advance tile
                when ST_TILE_COMPLETE =>
                    case tile_idx is

                        ------------------------------------------------
                        -- Tile 0: L1 outputs 0-31 (bias + ReLU -> layer1_buf)
                        ------------------------------------------------
                        when 0 =>
                            for i in 0 to 31 loop
                                v_accum := signed(eng_results(i));
                                v_biased := v_accum + shift_left(
                                    resize(to_signed(C_LAYER0_BIASES(i), G_DATA_WIDTH), C_ACCUM_WIDTH), 11);
                                v_trunc := signed(shift_right(v_biased, 11)(G_DATA_WIDTH-1 downto 0));
                                if v_trunc(G_DATA_WIDTH-1) = '1' then
                                    v_trunc := (others => '0');
                                end if;
                                layer1_buf(i) <= v_trunc;
                            end loop;
                            tile_idx  <= 1;
                            eng_start <= '1';
                            state     <= ST_TILE_WAIT;

                        ------------------------------------------------
                        -- Tile 1: L1 outputs 32-63 (bias + ReLU -> layer1_buf)
                        ------------------------------------------------
                        when 1 =>
                            for i in 0 to 31 loop
                                v_accum := signed(eng_results(i));
                                v_biased := v_accum + shift_left(
                                    resize(to_signed(C_LAYER0_BIASES(32 + i), G_DATA_WIDTH), C_ACCUM_WIDTH), 11);
                                v_trunc := signed(shift_right(v_biased, 11)(G_DATA_WIDTH-1 downto 0));
                                if v_trunc(G_DATA_WIDTH-1) = '1' then
                                    v_trunc := (others => '0');
                                end if;
                                layer1_buf(32 + i) <= v_trunc;
                            end loop;
                            tile_idx  <= 2;
                            col_accum <= (others => (others => '0'));
                            eng_start <= '1';
                            state     <= ST_TILE_WAIT;

                        ------------------------------------------------
                        -- Tile 2: L2 first col-tile (accumulate partial sums)
                        ------------------------------------------------
                        when 2 =>
                            for i in 0 to 31 loop
                                col_accum(i) <= signed(eng_results(i));
                            end loop;
                            tile_idx  <= 3;
                            eng_start <= '1';
                            state     <= ST_TILE_WAIT;

                        ------------------------------------------------
                        -- Tile 3: L2 second col-tile (accumulate + bias + ReLU)
                        ------------------------------------------------
                        when 3 =>
                            for i in 0 to 31 loop
                                v_accum := col_accum(i) + signed(eng_results(i));
                                v_biased := v_accum + shift_left(
                                    resize(to_signed(C_LAYER2_BIASES(i), G_DATA_WIDTH), C_ACCUM_WIDTH), 11);
                                v_trunc := signed(shift_right(v_biased, 11)(G_DATA_WIDTH-1 downto 0));
                                if v_trunc(G_DATA_WIDTH-1) = '1' then
                                    v_trunc := (others => '0');
                                end if;
                                layer2_buf(i) <= v_trunc;
                            end loop;
                            tile_idx  <= 4;
                            eng_start <= '1';
                            state     <= ST_TILE_WAIT;

                        ------------------------------------------------
                        -- Tile 4: L3 final output (bias, NO ReLU)
                        ------------------------------------------------
                        when 4 =>
                            v_accum := signed(eng_results(0));
                            v_biased := v_accum + shift_left(
                                resize(to_signed(C_LAYER4_BIAS, G_DATA_WIDTH), C_ACCUM_WIDTH), 11);
                            v_trunc := signed(shift_right(v_biased, 11)(G_DATA_WIDTH-1 downto 0));
                            o_output <= std_logic_vector(v_trunc);
                            o_valid  <= '1';
                            state    <= ST_DONE;

                        when others => null;
                    end case;

                -- DONE
                when ST_DONE =>
                    o_done <= '1';
                    state  <= ST_IDLE;

                when others =>
                    state <= ST_IDLE;

                end case;
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- Compute subsystem instantiation (1024-DSP MAC array)
    ---------------------------------------------------------------------------
    u_compute : entity work.compute_subsystem_32x32
        generic map (
            G_DATA_WIDTH  => G_DATA_WIDTH,
            G_ACCUM_WIDTH => C_ACCUM_WIDTH
        )
        port map (
            clk_sys   => clk,
            rst_sys   => rst,
            i_start   => eng_start,
            i_m_dim   => eng_m_dim,
            i_k_dim   => eng_k_dim,
            i_weight_0_0 => eng_weights(0, 0),
            i_weight_0_1 => eng_weights(0, 1),
            i_weight_0_2 => eng_weights(0, 2),
            i_weight_0_3 => eng_weights(0, 3),
            i_weight_0_4 => eng_weights(0, 4),
            i_weight_0_5 => eng_weights(0, 5),
            i_weight_0_6 => eng_weights(0, 6),
            i_weight_0_7 => eng_weights(0, 7),
            i_weight_0_8 => eng_weights(0, 8),
            i_weight_0_9 => eng_weights(0, 9),
            i_weight_0_10 => eng_weights(0, 10),
            i_weight_0_11 => eng_weights(0, 11),
            i_weight_0_12 => eng_weights(0, 12),
            i_weight_0_13 => eng_weights(0, 13),
            i_weight_0_14 => eng_weights(0, 14),
            i_weight_0_15 => eng_weights(0, 15),
            i_weight_0_16 => eng_weights(0, 16),
            i_weight_0_17 => eng_weights(0, 17),
            i_weight_0_18 => eng_weights(0, 18),
            i_weight_0_19 => eng_weights(0, 19),
            i_weight_0_20 => eng_weights(0, 20),
            i_weight_0_21 => eng_weights(0, 21),
            i_weight_0_22 => eng_weights(0, 22),
            i_weight_0_23 => eng_weights(0, 23),
            i_weight_0_24 => eng_weights(0, 24),
            i_weight_0_25 => eng_weights(0, 25),
            i_weight_0_26 => eng_weights(0, 26),
            i_weight_0_27 => eng_weights(0, 27),
            i_weight_0_28 => eng_weights(0, 28),
            i_weight_0_29 => eng_weights(0, 29),
            i_weight_0_30 => eng_weights(0, 30),
            i_weight_0_31 => eng_weights(0, 31),
            i_weight_1_0 => eng_weights(1, 0),
            i_weight_1_1 => eng_weights(1, 1),
            i_weight_1_2 => eng_weights(1, 2),
            i_weight_1_3 => eng_weights(1, 3),
            i_weight_1_4 => eng_weights(1, 4),
            i_weight_1_5 => eng_weights(1, 5),
            i_weight_1_6 => eng_weights(1, 6),
            i_weight_1_7 => eng_weights(1, 7),
            i_weight_1_8 => eng_weights(1, 8),
            i_weight_1_9 => eng_weights(1, 9),
            i_weight_1_10 => eng_weights(1, 10),
            i_weight_1_11 => eng_weights(1, 11),
            i_weight_1_12 => eng_weights(1, 12),
            i_weight_1_13 => eng_weights(1, 13),
            i_weight_1_14 => eng_weights(1, 14),
            i_weight_1_15 => eng_weights(1, 15),
            i_weight_1_16 => eng_weights(1, 16),
            i_weight_1_17 => eng_weights(1, 17),
            i_weight_1_18 => eng_weights(1, 18),
            i_weight_1_19 => eng_weights(1, 19),
            i_weight_1_20 => eng_weights(1, 20),
            i_weight_1_21 => eng_weights(1, 21),
            i_weight_1_22 => eng_weights(1, 22),
            i_weight_1_23 => eng_weights(1, 23),
            i_weight_1_24 => eng_weights(1, 24),
            i_weight_1_25 => eng_weights(1, 25),
            i_weight_1_26 => eng_weights(1, 26),
            i_weight_1_27 => eng_weights(1, 27),
            i_weight_1_28 => eng_weights(1, 28),
            i_weight_1_29 => eng_weights(1, 29),
            i_weight_1_30 => eng_weights(1, 30),
            i_weight_1_31 => eng_weights(1, 31),
            i_weight_2_0 => eng_weights(2, 0),
            i_weight_2_1 => eng_weights(2, 1),
            i_weight_2_2 => eng_weights(2, 2),
            i_weight_2_3 => eng_weights(2, 3),
            i_weight_2_4 => eng_weights(2, 4),
            i_weight_2_5 => eng_weights(2, 5),
            i_weight_2_6 => eng_weights(2, 6),
            i_weight_2_7 => eng_weights(2, 7),
            i_weight_2_8 => eng_weights(2, 8),
            i_weight_2_9 => eng_weights(2, 9),
            i_weight_2_10 => eng_weights(2, 10),
            i_weight_2_11 => eng_weights(2, 11),
            i_weight_2_12 => eng_weights(2, 12),
            i_weight_2_13 => eng_weights(2, 13),
            i_weight_2_14 => eng_weights(2, 14),
            i_weight_2_15 => eng_weights(2, 15),
            i_weight_2_16 => eng_weights(2, 16),
            i_weight_2_17 => eng_weights(2, 17),
            i_weight_2_18 => eng_weights(2, 18),
            i_weight_2_19 => eng_weights(2, 19),
            i_weight_2_20 => eng_weights(2, 20),
            i_weight_2_21 => eng_weights(2, 21),
            i_weight_2_22 => eng_weights(2, 22),
            i_weight_2_23 => eng_weights(2, 23),
            i_weight_2_24 => eng_weights(2, 24),
            i_weight_2_25 => eng_weights(2, 25),
            i_weight_2_26 => eng_weights(2, 26),
            i_weight_2_27 => eng_weights(2, 27),
            i_weight_2_28 => eng_weights(2, 28),
            i_weight_2_29 => eng_weights(2, 29),
            i_weight_2_30 => eng_weights(2, 30),
            i_weight_2_31 => eng_weights(2, 31),
            i_weight_3_0 => eng_weights(3, 0),
            i_weight_3_1 => eng_weights(3, 1),
            i_weight_3_2 => eng_weights(3, 2),
            i_weight_3_3 => eng_weights(3, 3),
            i_weight_3_4 => eng_weights(3, 4),
            i_weight_3_5 => eng_weights(3, 5),
            i_weight_3_6 => eng_weights(3, 6),
            i_weight_3_7 => eng_weights(3, 7),
            i_weight_3_8 => eng_weights(3, 8),
            i_weight_3_9 => eng_weights(3, 9),
            i_weight_3_10 => eng_weights(3, 10),
            i_weight_3_11 => eng_weights(3, 11),
            i_weight_3_12 => eng_weights(3, 12),
            i_weight_3_13 => eng_weights(3, 13),
            i_weight_3_14 => eng_weights(3, 14),
            i_weight_3_15 => eng_weights(3, 15),
            i_weight_3_16 => eng_weights(3, 16),
            i_weight_3_17 => eng_weights(3, 17),
            i_weight_3_18 => eng_weights(3, 18),
            i_weight_3_19 => eng_weights(3, 19),
            i_weight_3_20 => eng_weights(3, 20),
            i_weight_3_21 => eng_weights(3, 21),
            i_weight_3_22 => eng_weights(3, 22),
            i_weight_3_23 => eng_weights(3, 23),
            i_weight_3_24 => eng_weights(3, 24),
            i_weight_3_25 => eng_weights(3, 25),
            i_weight_3_26 => eng_weights(3, 26),
            i_weight_3_27 => eng_weights(3, 27),
            i_weight_3_28 => eng_weights(3, 28),
            i_weight_3_29 => eng_weights(3, 29),
            i_weight_3_30 => eng_weights(3, 30),
            i_weight_3_31 => eng_weights(3, 31),
            i_weight_4_0 => eng_weights(4, 0),
            i_weight_4_1 => eng_weights(4, 1),
            i_weight_4_2 => eng_weights(4, 2),
            i_weight_4_3 => eng_weights(4, 3),
            i_weight_4_4 => eng_weights(4, 4),
            i_weight_4_5 => eng_weights(4, 5),
            i_weight_4_6 => eng_weights(4, 6),
            i_weight_4_7 => eng_weights(4, 7),
            i_weight_4_8 => eng_weights(4, 8),
            i_weight_4_9 => eng_weights(4, 9),
            i_weight_4_10 => eng_weights(4, 10),
            i_weight_4_11 => eng_weights(4, 11),
            i_weight_4_12 => eng_weights(4, 12),
            i_weight_4_13 => eng_weights(4, 13),
            i_weight_4_14 => eng_weights(4, 14),
            i_weight_4_15 => eng_weights(4, 15),
            i_weight_4_16 => eng_weights(4, 16),
            i_weight_4_17 => eng_weights(4, 17),
            i_weight_4_18 => eng_weights(4, 18),
            i_weight_4_19 => eng_weights(4, 19),
            i_weight_4_20 => eng_weights(4, 20),
            i_weight_4_21 => eng_weights(4, 21),
            i_weight_4_22 => eng_weights(4, 22),
            i_weight_4_23 => eng_weights(4, 23),
            i_weight_4_24 => eng_weights(4, 24),
            i_weight_4_25 => eng_weights(4, 25),
            i_weight_4_26 => eng_weights(4, 26),
            i_weight_4_27 => eng_weights(4, 27),
            i_weight_4_28 => eng_weights(4, 28),
            i_weight_4_29 => eng_weights(4, 29),
            i_weight_4_30 => eng_weights(4, 30),
            i_weight_4_31 => eng_weights(4, 31),
            i_weight_5_0 => eng_weights(5, 0),
            i_weight_5_1 => eng_weights(5, 1),
            i_weight_5_2 => eng_weights(5, 2),
            i_weight_5_3 => eng_weights(5, 3),
            i_weight_5_4 => eng_weights(5, 4),
            i_weight_5_5 => eng_weights(5, 5),
            i_weight_5_6 => eng_weights(5, 6),
            i_weight_5_7 => eng_weights(5, 7),
            i_weight_5_8 => eng_weights(5, 8),
            i_weight_5_9 => eng_weights(5, 9),
            i_weight_5_10 => eng_weights(5, 10),
            i_weight_5_11 => eng_weights(5, 11),
            i_weight_5_12 => eng_weights(5, 12),
            i_weight_5_13 => eng_weights(5, 13),
            i_weight_5_14 => eng_weights(5, 14),
            i_weight_5_15 => eng_weights(5, 15),
            i_weight_5_16 => eng_weights(5, 16),
            i_weight_5_17 => eng_weights(5, 17),
            i_weight_5_18 => eng_weights(5, 18),
            i_weight_5_19 => eng_weights(5, 19),
            i_weight_5_20 => eng_weights(5, 20),
            i_weight_5_21 => eng_weights(5, 21),
            i_weight_5_22 => eng_weights(5, 22),
            i_weight_5_23 => eng_weights(5, 23),
            i_weight_5_24 => eng_weights(5, 24),
            i_weight_5_25 => eng_weights(5, 25),
            i_weight_5_26 => eng_weights(5, 26),
            i_weight_5_27 => eng_weights(5, 27),
            i_weight_5_28 => eng_weights(5, 28),
            i_weight_5_29 => eng_weights(5, 29),
            i_weight_5_30 => eng_weights(5, 30),
            i_weight_5_31 => eng_weights(5, 31),
            i_weight_6_0 => eng_weights(6, 0),
            i_weight_6_1 => eng_weights(6, 1),
            i_weight_6_2 => eng_weights(6, 2),
            i_weight_6_3 => eng_weights(6, 3),
            i_weight_6_4 => eng_weights(6, 4),
            i_weight_6_5 => eng_weights(6, 5),
            i_weight_6_6 => eng_weights(6, 6),
            i_weight_6_7 => eng_weights(6, 7),
            i_weight_6_8 => eng_weights(6, 8),
            i_weight_6_9 => eng_weights(6, 9),
            i_weight_6_10 => eng_weights(6, 10),
            i_weight_6_11 => eng_weights(6, 11),
            i_weight_6_12 => eng_weights(6, 12),
            i_weight_6_13 => eng_weights(6, 13),
            i_weight_6_14 => eng_weights(6, 14),
            i_weight_6_15 => eng_weights(6, 15),
            i_weight_6_16 => eng_weights(6, 16),
            i_weight_6_17 => eng_weights(6, 17),
            i_weight_6_18 => eng_weights(6, 18),
            i_weight_6_19 => eng_weights(6, 19),
            i_weight_6_20 => eng_weights(6, 20),
            i_weight_6_21 => eng_weights(6, 21),
            i_weight_6_22 => eng_weights(6, 22),
            i_weight_6_23 => eng_weights(6, 23),
            i_weight_6_24 => eng_weights(6, 24),
            i_weight_6_25 => eng_weights(6, 25),
            i_weight_6_26 => eng_weights(6, 26),
            i_weight_6_27 => eng_weights(6, 27),
            i_weight_6_28 => eng_weights(6, 28),
            i_weight_6_29 => eng_weights(6, 29),
            i_weight_6_30 => eng_weights(6, 30),
            i_weight_6_31 => eng_weights(6, 31),
            i_weight_7_0 => eng_weights(7, 0),
            i_weight_7_1 => eng_weights(7, 1),
            i_weight_7_2 => eng_weights(7, 2),
            i_weight_7_3 => eng_weights(7, 3),
            i_weight_7_4 => eng_weights(7, 4),
            i_weight_7_5 => eng_weights(7, 5),
            i_weight_7_6 => eng_weights(7, 6),
            i_weight_7_7 => eng_weights(7, 7),
            i_weight_7_8 => eng_weights(7, 8),
            i_weight_7_9 => eng_weights(7, 9),
            i_weight_7_10 => eng_weights(7, 10),
            i_weight_7_11 => eng_weights(7, 11),
            i_weight_7_12 => eng_weights(7, 12),
            i_weight_7_13 => eng_weights(7, 13),
            i_weight_7_14 => eng_weights(7, 14),
            i_weight_7_15 => eng_weights(7, 15),
            i_weight_7_16 => eng_weights(7, 16),
            i_weight_7_17 => eng_weights(7, 17),
            i_weight_7_18 => eng_weights(7, 18),
            i_weight_7_19 => eng_weights(7, 19),
            i_weight_7_20 => eng_weights(7, 20),
            i_weight_7_21 => eng_weights(7, 21),
            i_weight_7_22 => eng_weights(7, 22),
            i_weight_7_23 => eng_weights(7, 23),
            i_weight_7_24 => eng_weights(7, 24),
            i_weight_7_25 => eng_weights(7, 25),
            i_weight_7_26 => eng_weights(7, 26),
            i_weight_7_27 => eng_weights(7, 27),
            i_weight_7_28 => eng_weights(7, 28),
            i_weight_7_29 => eng_weights(7, 29),
            i_weight_7_30 => eng_weights(7, 30),
            i_weight_7_31 => eng_weights(7, 31),
            i_weight_8_0 => eng_weights(8, 0),
            i_weight_8_1 => eng_weights(8, 1),
            i_weight_8_2 => eng_weights(8, 2),
            i_weight_8_3 => eng_weights(8, 3),
            i_weight_8_4 => eng_weights(8, 4),
            i_weight_8_5 => eng_weights(8, 5),
            i_weight_8_6 => eng_weights(8, 6),
            i_weight_8_7 => eng_weights(8, 7),
            i_weight_8_8 => eng_weights(8, 8),
            i_weight_8_9 => eng_weights(8, 9),
            i_weight_8_10 => eng_weights(8, 10),
            i_weight_8_11 => eng_weights(8, 11),
            i_weight_8_12 => eng_weights(8, 12),
            i_weight_8_13 => eng_weights(8, 13),
            i_weight_8_14 => eng_weights(8, 14),
            i_weight_8_15 => eng_weights(8, 15),
            i_weight_8_16 => eng_weights(8, 16),
            i_weight_8_17 => eng_weights(8, 17),
            i_weight_8_18 => eng_weights(8, 18),
            i_weight_8_19 => eng_weights(8, 19),
            i_weight_8_20 => eng_weights(8, 20),
            i_weight_8_21 => eng_weights(8, 21),
            i_weight_8_22 => eng_weights(8, 22),
            i_weight_8_23 => eng_weights(8, 23),
            i_weight_8_24 => eng_weights(8, 24),
            i_weight_8_25 => eng_weights(8, 25),
            i_weight_8_26 => eng_weights(8, 26),
            i_weight_8_27 => eng_weights(8, 27),
            i_weight_8_28 => eng_weights(8, 28),
            i_weight_8_29 => eng_weights(8, 29),
            i_weight_8_30 => eng_weights(8, 30),
            i_weight_8_31 => eng_weights(8, 31),
            i_weight_9_0 => eng_weights(9, 0),
            i_weight_9_1 => eng_weights(9, 1),
            i_weight_9_2 => eng_weights(9, 2),
            i_weight_9_3 => eng_weights(9, 3),
            i_weight_9_4 => eng_weights(9, 4),
            i_weight_9_5 => eng_weights(9, 5),
            i_weight_9_6 => eng_weights(9, 6),
            i_weight_9_7 => eng_weights(9, 7),
            i_weight_9_8 => eng_weights(9, 8),
            i_weight_9_9 => eng_weights(9, 9),
            i_weight_9_10 => eng_weights(9, 10),
            i_weight_9_11 => eng_weights(9, 11),
            i_weight_9_12 => eng_weights(9, 12),
            i_weight_9_13 => eng_weights(9, 13),
            i_weight_9_14 => eng_weights(9, 14),
            i_weight_9_15 => eng_weights(9, 15),
            i_weight_9_16 => eng_weights(9, 16),
            i_weight_9_17 => eng_weights(9, 17),
            i_weight_9_18 => eng_weights(9, 18),
            i_weight_9_19 => eng_weights(9, 19),
            i_weight_9_20 => eng_weights(9, 20),
            i_weight_9_21 => eng_weights(9, 21),
            i_weight_9_22 => eng_weights(9, 22),
            i_weight_9_23 => eng_weights(9, 23),
            i_weight_9_24 => eng_weights(9, 24),
            i_weight_9_25 => eng_weights(9, 25),
            i_weight_9_26 => eng_weights(9, 26),
            i_weight_9_27 => eng_weights(9, 27),
            i_weight_9_28 => eng_weights(9, 28),
            i_weight_9_29 => eng_weights(9, 29),
            i_weight_9_30 => eng_weights(9, 30),
            i_weight_9_31 => eng_weights(9, 31),
            i_weight_10_0 => eng_weights(10, 0),
            i_weight_10_1 => eng_weights(10, 1),
            i_weight_10_2 => eng_weights(10, 2),
            i_weight_10_3 => eng_weights(10, 3),
            i_weight_10_4 => eng_weights(10, 4),
            i_weight_10_5 => eng_weights(10, 5),
            i_weight_10_6 => eng_weights(10, 6),
            i_weight_10_7 => eng_weights(10, 7),
            i_weight_10_8 => eng_weights(10, 8),
            i_weight_10_9 => eng_weights(10, 9),
            i_weight_10_10 => eng_weights(10, 10),
            i_weight_10_11 => eng_weights(10, 11),
            i_weight_10_12 => eng_weights(10, 12),
            i_weight_10_13 => eng_weights(10, 13),
            i_weight_10_14 => eng_weights(10, 14),
            i_weight_10_15 => eng_weights(10, 15),
            i_weight_10_16 => eng_weights(10, 16),
            i_weight_10_17 => eng_weights(10, 17),
            i_weight_10_18 => eng_weights(10, 18),
            i_weight_10_19 => eng_weights(10, 19),
            i_weight_10_20 => eng_weights(10, 20),
            i_weight_10_21 => eng_weights(10, 21),
            i_weight_10_22 => eng_weights(10, 22),
            i_weight_10_23 => eng_weights(10, 23),
            i_weight_10_24 => eng_weights(10, 24),
            i_weight_10_25 => eng_weights(10, 25),
            i_weight_10_26 => eng_weights(10, 26),
            i_weight_10_27 => eng_weights(10, 27),
            i_weight_10_28 => eng_weights(10, 28),
            i_weight_10_29 => eng_weights(10, 29),
            i_weight_10_30 => eng_weights(10, 30),
            i_weight_10_31 => eng_weights(10, 31),
            i_weight_11_0 => eng_weights(11, 0),
            i_weight_11_1 => eng_weights(11, 1),
            i_weight_11_2 => eng_weights(11, 2),
            i_weight_11_3 => eng_weights(11, 3),
            i_weight_11_4 => eng_weights(11, 4),
            i_weight_11_5 => eng_weights(11, 5),
            i_weight_11_6 => eng_weights(11, 6),
            i_weight_11_7 => eng_weights(11, 7),
            i_weight_11_8 => eng_weights(11, 8),
            i_weight_11_9 => eng_weights(11, 9),
            i_weight_11_10 => eng_weights(11, 10),
            i_weight_11_11 => eng_weights(11, 11),
            i_weight_11_12 => eng_weights(11, 12),
            i_weight_11_13 => eng_weights(11, 13),
            i_weight_11_14 => eng_weights(11, 14),
            i_weight_11_15 => eng_weights(11, 15),
            i_weight_11_16 => eng_weights(11, 16),
            i_weight_11_17 => eng_weights(11, 17),
            i_weight_11_18 => eng_weights(11, 18),
            i_weight_11_19 => eng_weights(11, 19),
            i_weight_11_20 => eng_weights(11, 20),
            i_weight_11_21 => eng_weights(11, 21),
            i_weight_11_22 => eng_weights(11, 22),
            i_weight_11_23 => eng_weights(11, 23),
            i_weight_11_24 => eng_weights(11, 24),
            i_weight_11_25 => eng_weights(11, 25),
            i_weight_11_26 => eng_weights(11, 26),
            i_weight_11_27 => eng_weights(11, 27),
            i_weight_11_28 => eng_weights(11, 28),
            i_weight_11_29 => eng_weights(11, 29),
            i_weight_11_30 => eng_weights(11, 30),
            i_weight_11_31 => eng_weights(11, 31),
            i_weight_12_0 => eng_weights(12, 0),
            i_weight_12_1 => eng_weights(12, 1),
            i_weight_12_2 => eng_weights(12, 2),
            i_weight_12_3 => eng_weights(12, 3),
            i_weight_12_4 => eng_weights(12, 4),
            i_weight_12_5 => eng_weights(12, 5),
            i_weight_12_6 => eng_weights(12, 6),
            i_weight_12_7 => eng_weights(12, 7),
            i_weight_12_8 => eng_weights(12, 8),
            i_weight_12_9 => eng_weights(12, 9),
            i_weight_12_10 => eng_weights(12, 10),
            i_weight_12_11 => eng_weights(12, 11),
            i_weight_12_12 => eng_weights(12, 12),
            i_weight_12_13 => eng_weights(12, 13),
            i_weight_12_14 => eng_weights(12, 14),
            i_weight_12_15 => eng_weights(12, 15),
            i_weight_12_16 => eng_weights(12, 16),
            i_weight_12_17 => eng_weights(12, 17),
            i_weight_12_18 => eng_weights(12, 18),
            i_weight_12_19 => eng_weights(12, 19),
            i_weight_12_20 => eng_weights(12, 20),
            i_weight_12_21 => eng_weights(12, 21),
            i_weight_12_22 => eng_weights(12, 22),
            i_weight_12_23 => eng_weights(12, 23),
            i_weight_12_24 => eng_weights(12, 24),
            i_weight_12_25 => eng_weights(12, 25),
            i_weight_12_26 => eng_weights(12, 26),
            i_weight_12_27 => eng_weights(12, 27),
            i_weight_12_28 => eng_weights(12, 28),
            i_weight_12_29 => eng_weights(12, 29),
            i_weight_12_30 => eng_weights(12, 30),
            i_weight_12_31 => eng_weights(12, 31),
            i_weight_13_0 => eng_weights(13, 0),
            i_weight_13_1 => eng_weights(13, 1),
            i_weight_13_2 => eng_weights(13, 2),
            i_weight_13_3 => eng_weights(13, 3),
            i_weight_13_4 => eng_weights(13, 4),
            i_weight_13_5 => eng_weights(13, 5),
            i_weight_13_6 => eng_weights(13, 6),
            i_weight_13_7 => eng_weights(13, 7),
            i_weight_13_8 => eng_weights(13, 8),
            i_weight_13_9 => eng_weights(13, 9),
            i_weight_13_10 => eng_weights(13, 10),
            i_weight_13_11 => eng_weights(13, 11),
            i_weight_13_12 => eng_weights(13, 12),
            i_weight_13_13 => eng_weights(13, 13),
            i_weight_13_14 => eng_weights(13, 14),
            i_weight_13_15 => eng_weights(13, 15),
            i_weight_13_16 => eng_weights(13, 16),
            i_weight_13_17 => eng_weights(13, 17),
            i_weight_13_18 => eng_weights(13, 18),
            i_weight_13_19 => eng_weights(13, 19),
            i_weight_13_20 => eng_weights(13, 20),
            i_weight_13_21 => eng_weights(13, 21),
            i_weight_13_22 => eng_weights(13, 22),
            i_weight_13_23 => eng_weights(13, 23),
            i_weight_13_24 => eng_weights(13, 24),
            i_weight_13_25 => eng_weights(13, 25),
            i_weight_13_26 => eng_weights(13, 26),
            i_weight_13_27 => eng_weights(13, 27),
            i_weight_13_28 => eng_weights(13, 28),
            i_weight_13_29 => eng_weights(13, 29),
            i_weight_13_30 => eng_weights(13, 30),
            i_weight_13_31 => eng_weights(13, 31),
            i_weight_14_0 => eng_weights(14, 0),
            i_weight_14_1 => eng_weights(14, 1),
            i_weight_14_2 => eng_weights(14, 2),
            i_weight_14_3 => eng_weights(14, 3),
            i_weight_14_4 => eng_weights(14, 4),
            i_weight_14_5 => eng_weights(14, 5),
            i_weight_14_6 => eng_weights(14, 6),
            i_weight_14_7 => eng_weights(14, 7),
            i_weight_14_8 => eng_weights(14, 8),
            i_weight_14_9 => eng_weights(14, 9),
            i_weight_14_10 => eng_weights(14, 10),
            i_weight_14_11 => eng_weights(14, 11),
            i_weight_14_12 => eng_weights(14, 12),
            i_weight_14_13 => eng_weights(14, 13),
            i_weight_14_14 => eng_weights(14, 14),
            i_weight_14_15 => eng_weights(14, 15),
            i_weight_14_16 => eng_weights(14, 16),
            i_weight_14_17 => eng_weights(14, 17),
            i_weight_14_18 => eng_weights(14, 18),
            i_weight_14_19 => eng_weights(14, 19),
            i_weight_14_20 => eng_weights(14, 20),
            i_weight_14_21 => eng_weights(14, 21),
            i_weight_14_22 => eng_weights(14, 22),
            i_weight_14_23 => eng_weights(14, 23),
            i_weight_14_24 => eng_weights(14, 24),
            i_weight_14_25 => eng_weights(14, 25),
            i_weight_14_26 => eng_weights(14, 26),
            i_weight_14_27 => eng_weights(14, 27),
            i_weight_14_28 => eng_weights(14, 28),
            i_weight_14_29 => eng_weights(14, 29),
            i_weight_14_30 => eng_weights(14, 30),
            i_weight_14_31 => eng_weights(14, 31),
            i_weight_15_0 => eng_weights(15, 0),
            i_weight_15_1 => eng_weights(15, 1),
            i_weight_15_2 => eng_weights(15, 2),
            i_weight_15_3 => eng_weights(15, 3),
            i_weight_15_4 => eng_weights(15, 4),
            i_weight_15_5 => eng_weights(15, 5),
            i_weight_15_6 => eng_weights(15, 6),
            i_weight_15_7 => eng_weights(15, 7),
            i_weight_15_8 => eng_weights(15, 8),
            i_weight_15_9 => eng_weights(15, 9),
            i_weight_15_10 => eng_weights(15, 10),
            i_weight_15_11 => eng_weights(15, 11),
            i_weight_15_12 => eng_weights(15, 12),
            i_weight_15_13 => eng_weights(15, 13),
            i_weight_15_14 => eng_weights(15, 14),
            i_weight_15_15 => eng_weights(15, 15),
            i_weight_15_16 => eng_weights(15, 16),
            i_weight_15_17 => eng_weights(15, 17),
            i_weight_15_18 => eng_weights(15, 18),
            i_weight_15_19 => eng_weights(15, 19),
            i_weight_15_20 => eng_weights(15, 20),
            i_weight_15_21 => eng_weights(15, 21),
            i_weight_15_22 => eng_weights(15, 22),
            i_weight_15_23 => eng_weights(15, 23),
            i_weight_15_24 => eng_weights(15, 24),
            i_weight_15_25 => eng_weights(15, 25),
            i_weight_15_26 => eng_weights(15, 26),
            i_weight_15_27 => eng_weights(15, 27),
            i_weight_15_28 => eng_weights(15, 28),
            i_weight_15_29 => eng_weights(15, 29),
            i_weight_15_30 => eng_weights(15, 30),
            i_weight_15_31 => eng_weights(15, 31),
            i_weight_16_0 => eng_weights(16, 0),
            i_weight_16_1 => eng_weights(16, 1),
            i_weight_16_2 => eng_weights(16, 2),
            i_weight_16_3 => eng_weights(16, 3),
            i_weight_16_4 => eng_weights(16, 4),
            i_weight_16_5 => eng_weights(16, 5),
            i_weight_16_6 => eng_weights(16, 6),
            i_weight_16_7 => eng_weights(16, 7),
            i_weight_16_8 => eng_weights(16, 8),
            i_weight_16_9 => eng_weights(16, 9),
            i_weight_16_10 => eng_weights(16, 10),
            i_weight_16_11 => eng_weights(16, 11),
            i_weight_16_12 => eng_weights(16, 12),
            i_weight_16_13 => eng_weights(16, 13),
            i_weight_16_14 => eng_weights(16, 14),
            i_weight_16_15 => eng_weights(16, 15),
            i_weight_16_16 => eng_weights(16, 16),
            i_weight_16_17 => eng_weights(16, 17),
            i_weight_16_18 => eng_weights(16, 18),
            i_weight_16_19 => eng_weights(16, 19),
            i_weight_16_20 => eng_weights(16, 20),
            i_weight_16_21 => eng_weights(16, 21),
            i_weight_16_22 => eng_weights(16, 22),
            i_weight_16_23 => eng_weights(16, 23),
            i_weight_16_24 => eng_weights(16, 24),
            i_weight_16_25 => eng_weights(16, 25),
            i_weight_16_26 => eng_weights(16, 26),
            i_weight_16_27 => eng_weights(16, 27),
            i_weight_16_28 => eng_weights(16, 28),
            i_weight_16_29 => eng_weights(16, 29),
            i_weight_16_30 => eng_weights(16, 30),
            i_weight_16_31 => eng_weights(16, 31),
            i_weight_17_0 => eng_weights(17, 0),
            i_weight_17_1 => eng_weights(17, 1),
            i_weight_17_2 => eng_weights(17, 2),
            i_weight_17_3 => eng_weights(17, 3),
            i_weight_17_4 => eng_weights(17, 4),
            i_weight_17_5 => eng_weights(17, 5),
            i_weight_17_6 => eng_weights(17, 6),
            i_weight_17_7 => eng_weights(17, 7),
            i_weight_17_8 => eng_weights(17, 8),
            i_weight_17_9 => eng_weights(17, 9),
            i_weight_17_10 => eng_weights(17, 10),
            i_weight_17_11 => eng_weights(17, 11),
            i_weight_17_12 => eng_weights(17, 12),
            i_weight_17_13 => eng_weights(17, 13),
            i_weight_17_14 => eng_weights(17, 14),
            i_weight_17_15 => eng_weights(17, 15),
            i_weight_17_16 => eng_weights(17, 16),
            i_weight_17_17 => eng_weights(17, 17),
            i_weight_17_18 => eng_weights(17, 18),
            i_weight_17_19 => eng_weights(17, 19),
            i_weight_17_20 => eng_weights(17, 20),
            i_weight_17_21 => eng_weights(17, 21),
            i_weight_17_22 => eng_weights(17, 22),
            i_weight_17_23 => eng_weights(17, 23),
            i_weight_17_24 => eng_weights(17, 24),
            i_weight_17_25 => eng_weights(17, 25),
            i_weight_17_26 => eng_weights(17, 26),
            i_weight_17_27 => eng_weights(17, 27),
            i_weight_17_28 => eng_weights(17, 28),
            i_weight_17_29 => eng_weights(17, 29),
            i_weight_17_30 => eng_weights(17, 30),
            i_weight_17_31 => eng_weights(17, 31),
            i_weight_18_0 => eng_weights(18, 0),
            i_weight_18_1 => eng_weights(18, 1),
            i_weight_18_2 => eng_weights(18, 2),
            i_weight_18_3 => eng_weights(18, 3),
            i_weight_18_4 => eng_weights(18, 4),
            i_weight_18_5 => eng_weights(18, 5),
            i_weight_18_6 => eng_weights(18, 6),
            i_weight_18_7 => eng_weights(18, 7),
            i_weight_18_8 => eng_weights(18, 8),
            i_weight_18_9 => eng_weights(18, 9),
            i_weight_18_10 => eng_weights(18, 10),
            i_weight_18_11 => eng_weights(18, 11),
            i_weight_18_12 => eng_weights(18, 12),
            i_weight_18_13 => eng_weights(18, 13),
            i_weight_18_14 => eng_weights(18, 14),
            i_weight_18_15 => eng_weights(18, 15),
            i_weight_18_16 => eng_weights(18, 16),
            i_weight_18_17 => eng_weights(18, 17),
            i_weight_18_18 => eng_weights(18, 18),
            i_weight_18_19 => eng_weights(18, 19),
            i_weight_18_20 => eng_weights(18, 20),
            i_weight_18_21 => eng_weights(18, 21),
            i_weight_18_22 => eng_weights(18, 22),
            i_weight_18_23 => eng_weights(18, 23),
            i_weight_18_24 => eng_weights(18, 24),
            i_weight_18_25 => eng_weights(18, 25),
            i_weight_18_26 => eng_weights(18, 26),
            i_weight_18_27 => eng_weights(18, 27),
            i_weight_18_28 => eng_weights(18, 28),
            i_weight_18_29 => eng_weights(18, 29),
            i_weight_18_30 => eng_weights(18, 30),
            i_weight_18_31 => eng_weights(18, 31),
            i_weight_19_0 => eng_weights(19, 0),
            i_weight_19_1 => eng_weights(19, 1),
            i_weight_19_2 => eng_weights(19, 2),
            i_weight_19_3 => eng_weights(19, 3),
            i_weight_19_4 => eng_weights(19, 4),
            i_weight_19_5 => eng_weights(19, 5),
            i_weight_19_6 => eng_weights(19, 6),
            i_weight_19_7 => eng_weights(19, 7),
            i_weight_19_8 => eng_weights(19, 8),
            i_weight_19_9 => eng_weights(19, 9),
            i_weight_19_10 => eng_weights(19, 10),
            i_weight_19_11 => eng_weights(19, 11),
            i_weight_19_12 => eng_weights(19, 12),
            i_weight_19_13 => eng_weights(19, 13),
            i_weight_19_14 => eng_weights(19, 14),
            i_weight_19_15 => eng_weights(19, 15),
            i_weight_19_16 => eng_weights(19, 16),
            i_weight_19_17 => eng_weights(19, 17),
            i_weight_19_18 => eng_weights(19, 18),
            i_weight_19_19 => eng_weights(19, 19),
            i_weight_19_20 => eng_weights(19, 20),
            i_weight_19_21 => eng_weights(19, 21),
            i_weight_19_22 => eng_weights(19, 22),
            i_weight_19_23 => eng_weights(19, 23),
            i_weight_19_24 => eng_weights(19, 24),
            i_weight_19_25 => eng_weights(19, 25),
            i_weight_19_26 => eng_weights(19, 26),
            i_weight_19_27 => eng_weights(19, 27),
            i_weight_19_28 => eng_weights(19, 28),
            i_weight_19_29 => eng_weights(19, 29),
            i_weight_19_30 => eng_weights(19, 30),
            i_weight_19_31 => eng_weights(19, 31),
            i_weight_20_0 => eng_weights(20, 0),
            i_weight_20_1 => eng_weights(20, 1),
            i_weight_20_2 => eng_weights(20, 2),
            i_weight_20_3 => eng_weights(20, 3),
            i_weight_20_4 => eng_weights(20, 4),
            i_weight_20_5 => eng_weights(20, 5),
            i_weight_20_6 => eng_weights(20, 6),
            i_weight_20_7 => eng_weights(20, 7),
            i_weight_20_8 => eng_weights(20, 8),
            i_weight_20_9 => eng_weights(20, 9),
            i_weight_20_10 => eng_weights(20, 10),
            i_weight_20_11 => eng_weights(20, 11),
            i_weight_20_12 => eng_weights(20, 12),
            i_weight_20_13 => eng_weights(20, 13),
            i_weight_20_14 => eng_weights(20, 14),
            i_weight_20_15 => eng_weights(20, 15),
            i_weight_20_16 => eng_weights(20, 16),
            i_weight_20_17 => eng_weights(20, 17),
            i_weight_20_18 => eng_weights(20, 18),
            i_weight_20_19 => eng_weights(20, 19),
            i_weight_20_20 => eng_weights(20, 20),
            i_weight_20_21 => eng_weights(20, 21),
            i_weight_20_22 => eng_weights(20, 22),
            i_weight_20_23 => eng_weights(20, 23),
            i_weight_20_24 => eng_weights(20, 24),
            i_weight_20_25 => eng_weights(20, 25),
            i_weight_20_26 => eng_weights(20, 26),
            i_weight_20_27 => eng_weights(20, 27),
            i_weight_20_28 => eng_weights(20, 28),
            i_weight_20_29 => eng_weights(20, 29),
            i_weight_20_30 => eng_weights(20, 30),
            i_weight_20_31 => eng_weights(20, 31),
            i_weight_21_0 => eng_weights(21, 0),
            i_weight_21_1 => eng_weights(21, 1),
            i_weight_21_2 => eng_weights(21, 2),
            i_weight_21_3 => eng_weights(21, 3),
            i_weight_21_4 => eng_weights(21, 4),
            i_weight_21_5 => eng_weights(21, 5),
            i_weight_21_6 => eng_weights(21, 6),
            i_weight_21_7 => eng_weights(21, 7),
            i_weight_21_8 => eng_weights(21, 8),
            i_weight_21_9 => eng_weights(21, 9),
            i_weight_21_10 => eng_weights(21, 10),
            i_weight_21_11 => eng_weights(21, 11),
            i_weight_21_12 => eng_weights(21, 12),
            i_weight_21_13 => eng_weights(21, 13),
            i_weight_21_14 => eng_weights(21, 14),
            i_weight_21_15 => eng_weights(21, 15),
            i_weight_21_16 => eng_weights(21, 16),
            i_weight_21_17 => eng_weights(21, 17),
            i_weight_21_18 => eng_weights(21, 18),
            i_weight_21_19 => eng_weights(21, 19),
            i_weight_21_20 => eng_weights(21, 20),
            i_weight_21_21 => eng_weights(21, 21),
            i_weight_21_22 => eng_weights(21, 22),
            i_weight_21_23 => eng_weights(21, 23),
            i_weight_21_24 => eng_weights(21, 24),
            i_weight_21_25 => eng_weights(21, 25),
            i_weight_21_26 => eng_weights(21, 26),
            i_weight_21_27 => eng_weights(21, 27),
            i_weight_21_28 => eng_weights(21, 28),
            i_weight_21_29 => eng_weights(21, 29),
            i_weight_21_30 => eng_weights(21, 30),
            i_weight_21_31 => eng_weights(21, 31),
            i_weight_22_0 => eng_weights(22, 0),
            i_weight_22_1 => eng_weights(22, 1),
            i_weight_22_2 => eng_weights(22, 2),
            i_weight_22_3 => eng_weights(22, 3),
            i_weight_22_4 => eng_weights(22, 4),
            i_weight_22_5 => eng_weights(22, 5),
            i_weight_22_6 => eng_weights(22, 6),
            i_weight_22_7 => eng_weights(22, 7),
            i_weight_22_8 => eng_weights(22, 8),
            i_weight_22_9 => eng_weights(22, 9),
            i_weight_22_10 => eng_weights(22, 10),
            i_weight_22_11 => eng_weights(22, 11),
            i_weight_22_12 => eng_weights(22, 12),
            i_weight_22_13 => eng_weights(22, 13),
            i_weight_22_14 => eng_weights(22, 14),
            i_weight_22_15 => eng_weights(22, 15),
            i_weight_22_16 => eng_weights(22, 16),
            i_weight_22_17 => eng_weights(22, 17),
            i_weight_22_18 => eng_weights(22, 18),
            i_weight_22_19 => eng_weights(22, 19),
            i_weight_22_20 => eng_weights(22, 20),
            i_weight_22_21 => eng_weights(22, 21),
            i_weight_22_22 => eng_weights(22, 22),
            i_weight_22_23 => eng_weights(22, 23),
            i_weight_22_24 => eng_weights(22, 24),
            i_weight_22_25 => eng_weights(22, 25),
            i_weight_22_26 => eng_weights(22, 26),
            i_weight_22_27 => eng_weights(22, 27),
            i_weight_22_28 => eng_weights(22, 28),
            i_weight_22_29 => eng_weights(22, 29),
            i_weight_22_30 => eng_weights(22, 30),
            i_weight_22_31 => eng_weights(22, 31),
            i_weight_23_0 => eng_weights(23, 0),
            i_weight_23_1 => eng_weights(23, 1),
            i_weight_23_2 => eng_weights(23, 2),
            i_weight_23_3 => eng_weights(23, 3),
            i_weight_23_4 => eng_weights(23, 4),
            i_weight_23_5 => eng_weights(23, 5),
            i_weight_23_6 => eng_weights(23, 6),
            i_weight_23_7 => eng_weights(23, 7),
            i_weight_23_8 => eng_weights(23, 8),
            i_weight_23_9 => eng_weights(23, 9),
            i_weight_23_10 => eng_weights(23, 10),
            i_weight_23_11 => eng_weights(23, 11),
            i_weight_23_12 => eng_weights(23, 12),
            i_weight_23_13 => eng_weights(23, 13),
            i_weight_23_14 => eng_weights(23, 14),
            i_weight_23_15 => eng_weights(23, 15),
            i_weight_23_16 => eng_weights(23, 16),
            i_weight_23_17 => eng_weights(23, 17),
            i_weight_23_18 => eng_weights(23, 18),
            i_weight_23_19 => eng_weights(23, 19),
            i_weight_23_20 => eng_weights(23, 20),
            i_weight_23_21 => eng_weights(23, 21),
            i_weight_23_22 => eng_weights(23, 22),
            i_weight_23_23 => eng_weights(23, 23),
            i_weight_23_24 => eng_weights(23, 24),
            i_weight_23_25 => eng_weights(23, 25),
            i_weight_23_26 => eng_weights(23, 26),
            i_weight_23_27 => eng_weights(23, 27),
            i_weight_23_28 => eng_weights(23, 28),
            i_weight_23_29 => eng_weights(23, 29),
            i_weight_23_30 => eng_weights(23, 30),
            i_weight_23_31 => eng_weights(23, 31),
            i_weight_24_0 => eng_weights(24, 0),
            i_weight_24_1 => eng_weights(24, 1),
            i_weight_24_2 => eng_weights(24, 2),
            i_weight_24_3 => eng_weights(24, 3),
            i_weight_24_4 => eng_weights(24, 4),
            i_weight_24_5 => eng_weights(24, 5),
            i_weight_24_6 => eng_weights(24, 6),
            i_weight_24_7 => eng_weights(24, 7),
            i_weight_24_8 => eng_weights(24, 8),
            i_weight_24_9 => eng_weights(24, 9),
            i_weight_24_10 => eng_weights(24, 10),
            i_weight_24_11 => eng_weights(24, 11),
            i_weight_24_12 => eng_weights(24, 12),
            i_weight_24_13 => eng_weights(24, 13),
            i_weight_24_14 => eng_weights(24, 14),
            i_weight_24_15 => eng_weights(24, 15),
            i_weight_24_16 => eng_weights(24, 16),
            i_weight_24_17 => eng_weights(24, 17),
            i_weight_24_18 => eng_weights(24, 18),
            i_weight_24_19 => eng_weights(24, 19),
            i_weight_24_20 => eng_weights(24, 20),
            i_weight_24_21 => eng_weights(24, 21),
            i_weight_24_22 => eng_weights(24, 22),
            i_weight_24_23 => eng_weights(24, 23),
            i_weight_24_24 => eng_weights(24, 24),
            i_weight_24_25 => eng_weights(24, 25),
            i_weight_24_26 => eng_weights(24, 26),
            i_weight_24_27 => eng_weights(24, 27),
            i_weight_24_28 => eng_weights(24, 28),
            i_weight_24_29 => eng_weights(24, 29),
            i_weight_24_30 => eng_weights(24, 30),
            i_weight_24_31 => eng_weights(24, 31),
            i_weight_25_0 => eng_weights(25, 0),
            i_weight_25_1 => eng_weights(25, 1),
            i_weight_25_2 => eng_weights(25, 2),
            i_weight_25_3 => eng_weights(25, 3),
            i_weight_25_4 => eng_weights(25, 4),
            i_weight_25_5 => eng_weights(25, 5),
            i_weight_25_6 => eng_weights(25, 6),
            i_weight_25_7 => eng_weights(25, 7),
            i_weight_25_8 => eng_weights(25, 8),
            i_weight_25_9 => eng_weights(25, 9),
            i_weight_25_10 => eng_weights(25, 10),
            i_weight_25_11 => eng_weights(25, 11),
            i_weight_25_12 => eng_weights(25, 12),
            i_weight_25_13 => eng_weights(25, 13),
            i_weight_25_14 => eng_weights(25, 14),
            i_weight_25_15 => eng_weights(25, 15),
            i_weight_25_16 => eng_weights(25, 16),
            i_weight_25_17 => eng_weights(25, 17),
            i_weight_25_18 => eng_weights(25, 18),
            i_weight_25_19 => eng_weights(25, 19),
            i_weight_25_20 => eng_weights(25, 20),
            i_weight_25_21 => eng_weights(25, 21),
            i_weight_25_22 => eng_weights(25, 22),
            i_weight_25_23 => eng_weights(25, 23),
            i_weight_25_24 => eng_weights(25, 24),
            i_weight_25_25 => eng_weights(25, 25),
            i_weight_25_26 => eng_weights(25, 26),
            i_weight_25_27 => eng_weights(25, 27),
            i_weight_25_28 => eng_weights(25, 28),
            i_weight_25_29 => eng_weights(25, 29),
            i_weight_25_30 => eng_weights(25, 30),
            i_weight_25_31 => eng_weights(25, 31),
            i_weight_26_0 => eng_weights(26, 0),
            i_weight_26_1 => eng_weights(26, 1),
            i_weight_26_2 => eng_weights(26, 2),
            i_weight_26_3 => eng_weights(26, 3),
            i_weight_26_4 => eng_weights(26, 4),
            i_weight_26_5 => eng_weights(26, 5),
            i_weight_26_6 => eng_weights(26, 6),
            i_weight_26_7 => eng_weights(26, 7),
            i_weight_26_8 => eng_weights(26, 8),
            i_weight_26_9 => eng_weights(26, 9),
            i_weight_26_10 => eng_weights(26, 10),
            i_weight_26_11 => eng_weights(26, 11),
            i_weight_26_12 => eng_weights(26, 12),
            i_weight_26_13 => eng_weights(26, 13),
            i_weight_26_14 => eng_weights(26, 14),
            i_weight_26_15 => eng_weights(26, 15),
            i_weight_26_16 => eng_weights(26, 16),
            i_weight_26_17 => eng_weights(26, 17),
            i_weight_26_18 => eng_weights(26, 18),
            i_weight_26_19 => eng_weights(26, 19),
            i_weight_26_20 => eng_weights(26, 20),
            i_weight_26_21 => eng_weights(26, 21),
            i_weight_26_22 => eng_weights(26, 22),
            i_weight_26_23 => eng_weights(26, 23),
            i_weight_26_24 => eng_weights(26, 24),
            i_weight_26_25 => eng_weights(26, 25),
            i_weight_26_26 => eng_weights(26, 26),
            i_weight_26_27 => eng_weights(26, 27),
            i_weight_26_28 => eng_weights(26, 28),
            i_weight_26_29 => eng_weights(26, 29),
            i_weight_26_30 => eng_weights(26, 30),
            i_weight_26_31 => eng_weights(26, 31),
            i_weight_27_0 => eng_weights(27, 0),
            i_weight_27_1 => eng_weights(27, 1),
            i_weight_27_2 => eng_weights(27, 2),
            i_weight_27_3 => eng_weights(27, 3),
            i_weight_27_4 => eng_weights(27, 4),
            i_weight_27_5 => eng_weights(27, 5),
            i_weight_27_6 => eng_weights(27, 6),
            i_weight_27_7 => eng_weights(27, 7),
            i_weight_27_8 => eng_weights(27, 8),
            i_weight_27_9 => eng_weights(27, 9),
            i_weight_27_10 => eng_weights(27, 10),
            i_weight_27_11 => eng_weights(27, 11),
            i_weight_27_12 => eng_weights(27, 12),
            i_weight_27_13 => eng_weights(27, 13),
            i_weight_27_14 => eng_weights(27, 14),
            i_weight_27_15 => eng_weights(27, 15),
            i_weight_27_16 => eng_weights(27, 16),
            i_weight_27_17 => eng_weights(27, 17),
            i_weight_27_18 => eng_weights(27, 18),
            i_weight_27_19 => eng_weights(27, 19),
            i_weight_27_20 => eng_weights(27, 20),
            i_weight_27_21 => eng_weights(27, 21),
            i_weight_27_22 => eng_weights(27, 22),
            i_weight_27_23 => eng_weights(27, 23),
            i_weight_27_24 => eng_weights(27, 24),
            i_weight_27_25 => eng_weights(27, 25),
            i_weight_27_26 => eng_weights(27, 26),
            i_weight_27_27 => eng_weights(27, 27),
            i_weight_27_28 => eng_weights(27, 28),
            i_weight_27_29 => eng_weights(27, 29),
            i_weight_27_30 => eng_weights(27, 30),
            i_weight_27_31 => eng_weights(27, 31),
            i_weight_28_0 => eng_weights(28, 0),
            i_weight_28_1 => eng_weights(28, 1),
            i_weight_28_2 => eng_weights(28, 2),
            i_weight_28_3 => eng_weights(28, 3),
            i_weight_28_4 => eng_weights(28, 4),
            i_weight_28_5 => eng_weights(28, 5),
            i_weight_28_6 => eng_weights(28, 6),
            i_weight_28_7 => eng_weights(28, 7),
            i_weight_28_8 => eng_weights(28, 8),
            i_weight_28_9 => eng_weights(28, 9),
            i_weight_28_10 => eng_weights(28, 10),
            i_weight_28_11 => eng_weights(28, 11),
            i_weight_28_12 => eng_weights(28, 12),
            i_weight_28_13 => eng_weights(28, 13),
            i_weight_28_14 => eng_weights(28, 14),
            i_weight_28_15 => eng_weights(28, 15),
            i_weight_28_16 => eng_weights(28, 16),
            i_weight_28_17 => eng_weights(28, 17),
            i_weight_28_18 => eng_weights(28, 18),
            i_weight_28_19 => eng_weights(28, 19),
            i_weight_28_20 => eng_weights(28, 20),
            i_weight_28_21 => eng_weights(28, 21),
            i_weight_28_22 => eng_weights(28, 22),
            i_weight_28_23 => eng_weights(28, 23),
            i_weight_28_24 => eng_weights(28, 24),
            i_weight_28_25 => eng_weights(28, 25),
            i_weight_28_26 => eng_weights(28, 26),
            i_weight_28_27 => eng_weights(28, 27),
            i_weight_28_28 => eng_weights(28, 28),
            i_weight_28_29 => eng_weights(28, 29),
            i_weight_28_30 => eng_weights(28, 30),
            i_weight_28_31 => eng_weights(28, 31),
            i_weight_29_0 => eng_weights(29, 0),
            i_weight_29_1 => eng_weights(29, 1),
            i_weight_29_2 => eng_weights(29, 2),
            i_weight_29_3 => eng_weights(29, 3),
            i_weight_29_4 => eng_weights(29, 4),
            i_weight_29_5 => eng_weights(29, 5),
            i_weight_29_6 => eng_weights(29, 6),
            i_weight_29_7 => eng_weights(29, 7),
            i_weight_29_8 => eng_weights(29, 8),
            i_weight_29_9 => eng_weights(29, 9),
            i_weight_29_10 => eng_weights(29, 10),
            i_weight_29_11 => eng_weights(29, 11),
            i_weight_29_12 => eng_weights(29, 12),
            i_weight_29_13 => eng_weights(29, 13),
            i_weight_29_14 => eng_weights(29, 14),
            i_weight_29_15 => eng_weights(29, 15),
            i_weight_29_16 => eng_weights(29, 16),
            i_weight_29_17 => eng_weights(29, 17),
            i_weight_29_18 => eng_weights(29, 18),
            i_weight_29_19 => eng_weights(29, 19),
            i_weight_29_20 => eng_weights(29, 20),
            i_weight_29_21 => eng_weights(29, 21),
            i_weight_29_22 => eng_weights(29, 22),
            i_weight_29_23 => eng_weights(29, 23),
            i_weight_29_24 => eng_weights(29, 24),
            i_weight_29_25 => eng_weights(29, 25),
            i_weight_29_26 => eng_weights(29, 26),
            i_weight_29_27 => eng_weights(29, 27),
            i_weight_29_28 => eng_weights(29, 28),
            i_weight_29_29 => eng_weights(29, 29),
            i_weight_29_30 => eng_weights(29, 30),
            i_weight_29_31 => eng_weights(29, 31),
            i_weight_30_0 => eng_weights(30, 0),
            i_weight_30_1 => eng_weights(30, 1),
            i_weight_30_2 => eng_weights(30, 2),
            i_weight_30_3 => eng_weights(30, 3),
            i_weight_30_4 => eng_weights(30, 4),
            i_weight_30_5 => eng_weights(30, 5),
            i_weight_30_6 => eng_weights(30, 6),
            i_weight_30_7 => eng_weights(30, 7),
            i_weight_30_8 => eng_weights(30, 8),
            i_weight_30_9 => eng_weights(30, 9),
            i_weight_30_10 => eng_weights(30, 10),
            i_weight_30_11 => eng_weights(30, 11),
            i_weight_30_12 => eng_weights(30, 12),
            i_weight_30_13 => eng_weights(30, 13),
            i_weight_30_14 => eng_weights(30, 14),
            i_weight_30_15 => eng_weights(30, 15),
            i_weight_30_16 => eng_weights(30, 16),
            i_weight_30_17 => eng_weights(30, 17),
            i_weight_30_18 => eng_weights(30, 18),
            i_weight_30_19 => eng_weights(30, 19),
            i_weight_30_20 => eng_weights(30, 20),
            i_weight_30_21 => eng_weights(30, 21),
            i_weight_30_22 => eng_weights(30, 22),
            i_weight_30_23 => eng_weights(30, 23),
            i_weight_30_24 => eng_weights(30, 24),
            i_weight_30_25 => eng_weights(30, 25),
            i_weight_30_26 => eng_weights(30, 26),
            i_weight_30_27 => eng_weights(30, 27),
            i_weight_30_28 => eng_weights(30, 28),
            i_weight_30_29 => eng_weights(30, 29),
            i_weight_30_30 => eng_weights(30, 30),
            i_weight_30_31 => eng_weights(30, 31),
            i_weight_31_0 => eng_weights(31, 0),
            i_weight_31_1 => eng_weights(31, 1),
            i_weight_31_2 => eng_weights(31, 2),
            i_weight_31_3 => eng_weights(31, 3),
            i_weight_31_4 => eng_weights(31, 4),
            i_weight_31_5 => eng_weights(31, 5),
            i_weight_31_6 => eng_weights(31, 6),
            i_weight_31_7 => eng_weights(31, 7),
            i_weight_31_8 => eng_weights(31, 8),
            i_weight_31_9 => eng_weights(31, 9),
            i_weight_31_10 => eng_weights(31, 10),
            i_weight_31_11 => eng_weights(31, 11),
            i_weight_31_12 => eng_weights(31, 12),
            i_weight_31_13 => eng_weights(31, 13),
            i_weight_31_14 => eng_weights(31, 14),
            i_weight_31_15 => eng_weights(31, 15),
            i_weight_31_16 => eng_weights(31, 16),
            i_weight_31_17 => eng_weights(31, 17),
            i_weight_31_18 => eng_weights(31, 18),
            i_weight_31_19 => eng_weights(31, 19),
            i_weight_31_20 => eng_weights(31, 20),
            i_weight_31_21 => eng_weights(31, 21),
            i_weight_31_22 => eng_weights(31, 22),
            i_weight_31_23 => eng_weights(31, 23),
            i_weight_31_24 => eng_weights(31, 24),
            i_weight_31_25 => eng_weights(31, 25),
            i_weight_31_26 => eng_weights(31, 26),
            i_weight_31_27 => eng_weights(31, 27),
            i_weight_31_28 => eng_weights(31, 28),
            i_weight_31_29 => eng_weights(31, 29),
            i_weight_31_30 => eng_weights(31, 30),
            i_weight_31_31 => eng_weights(31, 31),
            i_input_0  => eng_inputs(0),
            i_input_1  => eng_inputs(1),
            i_input_2  => eng_inputs(2),
            i_input_3  => eng_inputs(3),
            i_input_4  => eng_inputs(4),
            i_input_5  => eng_inputs(5),
            i_input_6  => eng_inputs(6),
            i_input_7  => eng_inputs(7),
            i_input_8  => eng_inputs(8),
            i_input_9  => eng_inputs(9),
            i_input_10  => eng_inputs(10),
            i_input_11  => eng_inputs(11),
            i_input_12  => eng_inputs(12),
            i_input_13  => eng_inputs(13),
            i_input_14  => eng_inputs(14),
            i_input_15  => eng_inputs(15),
            i_input_16  => eng_inputs(16),
            i_input_17  => eng_inputs(17),
            i_input_18  => eng_inputs(18),
            i_input_19  => eng_inputs(19),
            i_input_20  => eng_inputs(20),
            i_input_21  => eng_inputs(21),
            i_input_22  => eng_inputs(22),
            i_input_23  => eng_inputs(23),
            i_input_24  => eng_inputs(24),
            i_input_25  => eng_inputs(25),
            i_input_26  => eng_inputs(26),
            i_input_27  => eng_inputs(27),
            i_input_28  => eng_inputs(28),
            i_input_29  => eng_inputs(29),
            i_input_30  => eng_inputs(30),
            i_input_31  => eng_inputs(31),
            o_result_0 => eng_results(0),
            o_result_1 => eng_results(1),
            o_result_2 => eng_results(2),
            o_result_3 => eng_results(3),
            o_result_4 => eng_results(4),
            o_result_5 => eng_results(5),
            o_result_6 => eng_results(6),
            o_result_7 => eng_results(7),
            o_result_8 => eng_results(8),
            o_result_9 => eng_results(9),
            o_result_10 => eng_results(10),
            o_result_11 => eng_results(11),
            o_result_12 => eng_results(12),
            o_result_13 => eng_results(13),
            o_result_14 => eng_results(14),
            o_result_15 => eng_results(15),
            o_result_16 => eng_results(16),
            o_result_17 => eng_results(17),
            o_result_18 => eng_results(18),
            o_result_19 => eng_results(19),
            o_result_20 => eng_results(20),
            o_result_21 => eng_results(21),
            o_result_22 => eng_results(22),
            o_result_23 => eng_results(23),
            o_result_24 => eng_results(24),
            o_result_25 => eng_results(25),
            o_result_26 => eng_results(26),
            o_result_27 => eng_results(27),
            o_result_28 => eng_results(28),
            o_result_29 => eng_results(29),
            o_result_30 => eng_results(30),
            o_result_31 => eng_results(31),
            o_done    => eng_done
        );

end architecture rtl;
