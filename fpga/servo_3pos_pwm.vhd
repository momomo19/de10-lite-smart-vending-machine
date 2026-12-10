library ieee;
use ieee.std_logic_1164.all;

-- Standard hobby-servo PWM. Calibration values must match the real servo.
entity servo_3pos_pwm is
    generic (
        CLOCK_HZ       : positive := 50_000_000;
        PERIOD_US      : positive := 20_000;
        HOLD_US        : positive := 1_500;
        ACCEPT_US      : positive := 1_000;
        RETURN_US      : positive := 2_000
    );
    port (
        clk : in std_logic;
        enabled : in std_logic;
        mode : in std_logic_vector(1 downto 0);
        servo_signal : out std_logic
    );
end entity;
architecture rtl of servo_3pos_pwm is
    constant CLOCKS_PER_US : positive := CLOCK_HZ / 1_000_000;
    constant PERIOD_CYCLES : positive := PERIOD_US * CLOCKS_PER_US;
    signal pos : natural range 0 to PERIOD_CYCLES - 1 := 0;
    signal pulse_us : positive := HOLD_US;
begin
    assert CLOCK_HZ mod 1_000_000 = 0
        report "Servo CLK must be divisible by 1 MHz" severity failure;
    assert HOLD_US < PERIOD_US and ACCEPT_US < PERIOD_US and RETURN_US < PERIOD_US
        report "Servo pulses must be shorter than the frame" severity failure;
    pulse_us <= ACCEPT_US when mode = "01" else
                RETURN_US when mode = "10" else HOLD_US;
    servo_signal <= '1' when enabled = '1' and pos < pulse_us * CLOCKS_PER_US else '0';
    process(clk)
    begin
        if rising_edge(clk) then
            if pos = PERIOD_CYCLES - 1 then pos <= 0;
            else pos <= pos + 1; end if;
        end if;
    end process;
end architecture;
