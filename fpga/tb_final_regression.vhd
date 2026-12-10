library ieee;
use ieee.std_logic_1164.all;

-- Behavioral regression for the two-motor/one-conveyor V2 machine.
-- All millisecond durations are scaled down for fast ModelSim simulation.
entity tb_final_regression is end entity;

architecture test of tb_final_regression is
    signal clk : std_logic := '0';
    signal power_on, door_open, reset_sale : std_logic := '0';
    signal token_pulse, drop_pulse, chute_blocked : std_logic := '0';
    signal key_valid, card_pulse : std_logic := '0';
    signal key_char : character := ' ';
    signal motor_a, motor_b, sound : std_logic;
    signal servo_mode : std_logic_vector(1 downto 0);
    signal leds : std_logic_vector(3 downto 0);
    signal credit, stock_a, stock_b : natural range 0 to 9;
    signal selected : natural range 0 to 2;
    signal page : string(1 to 6);
    signal lcd_line1, lcd_line2 : string(1 to 16);
begin
    clk <= not clk after 5 ns;

    dut : entity work.vending_core_v2
        generic map (MOTOR_A_MS => 8, MOTOR_B_MS => 8,
                     VERIFY_MS => 14, REFUND_MS => 6,
                     ACCEPT_MS => 6, SUCCESS_MS => 8,
                     DROP_BLANK_MS => 3, INITIAL_A => 3, INITIAL_B => 3)
        port map (
            clk => clk, tick_ms => '1', power_on => power_on,
            door_open => door_open, reset_sale => reset_sale,
            token_pulse => token_pulse, drop_pulse => drop_pulse,
            chute_blocked => chute_blocked, sensors_ready => '1',
            key_valid => key_valid, key_char => key_char,
            card_pulse => card_pulse,
            motor_a => motor_a, motor_b => motor_b,
            servo_mode => servo_mode, leds => leds,
            credit => credit, stock_a => stock_a, stock_b => stock_b,
            selected => selected, page => page,
            lcd_line1 => lcd_line1, lcd_line2 => lcd_line2,
            sound => sound
        );

    stimulus : process
        procedure clocks(n : positive) is
        begin
            for i in 1 to n loop
                wait until rising_edge(clk);
                wait for 1 ns;
            end loop;
        end procedure;
        procedure press_key(c : character) is
        begin
            key_char <= c; key_valid <= '1'; clocks(1);
            key_valid <= '0'; clocks(1);
        end procedure;
        procedure coin is
        begin
            token_pulse <= '1'; clocks(1);
            token_pulse <= '0'; clocks(1);
        end procedure;
        procedure card_tap is
        begin
            card_pulse <= '1'; clocks(1);
            card_pulse <= '0'; clocks(1);
        end procedure;
        procedure delivered is
        begin
            drop_pulse <= '1'; clocks(1);
            drop_pulse <= '0'; clocks(1);
        end procedure;
    begin
        clocks(2);
        assert page = "   OFF" and motor_a = '0' and motor_b = '0'
            report "Startup should be OFF with motors stopped" severity failure;
        power_on <= '1'; clocks(3);
        assert page = "SEL C0" and credit = 0
            report "Start was not idle" severity failure;

        -- Reproduce the real bug: delivery IR can be blocked while collecting
        -- coins, WITHOUT causing an immediate ERROR before checkout.
        press_key('2');
        chute_blocked <= '1'; clocks(4);
        assert page /= " ERROR" and selected = 2
            report "Premature ERROR with no credit" severity failure;
        coin;
        assert credit = 1 and page /= " ERROR" and
               motor_a = '0' and motor_b = '0'
            report "Product 2 failed while collecting first coin" severity failure;
        coin;
        assert credit = 2 and page /= " ERROR" and
               motor_a = '0' and motor_b = '0'
            report "Product 2 failed while collecting second coin" severity failure;
        chute_blocked <= '0'; clocks(2);
        coin;
        assert credit = 3 and page = " run 2" and
               motor_a = '0' and motor_b = '1'
            report "Product 2 must run ONLY motor B at full price" severity failure;
        clocks(10);
        assert page = " CHECK" and motor_a = '0' and motor_b = '0'
            report "Motor time or CHECK transition is wrong" severity failure;
        delivered;
        clocks(2);
        assert stock_b = 2 and credit = 0 and servo_mode = "01"
            report "Delivery did not decrement B/accept payment" severity failure;
        clocks(20);
        assert page = "SEL C0" and stock_b = 2
            report "B success did not return to selection" severity failure;

        -- Product 1 must run ONLY its own belt (motor A).
        press_key('1');
        coin;
        assert credit = 1 and page /= " ERROR" and motor_a = '0'
            report "Product 1 first coin misbehaved" severity failure;
        coin;
        assert motor_a = '1' and motor_b = '0' and page = " run 1"
            report "Product 1 must run ONLY motor A" severity failure;
        -- The falling 2nd coin passes the delivery sensor right at the start:
        -- it must be IGNORED, not counted as a delivered product.
        delivered;
        clocks(8); -- belt time over: must now WAIT in CHECK, not succeed
        assert page = " CHECK" and stock_a = 3
            report "Falling coin was counted as a delivered product" severity failure;
        delivered; -- the real product falls past the sensor
        clocks(10);
        assert stock_a = 2 and credit = 0
            report "Early delivery pulse was not remembered" severity failure;
        clocks(20);
        assert page = "SEL C0"
            report "Product 1 success did not return to idle" severity failure;

        -- No delivery must yield an error ONLY after the full CHECK timeout.
        press_key('1'); card_tap; -- mock RFID card: no coins escrowed
        assert motor_a = '1' and motor_b = '0'
            report "Card transaction did not start conveyor" severity failure;
        clocks(9);
        assert page = " CHECK" and sound = '0'
            report "Unexpected error before delivery timeout" severity failure;
        clocks(6);
        assert page = " CHECK"
            report "Premature error during CHECK" severity failure;
        clocks(10);
        assert page = " ERROR" and sound = '1'
            report "Missing timeout ERROR" severity failure;
        reset_sale <= '1'; clocks(1); reset_sale <= '0'; clocks(2);
        assert page = "SEL C0" and sound = '0'
            report "KEY0 failed to clear error and mute buzzer" severity failure;

        -- SW0 OFF -> ON must also stop motors, silence ERROR, keep stock.
        press_key('2'); card_tap;
        assert motor_a = '0' and motor_b = '1'
            report "Motor missing before switch off" severity failure;
        power_on <= '0'; wait for 1 ns;
        assert motor_a = '0' and motor_b = '0'
            report "SW0 did not stop motors immediately" severity failure;
        clocks(2);
        assert page = "   OFF" and sound = '0'
            report "SW0 did not clear output states" severity failure;
        power_on <= '1'; clocks(3);
        assert page = "SEL C0" and stock_a = 2 and stock_b = 2
            report "Power cycle did not restore selection/preserve stock" severity failure;

        door_open <= '1'; clocks(2);
        assert motor_a = '0' and motor_b = '0' and servo_mode = "00"
            report "Service door did not interlock conveyor" severity failure;

        report "PASS: partial coins, both conveyor motors, delivery, timeout, KEY0, SW0, stocks, service" severity note;
        wait;
    end process;
end architecture;
