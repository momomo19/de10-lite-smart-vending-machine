library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity vending_de10 is
    generic (
        CLOCK_HZ          : positive := 50_000_000;
        TOKEN_ACTIVE_LOW  : boolean := true;
        DROP_ACTIVE_LOW   : boolean := true;
        PASSIVE_BUZZER    : boolean := false;
        MOTOR_A_MS        : positive := 750;
        MOTOR_B_MS        : positive := 750;
        VERIFY_MS         : positive := 5000;
        REFUND_MS         : positive := 800;
        ACCEPT_MS         : positive := 800;
        SUCCESS_MS        : positive := 1100;
        LCD_I2C_ADDR      : std_logic_vector(6 downto 0) := "0100111"
    );
    port (
        clk50, on_sw, key0_n : in std_logic;
        token_in, drop_in, door_in : in std_logic;
        keypad_col : in std_logic_vector(3 downto 0);
        keypad_row : out std_logic_vector(3 downto 0);
        bonus_light : in std_logic_vector(3 downto 0);
        motor_a_en, motor_b_en, buzzer : out std_logic;
        servo_pwm : out std_logic;
        lcd_sda, lcd_scl : inout std_logic;
        rfid_ss_n, rfid_sck, rfid_mosi, rfid_rst : out std_logic;
        rfid_miso : in std_logic;
        ledr : out std_logic_vector(4 downto 0);
        hex0, hex1, hex2, hex3, hex4, hex5 : out std_logic_vector(7 downto 0)
    );
end entity;

architecture rtl of vending_de10 is
    subtype segments_t is std_logic_vector(7 downto 0);
    constant CYCLES_PER_MS : positive := CLOCK_HZ / 1000;
    constant TONE_HALF_PERIOD : positive := (CLOCK_HZ + 2000) / 4000;
    signal ms_div : natural range 0 to CYCLES_PER_MS - 1 := 0;
    signal tone_div : natural range 0 to TONE_HALF_PERIOD - 1 := 0;
    signal tick_ms, tone : std_logic := '0';
    signal on_meta, on_sync, reset_meta, reset_sync, reset_last : std_logic := '0';
    signal door_meta, door_sync : std_logic := '1';
    signal door_closed_ok, door_open, reset_press : std_logic;
    signal token_active, drop_active, token_pulse, drop_pulse : std_logic;
    signal token_ready, drop_ready, chute_blocked, sensors_ready : std_logic;
    signal k_valid, motor_a, motor_b, audio_gate : std_logic;
    signal rfid_card_pulse : std_logic;
    signal servo_state : std_logic_vector(1 downto 0);
    signal lcd_line1, lcd_line2 : string(1 to 16);
    signal k_char : character := ' ';
    signal page : string(1 to 6);
    signal light_meta, light_sync : std_logic_vector(3 downto 0) := "1111";

    -- Bit 7 is the decimal point. Bits 6..0 are g..a. Zero lights a segment.
    function glyph(ch : character) return segments_t is
    begin
        case ch is
            when '0' | 'O' => return x"C0";
            when '1' | 'I' => return x"F9";
            when '2' => return x"A4";
            when '3' => return x"B0";
            when '4' => return x"99";
            when '5' | 'S' => return x"92";
            when '6' => return x"82";
            when '7' => return x"F8";
            when '8' => return x"80";
            when '9' => return x"90";
            when 'C' => return x"C6";
            when 'd' | 'D' => return x"A1";
            when 'E' => return x"86";
            when 'F' => return x"8E";
            when 'H' => return x"89";
            when 'K' => return x"8A"; -- seven-segment approximation
            when 'L' => return x"C7";
            when 'n' => return x"AB";
            when 'P' => return x"8C";
            when 'R' | 'r' => return x"AF";
            when 'T' => return x"87";
            when 'U' | 'V' => return x"C1";
            when 'u' => return x"E3";
            when others => return x"FF";
        end case;
    end function;
begin
    tick_ms <= '1' when ms_div = CYCLES_PER_MS - 1 else '0';
    token_active <= not token_in when TOKEN_ACTIVE_LOW else token_in;
    drop_active <= not drop_in when DROP_ACTIVE_LOW else drop_in;
    sensors_ready <= token_ready and drop_ready;
    -- Use ONLY the 15 ms filtered door signal. The raw synchronised pin let
    -- a few-ns motor-noise spike on the reed wire abort a sale (run -> ERROR).
    -- The motor enables below are still cut instantly by the raw door pin.
    door_open <= not door_closed_ok;
    reset_press <= reset_sync and not reset_last;

    -- The raw OFF, door and reset pins also gate the physical output.
    -- The synchronized signals above control the transaction itself.
    motor_a_en <= motor_a and on_sw and not door_in and key0_n;
    motor_b_en <= motor_b and on_sw and not door_in and key0_n;
    -- SW0 LOW or KEY0 pressed mutes the buzzer immediately (without waiting
    -- for the synchronized state machine), including during an ERROR tone.
    buzzer <= audio_gate and tone and on_sw and key0_n when PASSIVE_BUZZER else
              audio_gate and on_sw and key0_n;
    ledr(4) <= '1' when on_sync = '1' and door_open = '0' and
                        unsigned(to_x01(light_sync)) < 5 else '0';

    process(clk50)
    begin
        if rising_edge(clk50) then
            on_meta <= on_sw;
            on_sync <= on_meta;
            reset_meta <= not key0_n;
            reset_sync <= reset_meta;
            reset_last <= reset_sync;
            door_meta <= door_in;
            door_sync <= door_meta;
            light_meta <= bonus_light;
            light_sync <= light_meta;
            if tick_ms = '1' then ms_div <= 0;
            else ms_div <= ms_div + 1;
            end if;

            if tone_div = TONE_HALF_PERIOD - 1 then
                tone_div <= 0;
                tone <= not tone;
            else
                tone_div <= tone_div + 1;
            end if;
        end if;
    end process;

    token_filter : entity work.sensor_input
        port map (clk50, tick_ms, token_active, open, token_pulse, token_ready);
    -- More robust 5 ms filtering for the delivery sensor: avoids transient
    -- spikes from motor switching triggering a false product passage.
    drop_filter : entity work.sensor_input
        generic map (STABLE_SAMPLES => 15)
        port map (clk50, tick_ms, drop_active, chute_blocked, drop_pulse, drop_ready);
    door_filter : entity work.sensor_input
        generic map (STABLE_SAMPLES => 15)
        port map (clk50, tick_ms, not door_in, door_closed_ok, open, open);
    keypad_scan : entity work.keypad
        port map (clk50, tick_ms, keypad_col, keypad_row, k_valid, k_char);

    controller : entity work.vending_core_v2
        generic map (MOTOR_A_MS => MOTOR_A_MS, MOTOR_B_MS => MOTOR_B_MS,
                     VERIFY_MS => VERIFY_MS, SUCCESS_MS => SUCCESS_MS,
                     REFUND_MS => REFUND_MS, ACCEPT_MS => ACCEPT_MS)
        port map (clk => clk50, tick_ms => tick_ms, power_on => on_sync,
                  door_open => door_open, reset_sale => reset_press,
                  token_pulse => token_pulse, drop_pulse => drop_pulse,
                  chute_blocked => chute_blocked, sensors_ready => sensors_ready,
                  key_valid => k_valid, key_char => k_char,
                  card_pulse => rfid_card_pulse,
                  motor_a => motor_a, motor_b => motor_b, servo_mode => servo_state,
                  leds => ledr(3 downto 0), credit => open, selected => open,
                  stock_a => open, stock_b => open, page => page,
                  lcd_line1 => lcd_line1, lcd_line2 => lcd_line2,
                  sound => audio_gate);

    coin_gate : entity work.servo_3pos_pwm
        generic map (CLOCK_HZ => CLOCK_HZ)
        port map (clk => clk50, enabled => '1',
                  mode => servo_state, servo_signal => servo_pwm);

    lcd : entity work.lcd_pcf8574_i2c
        generic map (CLOCK_HZ => CLOCK_HZ, I2C_ADDR => LCD_I2C_ADDR)
        port map (clk => clk50, tick_ms => tick_ms, enabled => '1',
                  line1 => lcd_line1, line2 => lcd_line2,
                  lcd_sda => lcd_sda, lcd_scl => lcd_scl);

    reader : entity work.rc522_poll_uid
        generic map (CLOCK_HZ => CLOCK_HZ)
        port map (clk => clk50, tick_ms => tick_ms,
                  enable => on_sync and not door_open,
                  miso => rfid_miso, mosi => rfid_mosi, sck => rfid_sck,
                  ss_n => rfid_ss_n, rst => rfid_rst,
                  card_pulse => rfid_card_pulse);

    hex5 <= glyph(page(1));
    hex4 <= glyph(page(2));
    hex3 <= glyph(page(3));
    hex2 <= glyph(page(4));
    hex1 <= glyph(page(5));
    hex0 <= glyph(page(6));
end architecture;
