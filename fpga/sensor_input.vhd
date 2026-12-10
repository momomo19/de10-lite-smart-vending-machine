library ieee;
use ieee.std_logic_1164.all;

entity sensor_input is
    generic (STABLE_SAMPLES : positive := 2);
    port (
        clk, sample, active_raw : in std_logic;
        active, passage, ready : out std_logic
    );
end entity;

architecture rtl of sensor_input is
    signal meta, synced : std_logic := '0';
    signal level : std_logic := '0';
    signal good_samples : natural range 0 to STABLE_SAMPLES := 0;
    signal valid, armed, candidate : std_logic := '0';
begin
    active <= level;
    ready <= valid;

    process(clk)
    begin
        if rising_edge(clk) then
            -- Synchronize the external pin before using it in the state machine.
            meta <= active_raw;
            synced <= meta;
            passage <= '0';

            if sample = '1' then
                if synced /= candidate then
                    candidate <= synced;
                    good_samples <= 1;
                elsif good_samples < STABLE_SAMPLES then
                    good_samples <= good_samples + 1;
                end if;

                if (STABLE_SAMPLES = 1 or
                    (synced = candidate and good_samples >= STABLE_SAMPLES - 1)) then
                    valid <= '1';
                    level <= synced;
                    if synced = '0' then
                        armed <= '1';
                    elsif armed = '1' then
                        passage <= '1';
                        armed <= '0';
                    end if;
                end if;
            end if;
        end if;
    end process;
end architecture;
