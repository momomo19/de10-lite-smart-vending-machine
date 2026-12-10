library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-- MFRC522 reader polling REQA, then ISO14443A cascade-level-1 anticollision.
-- This is a PROVISIONAL hardware-specific integration for *MFRC522 RC522*
-- (SPI, 13.56 MHz) modules. It is NOT for UART RFID readers.
-- A clean pulse is emitted for a detected 4-byte UID with valid BCC.
-- No payment is made: a presented card only AUTHORISES A MOCK PAYMENT.
-- The code accepts any valid 4-byte UID for demonstration, not security.
entity rc522_poll_uid is
    generic (CLOCK_HZ : positive := 50_000_000);
    port (
        clk, tick_ms, enable : in std_logic;
        miso : in std_logic;
        mosi, sck, ss_n, rst : out std_logic;
        card_pulse : out std_logic
    );
end entity;
architecture rtl of rc522_poll_uid is
    type phase_t is (warmup, issue_op, wait_op, pause_after_card);
    signal phase : phase_t := warmup;
    signal step : natural range 0 to 36 := 0;
    signal warm_ms : natural range 0 to 60 := 0;
    signal wait_ms : natural range 0 to 30 := 0;
    signal pause_ms : natural range 0 to 500 := 0;
    signal missed : natural range 0 to 4 := 0;
    signal latched : std_logic := '0';
    signal uid0, uid1, uid2, uid3, bcc : std_logic_vector(7 downto 0) := (others => '0');
    signal spi_req, spi_done, spi_busy : std_logic := '0';
    signal address : std_logic_vector(5 downto 0);
    signal do_read : std_logic;
    signal data_out, data_in : std_logic_vector(7 downto 0);
    signal card_r : std_logic := '0';
begin
    card_pulse <= card_r;
    rst <= '0' when enable = '0' or (phase = warmup and warm_ms < 20) else '1';

    spi : entity work.rc522_spi_reg
        generic map (CLOCK_HZ => CLOCK_HZ, SPI_HZ => 1_000_000)
        port map (clk => clk, request => spi_req,
                  reg_addr => address, reg_read => do_read,
                  write_data => data_out, read_data => data_in,
                  busy => spi_busy, done => spi_done,
                  miso => miso, mosi => mosi, sck => sck, cs_n => ss_n);

    -- Constant register program; reads at steps 17, 18, 19, 29, 30,
    -- 31 and the five UID bytes at steps 32..36.
    process(all)
    begin
        address <= std_logic_vector(to_unsigned(16#01#, 6));
        do_read <= '0';
        data_out <= (others => '0');
        case step is
            when 0  => address <= "000001"; data_out <= x"0F"; -- soft reset
            when 1  => address <= "101010"; data_out <= x"8D"; -- TMode
            when 2  => address <= "101011"; data_out <= x"3E"; -- TPrescaler
            when 3  => address <= "101100"; data_out <= x"00"; -- TReloadH
            when 4  => address <= "101101"; data_out <= x"1E"; -- TReloadL
            when 5  => address <= "010101"; data_out <= x"40"; -- TxASK
            when 6  => address <= "010001"; data_out <= x"3D"; -- Mode
            when 7  => address <= "010100"; data_out <= x"83"; -- TxControl, antenna
            when 8  => address <= "000001"; data_out <= x"00"; -- idle
            when 9  => address <= "000100"; data_out <= x"7F"; -- clear IRQ
            when 10 => address <= "001010"; data_out <= x"80"; -- flush FIFO
            when 11 => address <= "001001"; data_out <= x"26"; -- REQA
            when 12 => address <= "001101"; data_out <= x"07"; -- 7-bit transmit
            when 13 => address <= "000001"; data_out <= x"0C"; -- transceive
            when 14 => address <= "001101"; data_out <= x"87"; -- start send
            when 15 => address <= "000100"; do_read <= '1'; -- ComIrq poll
            when 16 => address <= "000110"; do_read <= '1'; -- ErrorReg
            when 17 => address <= "001010"; do_read <= '1'; -- FIFOLevel
            when 18 => address <= "000001"; data_out <= x"00"; -- idle
            when 19 => address <= "000100"; data_out <= x"7F"; -- clear IRQ
            when 20 => address <= "001010"; data_out <= x"80"; -- flush FIFO
            when 21 => address <= "001001"; data_out <= x"93"; -- anticollision CL1
            when 22 => address <= "001001"; data_out <= x"20";
            when 23 => address <= "001101"; data_out <= x"00"; -- whole bytes
            when 24 => address <= "000001"; data_out <= x"0C";
            when 25 => address <= "001101"; data_out <= x"80"; -- start send
            when 26 => address <= "000100"; do_read <= '1'; -- ComIrq poll
            when 27 => address <= "000110"; do_read <= '1'; -- ErrorReg
            when 28 => address <= "001010"; do_read <= '1'; -- FIFOLevel
            when 29 | 30 | 31 | 32 | 33 =>
                address <= "001001"; do_read <= '1'; -- UID 0..3 and BCC
            when others =>
                address <= "000001"; data_out <= x"00";
        end case;
    end process;

    process(clk)
    begin
        if rising_edge(clk) then
            spi_req <= '0';
            card_r <= '0';
            if enable = '0' then
                phase <= warmup;
                step <= 0;
                warm_ms <= 0;
                wait_ms <= 0;
                pause_ms <= 0;
                latched <= '0';
                missed <= 0;
            else
                if tick_ms = '1' then
                    if phase = warmup and warm_ms < 60 then warm_ms <= warm_ms + 1; end if;
                    if (step = 15 or step = 26) and phase /= warmup and wait_ms < 30 then
                        wait_ms <= wait_ms + 1;
                    end if;
                end if;
                case phase is
                    when warmup =>
                        if warm_ms >= 60 then
                            phase <= issue_op;
                            step <= 0;
                        end if;
                    when issue_op =>
                        if spi_busy = '0' then
                            spi_req <= '1';
                            phase <= wait_op;
                        end if;
                    when wait_op =>
                        if spi_done = '1' then
                            case step is
                                when 0 =>
                                    -- Allow the MFRC522 to complete soft reset.
                                    step <= 1;
                                    pause_ms <= 0;
                                    phase <= pause_after_card;
                                when 7 => step <= 8;
                                when 14 =>
                                    wait_ms <= 0;
                                    step <= 15;
                                when 15 =>
                                    if data_in(5) = '1' or data_in(4) = '1' then
                                        step <= 16;
                                    elsif wait_ms >= 20 or data_in(0) = '1' then
                                        step <= 8;
                                        if missed < 4 then missed <= missed + 1; end if;
                                        if missed >= 2 then latched <= '0'; end if;
                                    else step <= 15;
                                    end if;
                                when 16 =>
                                    if (data_in and x"1B") /= x"00" then step <= 8;
                                    else step <= 17; end if;
                                when 17 =>
                                    if unsigned(data_in) >= 2 then step <= 18;
                                    else step <= 8; end if;
                                when 25 =>
                                    wait_ms <= 0;
                                    step <= 26;
                                when 26 =>
                                    if data_in(5) = '1' or data_in(4) = '1' then
                                        step <= 27;
                                    elsif wait_ms >= 20 or data_in(0) = '1' then
                                        step <= 8;
                                    else step <= 26; end if;
                                when 27 =>
                                    if (data_in and x"1B") /= x"00" then step <= 8;
                                    else step <= 28; end if;
                                when 28 =>
                                    if unsigned(data_in) >= 5 then step <= 29;
                                    else step <= 8; end if;
                                when 29 => uid0 <= data_in; step <= 30;
                                when 30 => uid1 <= data_in; step <= 31;
                                when 31 => uid2 <= data_in; step <= 32;
                                when 32 => uid3 <= data_in; step <= 33;
                                when 33 =>
                                    bcc <= data_in;
                                    if (uid0 xor uid1 xor uid2 xor uid3) = data_in then
                                        if latched = '0' then card_r <= '1'; end if;
                                        latched <= '1';
                                        missed <= 0;
                                    end if;
                                    pause_ms <= 0;
                                    phase <= pause_after_card;
                                    step <= 8;
                                when others =>
                                    if step < 33 then step <= step + 1;
                                    else step <= 8; end if;
                            end case;
                            if step /= 0 and step /= 33 then phase <= issue_op; end if;
                        end if;
                    when pause_after_card =>
                        if tick_ms = '1' then
                            if (step = 1 and pause_ms >= 50) or (step /= 1 and pause_ms >= 200) then
                                phase <= issue_op;
                                pause_ms <= 0;
                            else pause_ms <= pause_ms + 1; end if;
                        end if;
                end case;
            end if;
        end if;
    end process;
end architecture;
