library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-- Simulation-only smoke test for the NEW I2C LCD writer.
-- Samples first I2C start, first address (0x4E = 0x27 write), and port byte 0x38.
-- This model does not ACK, so it verifies transmission only, not hardware readiness.
entity tb_lcd_i2c is
end entity;

architecture sim of tb_lcd_i2c is
    signal clk : std_logic := '0';
    signal tick_ms : std_logic := '0';
    signal count_ms : natural range 0 to 999 := 0;
    signal sda, scl : std_logic := 'H';
    signal lcd_enabled : std_logic := '1';
    signal line1 : string(1 to 16) := "SELECT PRODUCT  ";
    signal line2 : string(1 to 16) := "CREDIT 0        ";
begin
    clk <= not clk after 500 ns; -- 1 MHz for fast test
    -- Weak pulls to represent the I2C bus; master drives 0 or Z.
    sda <= 'H';
    scl <= 'H';
    dut : entity work.lcd_pcf8574_i2c
        generic map (CLOCK_HZ => 1_000_000, I2C_ADDR => "0100111")
        port map (clk => clk, tick_ms => tick_ms, enabled => lcd_enabled,
                  line1 => line1, line2 => line2, lcd_sda => sda, lcd_scl => scl);
    process(clk)
    begin
        if rising_edge(clk) then
            tick_ms <= '0';
            if count_ms = 999 then
                count_ms <= 0;
                tick_ms <= '1';
            else
                count_ms <= count_ms + 1;
            end if;
        end if;
    end process;

    process
        variable received : std_logic_vector(7 downto 0);
    begin
        -- Start: SDA low while SCL is released high.
        wait until sda'event and sda = '0' and to_x01(scl) = '1';
        for bitno in 7 downto 0 loop
            wait until rising_edge(scl);
            received(bitno) := to_x01(sda);
        end loop;
        assert received = x"4E"
            report "Wrong PCF8574 address/write byte, expected 0x4E" severity failure;
        wait until rising_edge(scl); -- unused ACK clock (NACK in this standalone test)
        for bitno in 7 downto 0 loop
            wait until rising_edge(scl);
            received(bitno) := to_x01(sda);
        end loop;
        assert received = x"38"
            report "Wrong first LCD init port byte, expected 0x38" severity failure;
        report "PASS: I2C LCD first address and initialization byte" severity note;
        wait;
    end process;
    process
    begin
        wait for 65 ms;
        assert false report "Timeout waiting for initial I2C LCD bytes" severity failure;
        wait;
    end process;
end architecture;
