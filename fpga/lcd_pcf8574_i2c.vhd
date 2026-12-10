library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-- 16x2 HD44780 LCD through a PCF8574 I2C backpack (standard pin mapping):
-- P7..P4 = LCD D7..D4, P3 = backlight, P2 = E, P1 = RW, P0 = RS.
-- Default 7-bit address = 0x27. PCF8574A boards often use 0x3F.
-- Open-drain SDA/SCL MUST be pulled up to 3.3 V, never 5 V on FPGA GPIO.
entity lcd_pcf8574_i2c is
    generic (
        CLOCK_HZ : positive := 50_000_000;
        I2C_ADDR : std_logic_vector(6 downto 0) := "0100111"
    );
    port (
        clk, tick_ms, enabled : in std_logic;
        line1, line2 : in string(1 to 16);
        lcd_sda, lcd_scl : inout std_logic
    );
end entity;

architecture rtl of lcd_pcf8574_i2c is
    type state_t is (power_wait, launch, await_busy, await_done, gap_wait);
    signal state : state_t := power_wait;
    signal power_ms : natural range 0 to 50 := 0;
    signal gap_ms : natural range 0 to 6 := 0;
    signal startup_step : natural range 0 to 4 := 0;
    signal item_index : natural range 0 to 37 := 0;
    signal low_nibble : std_logic := '0';
    signal pulse_phase : natural range 0 to 2 := 0;
    signal request, busy, done, ack_error : std_logic := '0';
    signal tx_byte, lcd_byte : std_logic_vector(7 downto 0) := (others => '0');
    signal rs, nibble_rs, enable_bit : std_logic := '0';
    signal nibble : std_logic_vector(3 downto 0) := "0011";
    signal frame_line1, frame_line2 : string(1 to 16) := (others => ' ');

    function ascii(ch : character) return std_logic_vector is
    begin
        return std_logic_vector(to_unsigned(character'pos(ch), 8));
    end function;
begin
    port_writer : entity work.pcf8574_i2c_write
        generic map (CLOCK_HZ => CLOCK_HZ, I2C_ADDR => I2C_ADDR)
        port map (clk => clk, rst => not enabled, start => request,
                  data_in => tx_byte, i2c_scl => lcd_scl, i2c_sda => lcd_sda,
                  busy => busy, done => done, ack_error => ack_error);

    -- One LCD command or character is delivered as two 4-bit nibbles.
    -- First four steps are the special HD44780 4-bit initialization.
    process(all)
    begin
        lcd_byte <= x"28";
        rs <= '0';
        case item_index is
            when 0 => lcd_byte <= x"28"; -- 2 lines, 4-bit interface
            when 1 => lcd_byte <= x"0C"; -- display on, cursor off
            when 2 => lcd_byte <= x"06"; -- cursor increments
            when 3 => lcd_byte <= x"01"; -- clear display
            when 4 => lcd_byte <= x"80"; -- DDRAM first line
            when 21 => lcd_byte <= x"C0"; -- DDRAM second line
            when others =>
                rs <= '1';
                if item_index >= 5 and item_index <= 20 then
                    lcd_byte <= ascii(frame_line1(item_index-4));
                elsif item_index >= 22 and item_index <= 37 then
                    lcd_byte <= ascii(frame_line2(item_index-21));
                end if;
        end case;
        if startup_step < 4 then
            rs <= '0';
            if startup_step = 3 then nibble <= "0010";
            else nibble <= "0011";
            end if;
        elsif low_nibble = '0' then
            nibble <= lcd_byte(7 downto 4);
        else
            nibble <= lcd_byte(3 downto 0);
        end if;
    end process;

    -- LCD backpack port: data in P7..P4; backlight P3=1;
    -- enable P2 pulses 0->1->0; RW P1=0; RS P0.
    nibble_rs <= '0' when startup_step < 4 else rs;
    enable_bit <= '1' when pulse_phase = 1 else '0';

    process(clk)
    begin
        if rising_edge(clk) then
            request <= '0';
            if enabled = '0' then
                state <= power_wait;
                power_ms <= 0;
                gap_ms <= 0;
                startup_step <= 0;
                item_index <= 0;
                low_nibble <= '0';
                pulse_phase <= 0;
                tx_byte <= (others => '0');
                frame_line1 <= (others => ' ');
                frame_line2 <= (others => ' ');
            else
                case state is
                    when power_wait =>
                        if tick_ms = '1' then
                            if power_ms = 49 then
                                power_ms <= 50;
                                state <= launch;
                            else
                                power_ms <= power_ms + 1;
                            end if;
                        end if;
                    when launch =>
                        tx_byte <= nibble & '1' & enable_bit & '0' & nibble_rs;
                        request <= '1';
                        state <= await_busy;
                    when await_busy =>
                        if busy = '1' then state <= await_done; end if;
                    when await_done =>
                        if done = '1' then
                            if pulse_phase < 2 then
                                pulse_phase <= pulse_phase + 1;
                                state <= launch;
                            else
                                pulse_phase <= 0;
                                if startup_step < 4 then
                                    if startup_step = 0 then gap_ms <= 5;
                                    else gap_ms <= 1;
                                    end if;
                                    startup_step <= startup_step + 1;
                                    if startup_step = 3 then
                                        frame_line1 <= line1;
                                        frame_line2 <= line2;
                                    end if;
                                elsif low_nibble = '0' then
                                    low_nibble <= '1';
                                    gap_ms <= 1;
                                else
                                    low_nibble <= '0';
                                    if item_index = 37 then
                                        -- On refresh, do NOT repeat DISPLAY
                                        -- CLEAR (0x01): it causes flicker.
                                        -- Send cursor positions and 32 chars.
                                        item_index <= 4;
                                        frame_line1 <= line1;
                                        frame_line2 <= line2;
                                    else item_index <= item_index + 1;
                                    end if;
                                    if item_index = 3 then gap_ms <= 3;
                                    else gap_ms <= 1;
                                    end if;
                                end if;
                                state <= gap_wait;
                            end if;
                        end if;
                    when gap_wait =>
                        if tick_ms = '1' then
                            if gap_ms <= 1 then
                                gap_ms <= 0;
                                state <= launch;
                            else
                                gap_ms <= gap_ms - 1;
                            end if;
                        end if;
                end case;
            end if;
        end if;
    end process;
end architecture;
