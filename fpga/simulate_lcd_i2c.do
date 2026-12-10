# Run in ModelSim Transcript from the source folder:
# do simulate_lcd_i2c.do
if {![file isdirectory work]} {vlib work}
vcom -2008 pcf8574_i2c_write.vhd lcd_pcf8574_i2c.vhd tb_lcd_i2c.vhd
vsim -voptargs=+acc -onfinish stop work.tb_lcd_i2c
add wave sim:/tb_lcd_i2c/clk sim:/tb_lcd_i2c/scl sim:/tb_lcd_i2c/sda
run 65 ms
wave zoom full
