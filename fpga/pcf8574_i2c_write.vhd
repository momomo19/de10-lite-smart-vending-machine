library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-- Write a single PCF8574 port byte over standard-mode, open-drain I2C.
-- One transaction: START, 7-bit-address + W, ACK, data, ACK, STOP.
-- SCL/SDA require pull-up resistors to the *3.3 V logic rail*.
-- No clock stretching or multi-master arbitration support.
entity pcf8574_i2c_write is
    generic (
        CLOCK_HZ : positive := 50_000_000;
        I2C_ADDR : std_logic_vector(6 downto 0) := "0100111"  -- 0x27
    );
    port (
        clk       : in std_logic;
        rst       : in std_logic;
        start     : in std_logic;
        data_in   : in std_logic_vector(7 downto 0);
        i2c_scl   : inout std_logic;
        i2c_sda   : inout std_logic;
        busy      : out std_logic;
        done      : out std_logic;
        ack_error : out std_logic
    );
end entity;

architecture rtl of pcf8574_i2c_write is
    function at_least_one(x : integer) return positive is
    begin
        if x < 1 then return 1; else return x; end if;
    end function;
    -- Each state lasts 5 us at 50 MHz. Actual SCL frequency is below 100 kHz.
    constant STEP_CYCLES : positive := at_least_one(CLOCK_HZ / 200_000);
    type state_t is (idle, start_low, bit_setup, bit_high, bit_down,
                     ack_setup, ack_high, ack_down,
                     stop_setup, stop_high, stop_release, finished);
    signal st : state_t := idle;
    signal step_counter : natural range 0 to STEP_CYCLES-1 := 0;
    signal scl_low, sda_low : std_logic := '0';
    signal payload : std_logic_vector(7 downto 0) := (others => '0');
    signal shift_reg : std_logic_vector(7 downto 0) := (others => '0');
    signal bit_index : natural range 0 to 7 := 7;
    signal byte_index : natural range 0 to 1 := 0;
    signal error_r, done_r : std_logic := '0';
begin
    -- NEVER drive logic-high on an I2C wire; release it to the pull-up.
    i2c_scl <= '0' when scl_low = '1' else 'Z';
    i2c_sda <= '0' when sda_low = '1' else 'Z';
    busy <= '0' when st = idle else '1';
    done <= done_r;
    ack_error <= error_r;

    process(clk)
    begin
        if rising_edge(clk) then
            done_r <= '0';
            if rst = '1' then
                st <= idle;
                scl_low <= '0';
                sda_low <= '0';
                step_counter <= 0;
                error_r <= '0';
                byte_index <= 0;
                bit_index <= 7;
            elsif st = idle then
                step_counter <= 0;
                scl_low <= '0';
                sda_low <= '0';
                if start = '1' then
                    payload <= data_in;
                    shift_reg <= I2C_ADDR & '0';
                    bit_index <= 7;
                    byte_index <= 0;
                    error_r <= '0';
                    -- SDA goes low while SCL is high: START condition.
                    sda_low <= '1';
                    st <= start_low;
                end if;
            elsif step_counter /= STEP_CYCLES-1 then
                step_counter <= step_counter + 1;
            else
                step_counter <= 0;
                case st is
                    when start_low =>
                        scl_low <= '1';
                        st <= bit_setup;
                    when bit_setup =>
                        -- Data changes only while SCL is low.
                        if shift_reg(bit_index) = '0' then
                            sda_low <= '1';
                        else
                            sda_low <= '0';
                        end if;
                        st <= bit_high;
                    when bit_high =>
                        scl_low <= '0';
                        st <= bit_down;
                    when bit_down =>
                        scl_low <= '1';
                        if bit_index = 0 then
                            st <= ack_setup;
                        else
                            bit_index <= bit_index - 1;
                            st <= bit_setup;
                        end if;
                    when ack_setup =>
                        sda_low <= '0';  -- release SDA so target may ACK
                        st <= ack_high;
                    when ack_high =>
                        scl_low <= '0';
                        st <= ack_down;
                    when ack_down =>
                        if to_x01(i2c_sda) /= '0' then
                            error_r <= '1';
                        end if;
                        scl_low <= '1';
                        if byte_index = 0 then
                            byte_index <= 1;
                            shift_reg <= payload;
                            bit_index <= 7;
                            st <= bit_setup;
                        else
                            st <= stop_setup;
                        end if;
                    when stop_setup =>
                        scl_low <= '1';
                        sda_low <= '1';
                        st <= stop_high;
                    when stop_high =>
                        scl_low <= '0';
                        st <= stop_release;
                    when stop_release =>
                        sda_low <= '0'; -- SDA rises while SCL high: STOP
                        st <= finished;
                    when finished =>
                        done_r <= '1';
                        st <= idle;
                    when others =>
                        st <= idle;
                end case;
            end if;
        end if;
    end process;
end architecture;
