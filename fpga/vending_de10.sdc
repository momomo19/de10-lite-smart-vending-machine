create_clock -name fpga_clk -period 20.000 [get_ports {clk50}]
# External inputs have no timing relationship with the oscillator.
set_false_path -from [get_ports {on_sw key0_n token_in drop_in door_in keypad_col[*] bonus_light[*] rfid_miso}]
