--------------------------------------------------------------------------------
-- Module Name: inter_layer_buffer_32
-- Description: Inter-layer buffer for 32-element vectors
--              Stores output from Layer 2 (64→32) before feeding to Layer 3
--              - Simple register-based storage
--              - Q4.11 fixed-point format
--              - Dual-port interface (write from Layer 2, read to Layer 3)
--
-- Revision History:
--   v1.0 - Initial creation
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.fixed_point_pkg.all;

entity inter_layer_buffer_32 is
    generic (
        G_DATA_WIDTH : positive := 16;  -- Q4.11
        G_SIZE       : positive := 32
    );
    port (
        clk       : in  std_logic;
        rst       : in  std_logic;

        -- Write interface (from previous layer)
        i_wr_en   : in  std_logic;
        i_wr_data : in  std_logic_vector(G_SIZE*G_DATA_WIDTH-1 downto 0);

        -- Read interface (to next layer)
        i_rd_en   : in  std_logic;
        o_rd_data : out std_logic_vector(G_SIZE*G_DATA_WIDTH-1 downto 0);
        o_valid   : out std_logic
    );
end entity inter_layer_buffer_32;

architecture rtl of inter_layer_buffer_32 is

    -- Use simple register array (let Vivado decide register vs BRAM)
    type t_buffer_array is array (0 to G_SIZE-1) of std_logic_vector(G_DATA_WIDTH-1 downto 0);
    signal r_buffer : t_buffer_array := (others => (others => '0'));
    signal r_valid  : std_logic := '0';

    -- Force Block RAM inference for buffer storage
    attribute ram_style : string;
    attribute ram_style of r_buffer : signal is "block";

begin

    -- Simple write process
    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                r_valid <= '0';
            else
                if i_wr_en = '1' then
                    -- Write entire vector element by element
                    for i in 0 to G_SIZE-1 loop
                        r_buffer(i) <= i_wr_data((i+1)*G_DATA_WIDTH-1 downto i*G_DATA_WIDTH);
                    end loop;
                    r_valid <= '1';
                elsif i_rd_en = '1' then
                    r_valid <= '0';  -- Data consumed
                end if;
            end if;
        end if;
    end process;

    -- Read process - output combinationally from buffer
    -- (Vivado will handle BRAM read timing)
    gen_output: for i in 0 to G_SIZE-1 generate
        o_rd_data((i+1)*G_DATA_WIDTH-1 downto i*G_DATA_WIDTH) <= r_buffer(i);
    end generate;

    o_valid <= r_valid;

end architecture rtl;
