--------------------------------------------------------------------------------
-- Module Name: qnn_top
-- Description: Top-level module for Stability QNN
--              Architecture: 12 inputs -> 64 -> 32 -> 1 output
--              Integrates all components:
--              - Layer engines (3)
--              - Inter-layer buffers (2)
--              - Weight memory
--              - Controller FSM
--
-- Revision History:
--   v1.0 - Initial creation for stability_qnn
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.fixed_point_pkg.all;

entity qnn_top is
    generic (
        G_DATA_WIDTH : positive := 16  -- Q4.11
    );
    port (
        clk         : in  std_logic;
        rst         : in  std_logic;

        -- Control interface
        i_start     : in  std_logic;
        o_done      : out std_logic;
        o_ready     : out std_logic;

        -- Input vector (12 elements x 16 bits = 192 bits)
        i_input     : in  std_logic_vector(12*G_DATA_WIDTH-1 downto 0);

        -- Output (1 element x 16 bits = 16 bits)
        o_output    : out std_logic_vector(G_DATA_WIDTH-1 downto 0);
        o_valid     : out std_logic
    );
end entity qnn_top;

architecture structural of qnn_top is

    -- Weight memory signals
    signal s_layer0_weights_a : std_logic_vector(12*32*G_DATA_WIDTH-1 downto 0);
    signal s_layer0_weights_b : std_logic_vector(12*32*G_DATA_WIDTH-1 downto 0);
    signal s_layer0_bias      : std_logic_vector(64*G_DATA_WIDTH-1 downto 0);
    signal s_layer2_weights_a : std_logic_vector(32*32*G_DATA_WIDTH-1 downto 0);
    signal s_layer2_weights_b : std_logic_vector(32*32*G_DATA_WIDTH-1 downto 0);
    signal s_layer2_bias      : std_logic_vector(32*G_DATA_WIDTH-1 downto 0);
    signal s_layer4_weights   : std_logic_vector(32*G_DATA_WIDTH-1 downto 0);
    signal s_layer4_bias      : std_logic_vector(G_DATA_WIDTH-1 downto 0);
    signal s_weights_loaded   : std_logic;

    -- Layer 1 signals (12->64)
    signal s_layer1_start  : std_logic;
    signal s_layer1_done   : std_logic;
    signal s_layer1_valid  : std_logic;
    signal s_layer1_output : std_logic_vector(64*G_DATA_WIDTH-1 downto 0);

    -- Buffer 1 signals (64 elements)
    signal s_buffer1_wr_en   : std_logic;
    signal s_buffer1_rd_en   : std_logic;
    signal s_buffer1_rd_data : std_logic_vector(64*G_DATA_WIDTH-1 downto 0);
    signal s_buffer1_valid   : std_logic;

    -- Layer 2 signals (64->32)
    signal s_layer2_start  : std_logic;
    signal s_layer2_done   : std_logic;
    signal s_layer2_valid  : std_logic;
    signal s_layer2_output : std_logic_vector(32*G_DATA_WIDTH-1 downto 0);

    -- Buffer 2 signals (32 elements)
    signal s_buffer2_wr_en   : std_logic;
    signal s_buffer2_rd_en   : std_logic;
    signal s_buffer2_rd_data : std_logic_vector(32*G_DATA_WIDTH-1 downto 0);
    signal s_buffer2_valid   : std_logic;

    -- Layer 3 signals (32->1)
    signal s_layer3_start  : std_logic;
    signal s_layer3_done   : std_logic;
    signal s_layer3_valid  : std_logic;
    signal s_layer3_output : std_logic_vector(G_DATA_WIDTH-1 downto 0);

begin

    -- Weight Memory Module
    U_WEIGHT_MEMORY : entity work.qnn_weight_memory
        generic map (
            G_DATA_WIDTH => G_DATA_WIDTH
        )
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

    -- Layer 1 Engine (12->64)
    U_LAYER1 : entity work.layer_engine_64_12
        generic map (
            G_DATA_WIDTH  => G_DATA_WIDTH,
            G_ACCUM_WIDTH => 64,
            G_INPUT_SIZE  => 12,
            G_OUTPUT_SIZE => 64
        )
        port map (
            clk              => clk,
            rst              => rst,
            i_start          => s_layer1_start,
            o_done           => s_layer1_done,
            o_valid          => s_layer1_valid,
            i_input          => i_input,
            i_weights_loaded => s_weights_loaded,
            o_output         => s_layer1_output,
            i_weights_a      => s_layer0_weights_a,
            i_weights_b      => s_layer0_weights_b,
            i_bias           => s_layer0_bias
        );

    -- Inter-layer Buffer 1 (64 elements)
    U_BUFFER1 : entity work.inter_layer_buffer_64
        generic map (
            G_DATA_WIDTH => G_DATA_WIDTH,
            G_SIZE       => 64
        )
        port map (
            clk       => clk,
            rst       => rst,
            i_wr_en   => s_buffer1_wr_en,
            i_wr_data => s_layer1_output,
            i_rd_en   => s_buffer1_rd_en,
            o_rd_data => s_buffer1_rd_data,
            o_valid   => s_buffer1_valid
        );

    -- Layer 2 Engine (64->32)
    U_LAYER2 : entity work.layer_engine_32_64
        generic map (
            G_DATA_WIDTH  => G_DATA_WIDTH,
            G_ACCUM_WIDTH => 64,
            G_INPUT_SIZE  => 64,
            G_OUTPUT_SIZE => 32
        )
        port map (
            clk              => clk,
            rst              => rst,
            i_start          => s_layer2_start,
            o_done           => s_layer2_done,
            o_valid          => s_layer2_valid,
            i_input          => s_buffer1_rd_data,
            i_weights_loaded => s_weights_loaded,
            o_output         => s_layer2_output,
            i_weights_a      => s_layer2_weights_a,
            i_weights_b      => s_layer2_weights_b,
            i_bias           => s_layer2_bias
        );

    -- Inter-layer Buffer 2 (32 elements)
    U_BUFFER2 : entity work.inter_layer_buffer_32
        generic map (
            G_DATA_WIDTH => G_DATA_WIDTH,
            G_SIZE       => 32
        )
        port map (
            clk       => clk,
            rst       => rst,
            i_wr_en   => s_buffer2_wr_en,
            i_wr_data => s_layer2_output,
            i_rd_en   => s_buffer2_rd_en,
            o_rd_data => s_buffer2_rd_data,
            o_valid   => s_buffer2_valid
        );

    -- Layer 3 Engine (32->1)
    U_LAYER3 : entity work.layer_engine_1_32
        generic map (
            G_DATA_WIDTH  => G_DATA_WIDTH,
            G_ACCUM_WIDTH => 64,
            G_INPUT_SIZE  => 32,
            G_OUTPUT_SIZE => 1
        )
        port map (
            clk              => clk,
            rst              => rst,
            i_start          => s_layer3_start,
            o_done           => s_layer3_done,
            o_valid          => s_layer3_valid,
            i_input          => s_buffer2_rd_data,
            i_weights_loaded => s_weights_loaded,
            o_output         => s_layer3_output,
            i_weights        => s_layer4_weights,
            i_bias           => s_layer4_bias
        );

    -- Controller FSM
    U_CONTROLLER : entity work.qnn_controller_fsm
        port map (
            clk             => clk,
            rst             => rst,
            i_start         => i_start,
            o_done          => o_done,
            o_ready         => o_ready,
            o_layer1_start  => s_layer1_start,
            i_layer1_done   => s_layer1_done,
            i_layer1_valid  => s_layer1_valid,
            o_buffer1_wr_en => s_buffer1_wr_en,
            o_buffer1_rd_en => s_buffer1_rd_en,
            i_buffer1_valid => s_buffer1_valid,
            o_layer2_start  => s_layer2_start,
            i_layer2_done   => s_layer2_done,
            i_layer2_valid  => s_layer2_valid,
            o_buffer2_wr_en => s_buffer2_wr_en,
            o_buffer2_rd_en => s_buffer2_rd_en,
            i_buffer2_valid => s_buffer2_valid,
            o_layer3_start  => s_layer3_start,
            i_layer3_done   => s_layer3_done,
            i_layer3_valid  => s_layer3_valid
        );

    -- Output assignments
    o_output <= s_layer3_output;
    o_valid  <= s_layer3_valid;

end architecture structural;
