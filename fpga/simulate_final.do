# From ModelSim's Transcript, while inside the 'source' folder:
#   do simulate_final.do
if {[file exists work]} { vdel -lib work -all }
vlib work
vcom -2008 sensor_input.vhd
vcom -2008 keypad.vhd
vcom -2008 vending_core_v2.vhd
vcom -2008 servo_3pos_pwm.vhd
vcom -2008 pcf8574_i2c_write.vhd
vcom -2008 lcd_pcf8574_i2c.vhd
vcom -2008 rc522_spi_reg.vhd
vcom -2008 rc522_poll_uid.vhd
vcom -2008 vending_de10.vhd
vcom -2008 tb_final_regression.vhd
vsim work.tb_final_regression
run 5 us
