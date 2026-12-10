# Hardware wiring

All pin numbers below are the **physical position on the DE10-Lite `JP1` (GPIO) header**, with the matching MAX 10 pin from `fpga/vending_de10.qsf`. Power everything down before wiring.

| JP1 pin | MAX 10 pin | Signal | Connects to |
|---|---|---|---|
| 1–4 | V10, W10, V9, W9 | `keypad_row[0..3]` | Keypad rows |
| 5–8 | V8, W8, V7, W7 | `keypad_col[0..3]` | Keypad columns |
| 9 | W6 | `token_in` | Coin/token IR sensor OUT (active low) |
| 10 | V5 | `drop_in` | Delivery IR sensor OUT (active low) |
| 11 | – | 5 V | Power only, not a GPIO |
| 12 | – | GND | Ground |
| 13 | W5 | `door_in` | Reed switch (service door) |
| 14 | AA15 | `motor_a_en` | L298N `ENA` (product 1 conveyor motor) |
| 15 | AA14 | `motor_b_en` | L298N `ENB` (product 2 conveyor motor) |
| 16 | W13 | `buzzer` | Buzzer transistor base resistor |
| 17 | W12 | `servo_pwm` | Servo signal |
| 18 | AB13 | `lcd_sda` | LCD backpack SDA (through a level shifter if the backpack is 5 V) |
| 19 | AB12 | `lcd_scl` | LCD backpack SCL (same) |
| 28 | Y7 | `rfid_ss_n` | RC522 SDA/SS |
| 29 | – | 3.3 V | RC522 and LCD supply (see LCD note) |
| 30 | – | GND | Ground |
| 31 | AA7 | `rfid_sck` | RC522 SCK |
| 32 | Y6 | `rfid_mosi` | RC522 MOSI |
| 33 | AA6 | `rfid_miso` | RC522 MISO |
| 34 | Y5 | `rfid_rst` | RC522 RST |

On-board: `SW0` (`on_sw`) is power on/off, `KEY0` (`key0_n`) is reset/cancel, `LEDR0–3` show state (idle, dispensing, success, error/service), and `HEX5–HEX0` show a six-character status page.

## Motors (L298N)

- Remove the `ENA` and `ENB` jumpers on the L298N so the FPGA controls each channel, and wire pins 14 and 15 to them **separately**. Never connect JP1 pin 14 to pin 15.
- Join the grounds of the L298N, the motor supply and the FPGA.
- Product 1 runs motor A and product 2 runs motor B. If a motor turns the wrong way, swap the corresponding `IN` pair on the L298N. The software only drives the enables.

## LCD (PCF8574 I2C backpack)

| Backpack | DE10-Lite |
|---|---|
| GND | GND (JP1 pin 30 or 12) |
| VCC | 3.3 V (JP1 pin 29), or the LCD's rated voltage with a level shifter on SDA and SCL |
| SDA | JP1 pin 18 |
| SCL | JP1 pin 19 |

- The default 7-bit address is `0x27` (generic `LCD_I2C_ADDR`). A PCF8574A backpack is often `0x3F`.
- The controller assumes the common mapping P0 = RS, P1 = RW, P2 = E, P3 = backlight, P4–P7 = LCD D4–D7.
- Many 16×2 modules are 5 V parts. If you see a backlight but no text, adjust the blue contrast potentiometer.
- **Warning:** many backpacks pull SDA and SCL up to their own 5 V. Do not connect those lines straight to the FPGA. Use a bidirectional I2C level shifter with pull-ups to 3.3 V on the FPGA side (about 4.7 kΩ if the backpack has none).

## RFID (RC522)

Powered from **3.3 V only**. It uses SPI on pins 28 and 31–34 as in the table.
