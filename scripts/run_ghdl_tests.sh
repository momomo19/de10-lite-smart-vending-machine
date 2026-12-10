#!/usr/bin/env bash
# Runs both testbenches with the open-source GHDL simulator (no Quartus/ModelSim needed).
# Usage: ./scripts/run_ghdl_tests.sh      (requires: ghdl, e.g. `sudo apt install ghdl`)
set -euo pipefail
cd "$(dirname "$0")/../fpga"
W="$(mktemp -d)"
trap 'rm -rf "$W"' EXIT

echo "== Analyzing full design + regression testbench =="
ghdl -a --std=08 --workdir="$W" sensor_input.vhd keypad.vhd vending_core_v2.vhd \
  servo_3pos_pwm.vhd pcf8574_i2c_write.vhd lcd_pcf8574_i2c.vhd rc522_spi_reg.vhd \
  rc522_poll_uid.vhd vending_de10.vhd tb_final_regression.vhd

echo "== Regression: tb_final_regression =="
OUT=$(ghdl -r --std=08 --workdir="$W" tb_final_regression --stop-time=5us 2>&1 | tee /dev/stderr)
echo "$OUT" | grep -q "PASS:" || { echo "FAIL: regression did not report PASS"; exit 1; }

echo "== LCD I2C smoke test: tb_lcd_i2c =="
ghdl -a --std=08 --workdir="$W" tb_lcd_i2c.vhd
# The testbench prints PASS at ~50 ms; its own 65 ms watchdog then raises an
# error regardless, so stop the run at 60 ms and look for the PASS line.
OUT=$(ghdl -r --std=08 --workdir="$W" tb_lcd_i2c --stop-time=60ms 2>&1 | tee /dev/stderr)
echo "$OUT" | grep -q "PASS:" || { echo "FAIL: LCD test did not report PASS"; exit 1; }
echo "All simulations passed."
