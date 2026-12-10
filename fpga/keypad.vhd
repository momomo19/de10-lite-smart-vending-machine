library ieee;
use ieee.std_logic_1164.all;

entity keypad is
    generic (DEBOUNCE_FRAMES : positive := 5);
    port (
        clk, tick_ms : in std_logic;
        cols         : in std_logic_vector(3 downto 0);
        rows         : out std_logic_vector(3 downto 0);
        key_valid    : out std_logic;
        key_char     : out character
    );
end entity;

architecture rtl of keypad is
    constant KEYS : string(1 to 16) := "123A456B789C*0#D";
    signal row_index : natural range 0 to 3 := 0;
    signal cols_meta, cols_sync : std_logic_vector(3 downto 0) := "1111";
    signal frame_key, previous_frame : natural range 0 to 17 := 0;
    signal stable_frames : natural range 0 to DEBOUNCE_FRAMES := 0;
    signal released : std_logic := '1';
begin
    -- A single row pulls low. The other three are electrically disconnected,
    -- so two simultaneous presses cannot short a high row to a low row.
    drive_rows : for i in 0 to 3 generate
        rows(i) <= '0' when row_index = i else 'Z';
    end generate;

    process(clk)
        variable detected : natural range 0 to 17;
    begin
        if rising_edge(clk) then
            cols_meta <= cols;
            cols_sync <= cols_meta;
            key_valid <= '0';
            if tick_ms = '1' then
                detected := frame_key;
                for col in 0 to 3 loop
                    if to_x01(cols_sync(col)) = '0' then
                        if detected = 0 then detected := 1 + row_index * 4 + col;
                        else detected := 17;
                        end if;
                    end if;
                end loop;

                if row_index = 3 then
                    row_index <= 0;
                    frame_key <= 0;
                    if detected /= previous_frame then
                        previous_frame <= detected;
                        stable_frames <= 1;
                    elsif stable_frames < DEBOUNCE_FRAMES then
                        stable_frames <= stable_frames + 1;
                    end if;

                    if DEBOUNCE_FRAMES = 1 or
                       (detected = previous_frame and stable_frames >= DEBOUNCE_FRAMES - 1) then
                        if detected = 0 then
                            released <= '1';
                        elsif released = '1' then
                            released <= '0';
                            if detected < 17 then
                                key_char <= KEYS(detected);
                                key_valid <= '1';
                            end if;
                        end if;
                    end if;
                else
                    row_index <= row_index + 1;
                    frame_key <= detected;
                end if;
            end if;
        end if;
    end process;
end architecture;
