# Vending machine simulation for the submission video.
# In ModelSim's Transcript, inside Vending_Machine_V2\source:  do simulate_final_video.do
if {[file exists work]} { vdel -lib work -all }
vlib work
vcom -2008 sensor_input.vhd
vcom -2008 keypad.vhd
vcom -2008 vending_core_v2.vhd
vcom -2008 tb_final_regression.vhd
vsim -voptargs=+acc work.tb_final_regression

add wave -divider "Inputs"
add wave -label clk          sim:/tb_final_regression/clk
add wave -label power_on     sim:/tb_final_regression/power_on
add wave -label door_open    sim:/tb_final_regression/door_open
add wave -label KEY0_reset   sim:/tb_final_regression/reset_sale
add wave -label key_valid    sim:/tb_final_regression/key_valid
add wave -label key_char     -radix ascii sim:/tb_final_regression/key_char
add wave -label coin_pulse   sim:/tb_final_regression/token_pulse
add wave -label drop_pulse   sim:/tb_final_regression/drop_pulse
add wave -label card_pulse   sim:/tb_final_regression/card_pulse

add wave -divider "State machine"
add wave -label STATE        sim:/tb_final_regression/dut/state
add wave -label display      -radix ascii sim:/tb_final_regression/page
add wave -label credit       -radix unsigned sim:/tb_final_regression/credit
add wave -label stock_A      -radix unsigned sim:/tb_final_regression/stock_a
add wave -label stock_B      -radix unsigned sim:/tb_final_regression/stock_b

add wave -divider "Outputs"
add wave -label motor_A_belt1 sim:/tb_final_regression/motor_a
add wave -label motor_B_belt2 sim:/tb_final_regression/motor_b
add wave -label servo_mode    sim:/tb_final_regression/servo_mode
add wave -label buzzer        sim:/tb_final_regression/sound
add wave -label LEDs_R3_R0    sim:/tb_final_regression/leds

run 1500 ns
wave zoom full
