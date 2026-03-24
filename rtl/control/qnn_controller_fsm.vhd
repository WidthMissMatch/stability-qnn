--------------------------------------------------------------------------------
-- Module Name: qnn_controller_fsm
-- Description: Controller FSM for Fault Detection QNN
--              Orchestrates execution of all layers and data flow
--              States: IDLE → LAYER1 → LAYER2 → LAYER3 → DONE
--
-- Revision History:
--   v1.0 - Initial creation
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity qnn_controller_fsm is
    port (
        clk         : in  std_logic;
        rst         : in  std_logic;

        -- External control
        i_start     : in  std_logic;
        o_done      : out std_logic;
        o_ready     : out std_logic;

        -- Layer 1 control
        o_layer1_start  : out std_logic;
        i_layer1_done   : in  std_logic;
        i_layer1_valid  : in  std_logic;

        -- Buffer 1 control (between Layer 1 and 2)
        o_buffer1_wr_en : out std_logic;
        o_buffer1_rd_en : out std_logic;
        i_buffer1_valid : in  std_logic;

        -- Layer 2 control
        o_layer2_start  : out std_logic;
        i_layer2_done   : in  std_logic;
        i_layer2_valid  : in  std_logic;

        -- Buffer 2 control (between Layer 2 and 3)
        o_buffer2_wr_en : out std_logic;
        o_buffer2_rd_en : out std_logic;
        i_buffer2_valid : in  std_logic;

        -- Layer 3 control
        o_layer3_start  : out std_logic;
        i_layer3_done   : in  std_logic;
        i_layer3_valid  : in  std_logic
    );
end entity qnn_controller_fsm;

architecture rtl of qnn_controller_fsm is

    -- FSM states
    type t_state is (
        IDLE,
        LAYER1_COMPUTE,
        LAYER1_WAIT,
        BUFFER1_WRITE,
        LAYER2_COMPUTE,
        LAYER2_WAIT,
        BUFFER2_WRITE,
        LAYER3_COMPUTE,
        LAYER3_WAIT,
        OUTPUT_READY,
        DONE
    );

    signal r_state      : t_state;
    signal r_next_state : t_state;

begin

    -- State register
    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                r_state <= IDLE;
            else
                r_state <= r_next_state;
            end if;
        end if;
    end process;

    -- Next state logic and output logic
    process(r_state, i_start, i_layer1_done, i_layer1_valid, i_buffer1_valid,
            i_layer2_done, i_layer2_valid, i_buffer2_valid,
            i_layer3_done, i_layer3_valid)
    begin
        -- Default outputs
        r_next_state     <= r_state;
        o_done           <= '0';
        o_ready          <= '0';
        o_layer1_start   <= '0';
        o_buffer1_wr_en  <= '0';
        o_buffer1_rd_en  <= '0';
        o_layer2_start   <= '0';
        o_buffer2_wr_en  <= '0';
        o_buffer2_rd_en  <= '0';
        o_layer3_start   <= '0';

        case r_state is
            when IDLE =>
                o_ready <= '1';
                if i_start = '1' then
                    r_next_state <= LAYER1_COMPUTE;
                end if;

            when LAYER1_COMPUTE =>
                o_layer1_start <= '1';
                if i_layer1_done = '1' then
                    r_next_state <= LAYER1_WAIT;
                end if;

            when LAYER1_WAIT =>
                if i_layer1_valid = '1' then
                    r_next_state <= BUFFER1_WRITE;
                end if;

            when BUFFER1_WRITE =>
                o_buffer1_wr_en <= '1';
                r_next_state <= LAYER2_COMPUTE;

            when LAYER2_COMPUTE =>
                o_buffer1_rd_en <= '1';
                o_layer2_start <= '1';
                if i_layer2_done = '1' then
                    r_next_state <= LAYER2_WAIT;
                end if;

            when LAYER2_WAIT =>
                if i_layer2_valid = '1' then
                    r_next_state <= BUFFER2_WRITE;
                end if;

            when BUFFER2_WRITE =>
                o_buffer2_wr_en <= '1';
                r_next_state <= LAYER3_COMPUTE;

            when LAYER3_COMPUTE =>
                o_buffer2_rd_en <= '1';
                o_layer3_start <= '1';
                if i_layer3_done = '1' then
                    r_next_state <= LAYER3_WAIT;
                end if;

            when LAYER3_WAIT =>
                if i_layer3_valid = '1' then
                    r_next_state <= OUTPUT_READY;
                end if;

            when OUTPUT_READY =>
                o_done <= '1';
                r_next_state <= DONE;

            when DONE =>
                o_done <= '1';
                if i_start = '0' then
                    r_next_state <= IDLE;
                end if;

            when others =>
                r_next_state <= IDLE;
        end case;
    end process;

end architecture rtl;
