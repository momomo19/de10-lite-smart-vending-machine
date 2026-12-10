library ieee;
use ieee.std_logic_1164.all;

-- V2 application logic: original token/door/keypad/stock logic plus
-- escrow gate and simulated RFID card transactions.
-- card_pulse must be a clean, one-clock pulse from an RFID protocol decoder.
entity vending_core_v2 is
    generic (
        PRICE_A     : positive range 1 to 9 := 2;
        PRICE_B     : positive range 1 to 9 := 3;
        INITIAL_A   : natural range 0 to 9 := 2;
        INITIAL_B   : natural range 0 to 9 := 2;
        MOTOR_A_MS  : positive := 3000;
        MOTOR_B_MS  : positive := 3000;
        VERIFY_MS   : positive := 5000;
        SUCCESS_MS  : positive := 1100;
        REFUND_MS   : positive := 800;
        ACCEPT_MS   : positive := 800;
        -- Ignore the delivery sensor for the first part of the belt run.
        -- The last coin is still falling into escrow when DISPENSE starts;
        -- if it passes the delivery sensor it must NOT count as a product.
        DROP_BLANK_MS : natural := 500
    );
    port (
        clk, tick_ms, power_on, door_open, reset_sale : in std_logic;
        token_pulse, drop_pulse, chute_blocked, sensors_ready : in std_logic;
        key_valid : in std_logic;
        key_char : in character;
        card_pulse : in std_logic;
        motor_a, motor_b : out std_logic;
        -- Servo: 00 = hold/neutral, 01 = accept coins, 10 = return coins.
        servo_mode : out std_logic_vector(1 downto 0);
        leds : out std_logic_vector(3 downto 0);
        credit, stock_a, stock_b : out natural range 0 to 9;
        selected : out natural range 0 to 2;
        page : out string(1 to 6);
        lcd_line1, lcd_line2 : out string(1 to 16);
        sound : out std_logic
    );
end entity;

architecture rtl of vending_core_v2 is
    type state_t is (off_st, idle, select_st, wait_credit, sold_out,
                     dispense, verify, accept_coins, refund_coins,
                     success, error_st, service);
    signal state : state_t := off_st;
    signal balance : natural range 0 to 9 := 0;
    signal product : natural range 0 to 2 := 0;
    signal count_a : natural range 0 to 9 := INITIAL_A;
    signal count_b : natural range 0 to 9 := INITIAL_B;
    signal price, stock : natural range 0 to 9;
    signal motor_ms : positive;
    constant MAX_ELAPSED : natural := MOTOR_A_MS + MOTOR_B_MS + VERIFY_MS + SUCCESS_MS + REFUND_MS + ACCEPT_MS + 2000;
    signal elapsed : natural range 0 to MAX_ELAPSED := 0;
    signal display_ms : natural range 0 to 1599 := 0;
    signal early_drop, fault, card_sale : std_logic := '0';

    function digit(n : natural) return character is
    begin
        return character'val(character'pos('0') + n);
    end;
    function pad16(s : string) return string is
        variable result : string(1 to 16) := (others => ' ');
    begin
        for i in s'range loop
            if i-s'low+1 <= 16 then
                result(i-s'low+1) := s(i);
            end if;
        end loop;
        return result;
    end;
begin
    price <= PRICE_B when product = 2 else PRICE_A;
    stock <= count_b when product = 2 else count_a;
    motor_ms <= MOTOR_B_MS when product = 2 else MOTOR_A_MS;
    selected <= product;
    credit <= balance;
    stock_a <= count_a;
    stock_b <= count_b;

    -- Outputs are explicitly gated by door/off/reset for safety.
    -- One belt per product: only the selected product's motor runs
    -- (project task 9a). Product 1 -> ENA / motor A, product 2 -> ENB / motor B.
    motor_a <= '1' when state = dispense and product = 1 and
                          power_on = '1' and door_open = '0' and reset_sale = '0' else '0';
    motor_b <= '1' when state = dispense and product = 2 and
                          power_on = '1' and door_open = '0' and reset_sale = '0' else '0';
    servo_mode <= "01" when state = accept_coins and power_on = '1' and door_open = '0' else
                  "10" when state = refund_coins and power_on = '1' and door_open = '0' else
                  "00";

    process(clk)
        variable next_balance : natural range 0 to 9;
        variable chosen_key : boolean;
        variable cancel_key : boolean;
        variable delivered : boolean;
    begin
        if rising_edge(clk) then
            next_balance := balance;
            delivered := false;
            chosen_key := key_valid = '1' and (key_char = '1' or key_char = '2');
            cancel_key := key_valid = '1' and key_char = '*';

            if tick_ms = '1' then
                if display_ms = 1599 then display_ms <= 0;
                else display_ms <= display_ms + 1;
                end if;
            end if;

            if power_on = '0' then
                -- SW0 OFF cancels the current transaction and clears every
                -- latched error/alarm, just like a fresh machine start.
                -- No physical coin return is possible while power is OFF;
                -- keep escrow credit so it can be refunded on restart.
                state <= off_st;
                fault <= '0';
                elapsed <= 0;
                display_ms <= 0;
                early_drop <= '0';
                card_sale <= '0';
                product <= 0;
            elsif door_open = '1' then
                if state = dispense or state = verify or state = accept_coins or state = refund_coins then fault <= '1'; end if;
                state <= service;
                elapsed <= 0;
                early_drop <= '0';
                card_sale <= '0';
                product <= 0;
                if state = service and key_valid = '1' and key_char = 'D' then
                    count_a <= INITIAL_A;
                    count_b <= INITIAL_B;
                end if;
            elsif reset_sale = '1' then
                -- KEY0 cancels the transaction and clears ERROR immediately.
                -- If paid coins remain in escrow, command their return.
                -- Do not truncate a physical gate movement already under way.
                if state = accept_coins or state = refund_coins then
                    null;
                else
                    fault <= '0';
                    elapsed <= 0;
                    if balance > 0 then
                        state <= refund_coins;
                    else
                        state <= idle;
                    end if;
                    product <= 0;
                    early_drop <= '0';
                    card_sale <= '0';
                end if;
            else
                if token_pulse = '1' and
                   (state = idle or state = select_st or state = wait_credit or state = sold_out) and
                   next_balance < 9 then
                    next_balance := next_balance + 1;
                end if;

                case state is
                    when off_st =>
                        -- Resume cleanly after SW0 OFF -> ON: never restore
                        -- an earlier ERROR or buzzer warning. If coins are
                        -- still in escrow, refund them before a new sale.
                        if balance > 0 then
                            state <= refund_coins;
                        else
                            state <= idle;
                        end if;
                        fault <= '0';
                        elapsed <= 0;

                    when service =>
                        -- Preserve the existing door/service fault handling.
                        -- Opening the service door is NOT a power-cycle reset.
                        if fault = '1' then state <= error_st;
                        else state <= idle;
                        end if;
                        elapsed <= 0;

                    when idle | select_st | wait_credit | sold_out =>
                        if cancel_key then
                            product <= 0;
                            if next_balance > 0 then
                                state <= refund_coins;
                                elapsed <= 0;
                            else
                                state <= idle;
                            end if;
                        elsif chosen_key then
                            if key_char = '1' then product <= 1;
                            else product <= 2;
                            end if;
                            state <= select_st;
                        elsif product /= 0 then
                            if stock = 0 then
                                state <= sold_out;
                            elsif sensors_ready = '0' then
                                state <= wait_credit;
                            -- NEVER fail just because the delivery IR
                            -- reports blocked while we are collecting coins.
                            -- Delivery is evaluated ONLY after payment and
                            -- the conveyor has been activated.
                            elsif next_balance > price then
                                -- No change-maker exists: return ALL coins on overpay.
                                state <= refund_coins;
                                elapsed <= 0;
                            elsif next_balance = price then
                                -- Cash purchase: coins remain in escrow until success.
                                card_sale <= '0';
                                state <= dispense;
                                elapsed <= 0;
                                early_drop <= '0';
                            elsif card_pulse = '1' and next_balance = 0 then
                                -- Card purchase: demonstration only; NO bank transfer.
                                card_sale <= '1';
                                state <= dispense;
                                elapsed <= 0;
                                early_drop <= '0';
                            else
                                state <= wait_credit;
                            end if;
                        end if;

                    when dispense =>
                        if drop_pulse = '1' and elapsed >= DROP_BLANK_MS then
                            early_drop <= '1';
                        end if;
                        if tick_ms = '1' then
                            if elapsed >= motor_ms - 1 then
                                state <= verify;
                                elapsed <= 0;
                            else elapsed <= elapsed + 1;
                            end if;
                        end if;

                    when verify =>
                        if early_drop = '1' or drop_pulse = '1' then
                            delivered := true;
                        elsif tick_ms = '1' then
                            if elapsed >= VERIFY_MS - 1 then
                                state <= error_st;
                                fault <= '1';
                                elapsed <= 0;
                            else elapsed <= elapsed + 1;
                            end if;
                        end if;

                    when accept_coins =>
                        if tick_ms = '1' then
                            if elapsed >= ACCEPT_MS - 1 then
                                state <= success;
                                elapsed <= 0;
                            else elapsed <= elapsed + 1;
                            end if;
                        end if;

                    when refund_coins =>
                        if tick_ms = '1' then
                            if elapsed >= REFUND_MS - 1 then
                                -- The servo has completed its timed return motion.
                                next_balance := 0;
                                fault <= '0';
                                state <= idle;
                                product <= 0;
                                elapsed <= 0;
                            else elapsed <= elapsed + 1;
                            end if;
                        end if;

                    when success =>
                        if tick_ms = '1' then
                            if elapsed >= SUCCESS_MS - 1 then
                                state <= idle;
                                product <= 0;
                                card_sale <= '0';
                                elapsed <= 0;
                            else elapsed <= elapsed + 1;
                            end if;
                        end if;

                    when error_st =>
                        -- Repeat a warning *pattern*, not a continuous tone.
                        -- Reset key clears ERROR through the high-priority branch.
                        if tick_ms = '1' then
                            if elapsed >= 999 then elapsed <= 0;
                            else elapsed <= elapsed + 1; end if;
                        end if;
                end case;
            end if;

            -- Product stock is reduced once and only once on proven delivery.
            if delivered then
                if product = 1 and count_a > 0 then count_a <= count_a - 1;
                elsif product = 2 and count_b > 0 then count_b <= count_b - 1;
                end if;
                if card_sale = '1' then
                    state <= success;
                else
                    -- The escrow gate accepts every physical coin, so
                    -- the cash amount must match the price exactly.
                    next_balance := 0;
                    state <= accept_coins;
                end if;
                elapsed <= 0;
                early_drop <= '0';
            end if;
            balance <= next_balance;
        end if;
    end process;

    process(all)
    begin
        leds <= "0000";
        sound <= '0';
        lcd_line1 <= pad16("SMART VENDING");
        lcd_line2 <= pad16("SELECT 1 OR 2");
        case state is
            when off_st =>
                page <= "   OFF";
                lcd_line1 <= pad16("MACHINE OFF");
                lcd_line2 <= pad16("SW0 TO START");
            when idle =>
                page <= "SEL C" & digit(balance);
                leds(0) <= '1';
                lcd_line1 <= pad16("SELECT PRODUCT");
                lcd_line2 <= pad16("CREDIT " & digit(balance));
            when select_st | wait_credit =>
                page <= "P" & digit(product) & "d" & digit(price) & "C" & digit(balance);
                leds(0) <= '1';
                lcd_line1 <= pad16("PROD " & digit(product) & " PRICE " & digit(price));
                lcd_line2 <= pad16("C" & digit(balance) & " / TAP RFID");
            when sold_out =>
                if display_ms < 800 then page <= "SOLD  ";
                else page <= "OUT   "; end if;
                lcd_line1 <= pad16("SOLD OUT");
                lcd_line2 <= pad16("SELECT OTHER");
            when dispense =>
                page <= " run " & digit(product);
                leds(1) <= '1';
                lcd_line1 <= pad16("DISPENSING");
                if card_sale = '1' then lcd_line2 <= pad16("CARD APPROVED");
                else lcd_line2 <= pad16("COIN PAYMENT"); end if;
            when verify =>
                page <= " CHECK";
                lcd_line1 <= pad16("CHECK DELIVERY");
                lcd_line2 <= pad16("PLEASE WAIT");
            when accept_coins =>
                page <= "ACCEPT";
                lcd_line1 <= pad16("PAYMENT COMPLETE");
                lcd_line2 <= pad16("ACCEPTING COINS");
            when refund_coins =>
                page <= "REFUnd";
                lcd_line1 <= pad16("CANCELLED");
                lcd_line2 <= pad16("RETURNING COINS");
            when success =>
                page <= "donEC" & digit(balance);
                leds(2) <= '1';
                lcd_line1 <= pad16("SUCCESS");
                lcd_line2 <= pad16("TAKE YOUR ITEM");
                if elapsed < 90 or (elapsed >= 175 and elapsed < 265) then sound <= '1'; end if;
            when error_st =>
                page <= " ERROR";
                leds(3) <= '1';
                lcd_line1 <= pad16("DELIVERY ERROR");
                lcd_line2 <= pad16("PRESS RESET");
                if elapsed < 140 or (elapsed >= 250 and elapsed < 390) or
                   (elapsed >= 500 and elapsed < 770) then sound <= '1'; end if;
            when service =>
                if display_ms < 800 then page <= "SERVIC";
                else page <= "ERVICE"; end if;
                leds(3) <= '1';
                lcd_line1 <= pad16("SERVICE MODE");
                lcd_line2 <= pad16("DOOR OPEN");
        end case;
    end process;
end architecture;
