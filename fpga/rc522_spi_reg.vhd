library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-- MFRC522 mode-0 SPI: one register read/write in two 8-bit frames.
entity rc522_spi_reg is
    generic (CLOCK_HZ : positive := 50_000_000; SPI_HZ : positive := 1_000_000);
    port (
        clk : in std_logic;
        request : in std_logic;
        reg_addr : in std_logic_vector(5 downto 0);
        reg_read : in std_logic;
        write_data : in std_logic_vector(7 downto 0);
        read_data : out std_logic_vector(7 downto 0);
        busy, done : out std_logic;
        miso : in std_logic;
        mosi, sck, cs_n : out std_logic
    );
end entity;
architecture rtl of rc522_spi_reg is
    constant HALF_CLOCKS : positive := CLOCK_HZ / (2 * SPI_HZ);
    type phase_t is (idle, shift_addr, shift_data, finish);
    signal phase : phase_t := idle;
    signal clkcnt : natural range 0 to HALF_CLOCKS - 1 := 0;
    signal bitpos : natural range 0 to 7 := 7;
    signal clock_hi : std_logic := '0';
    signal tx_shift : std_logic_vector(7 downto 0) := (others => '0');
    signal rx_shift : std_logic_vector(7 downto 0) := (others => '0');
    signal wr_latched : std_logic_vector(7 downto 0) := (others => '0');
    signal cs_r : std_logic := '1';
    signal done_r : std_logic := '0';
begin
    assert CLOCK_HZ >= 2 * SPI_HZ and CLOCK_HZ mod (2 * SPI_HZ) = 0
        report "SPI clock must divide FPGA clock" severity failure;
    busy <= '0' when phase = idle else '1';
    done <= done_r;
    cs_n <= cs_r;
    sck <= clock_hi;
    mosi <= tx_shift(7);
    read_data <= rx_shift;
    process(clk)
    begin
        if rising_edge(clk) then
            done_r <= '0';
            case phase is
                when idle =>
                    clock_hi <= '0';
                    cs_r <= '1';
                    clkcnt <= 0;
                    if request = '1' then
                        wr_latched <= write_data;
                        tx_shift <= reg_read & reg_addr & '0';
                        rx_shift <= (others => '0');
                        bitpos <= 7;
                        cs_r <= '0';
                        phase <= shift_addr;
                    end if;
                when shift_addr | shift_data =>
                    if clkcnt = HALF_CLOCKS - 1 then
                        clkcnt <= 0;
                        if clock_hi = '0' then
                            clock_hi <= '1';
                            if phase = shift_data then
                                rx_shift <= rx_shift(6 downto 0) & miso;
                            end if;
                        else
                            clock_hi <= '0';
                            tx_shift <= tx_shift(6 downto 0) & '0';
                            if bitpos = 0 then
                                bitpos <= 7;
                                if phase = shift_addr then
                                    phase <= shift_data;
                                    tx_shift <= wr_latched;
                                else
                                    phase <= finish;
                                end if;
                            else bitpos <= bitpos - 1;
                            end if;
                        end if;
                    else clkcnt <= clkcnt + 1;
                    end if;
                when finish =>
                    cs_r <= '1';
                    clock_hi <= '0';
                    done_r <= '1';
                    phase <= idle;
            end case;
        end if;
    end process;
end architecture;
