# DE10-Lite Smart Vending Machine

A vending machine controller written in **VHDL** and implemented on the **Terasic DE10-Lite** FPGA board (Intel MAX 10, `10M50DAF484C7G`, 50 MHz clock). It takes coins through an IR sensor and an escrow servo gate, accepts a (demonstration-only) RFID card tap, lets the customer pick one of two products on a 4×4 keypad, drives two conveyor motors, confirms delivery with a second IR sensor, and shows status on a 16×2 I2C LCD, the board's 7-segment displays, LEDs and a buzzer.

## Demo video

<!--
  ADD YOUR VIDEO HERE (then delete the "coming soon" line below):
  Option A - GitHub upload: on github.com click the pencil icon on this README, drag your .mp4 into
             the editor, wait for the link to appear, and keep that link on its own line.
             (GitHub allows 10 MB per video on a free account, 100 MB on paid.)
  Option B - YouTube:  [![Demo video](https://img.youtube.com/vi/VIDEO_ID/maxresdefault.jpg)](https://www.youtube.com/watch?v=VIDEO_ID)
-->
_Demo video coming soon._

## Features

- **Two products** with different prices: product 1 = 2 coins, product 2 = 3 coins. Each starts with a stock of 2 items.
- **Coin payment** with an escrow servo gate: coins wait in escrow, are accepted after a *proven* delivery, and are returned if the sale is cancelled. There is no change-making, so paying more than the price returns all coins.
- **RFID card payment (mock)**: tapping a card with zero coin credit starts a sale. It is a demonstration, **not** a real bank transaction.
- **Delivery verification**: after the conveyor stops, the machine waits up to 5 s for the delivery IR sensor. No delivery means an `ERROR` state with a buzzer pattern.
- **Safety and service**: a reed switch detects the service door. Opening it cuts the motors immediately and enters service mode, where keypad `D` restocks. `SW0` powers the machine on and off, and `KEY0` cancels the sale and clears errors.
- **Noise-robust inputs**: synchronisers plus filters on the sensors and the door switch, so motor switching noise does not cause false events.
- **Self-checking simulation**: a regression testbench covers payment, both products, delivery, timeout, reset, stock accounting and the service-door interlock.

## Hardware

| Part | Role |
|---|---|
| Terasic DE10-Lite | FPGA board (50 MHz clock, `KEY0`, `SW0`, LEDs, 7-segment displays) |
| 4×4 matrix keypad | Product selection and commands |
| IR sensor ×2 | Coin/token detection and delivery detection |
| Reed switch | Service door |
| Servo | 3-position coin escrow gate (hold, accept, return) |
| L298N driver + 2 DC motors | Conveyor (one motor per product) |
| 16×2 LCD with PCF8574 I2C backpack | Status text |
| MFRC522 (RC522) RFID reader | Card tap (SPI, 3.3 V only) |
| Active buzzer + transistor | Audible success and error patterns |

Pin assignments and wiring notes are in [`docs/hardware-wiring.md`](docs/hardware-wiring.md). **Do not connect 5 V signals directly to the FPGA's 3.3 V pins.**

## How it works

`vending_core_v2.vhd` holds the main state machine:

```
OFF -> IDLE -> SELECT / WAIT_CREDIT -> DISPENSE -> VERIFY -> ACCEPT_COINS -> SUCCESS -> IDLE
                     |  (overpay / cancel)             |  (timeout)
                     +--> REFUND_COINS -> IDLE         +--> ERROR  (KEY0 or SW0 off/on clears it)
Door open at any time -> SERVICE (motors cut; keypad D restocks)
```

| Module | Purpose |
|---|---|
| `vending_de10.vhd` | Top level: pins, timing tick, synchronisers, wiring of all modules |
| `vending_core_v2.vhd` | State machine, credit, stock, prices, LCD and 7-segment text |
| `sensor_input.vhd` | Synchroniser, debounce and pulse detector for the IR sensors and door |
| `keypad.vhd` | 4×4 keypad scanner |
| `servo_3pos_pwm.vhd` | PWM for the three servo positions |
| `lcd_pcf8574_i2c.vhd`, `pcf8574_i2c_write.vhd` | I2C LCD controller (default address `0x27`) |
| `rc522_poll_uid.vhd`, `rc522_spi_reg.vhd` | RC522 SPI polling and card-detect pulse |

### Using the machine

| Control | Action |
|---|---|
| `SW0` up | Machine on (down = off; cancels the sale and clears errors) |
| Keypad `1` / `2` | Select product 1 / 2 |
| Coins through the coin sensor | Add 1 credit each |
| Keypad `*` | Cancel and refund coins |
| RFID tap (zero credit) | Mock card payment |
| `KEY0` | Cancel the sale and clear `ERROR` |
| Door open + keypad `D` | Restock both products to the initial stock |

### Default settings (`fpga/vending_de10.vhd` generics)

| Setting | Default | Meaning |
|---|---|---|
| `MOTOR_A_MS`, `MOTOR_B_MS` | 750 | Conveyor run time for product 1 (motor A) and product 2 (motor B) |
| `VERIFY_MS` | 5000 | Time to wait for the delivery sensor after the motor stops |
| `ACCEPT_MS`, `REFUND_MS` | 800 | Servo gate movement time |
| `SUCCESS_MS` | 1100 | Success message time |
| `LCD_I2C_ADDR` | `0x27` | Try `0x3F` if your backpack uses a PCF8574A |
| `PASSIVE_BUZZER` | `false` | Set `true` for a passive buzzer |

Prices (`PRICE_A`=2, `PRICE_B`=3), the initial stock (`INITIAL_A/B`=2) and the delivery blanking time (`DROP_BLANK_MS`=500) are generics of `vending_core_v2.vhd`. The first thing to tune on a real belt is the motor time.

## Build and program

Requirements: **Quartus Prime Lite 25.1** (VHDL-2008) and a DE10-Lite connected over USB.

1. Open `fpga/vending_de10.qpf` in Quartus.
2. **Processing → Start Compilation**.
3. **Tools → Programmer**, choose `output_files/vending_de10.sof`, and click **Start**.

Compiled outputs (`.sof`, `.pof`, reports) are not stored in this repository. Build them yourself so the bitstream always matches the source.

## Simulation

**ModelSim** (from the `fpga/` folder, in the ModelSim transcript):

```tcl
do simulate_final.do        ;# self-checking regression, reports "PASS:" on success
do simulate_lcd_i2c.do      ;# I2C LCD start-up smoke test
do simulate_final_video.do  ;# regression with a prepared waveform view
```

**GHDL** (open source, no Quartus or ModelSim needed):

```sh
sudo apt install ghdl
bash scripts/run_ghdl_tests.sh
```

This analyses the whole design and runs both testbenches. The same script runs on every push through GitHub Actions (`.github/workflows/simulate.yml`).

## Repository layout

```
fpga/       VHDL sources, testbenches, ModelSim scripts and the Quartus project (.qpf/.qsf/.sdc)
docs/       Hardware wiring and pin map
scripts/    GHDL test runner
.github/    CI workflow
```

## Status and known limitations

- **Verified in simulation only**: the regression testbench and the LCD smoke test pass in GHDL. Behaviour on real hardware (belt timing, servo and motor power, sensor placement) needs bench tuning.
- **RFID**: the RC522 driver is a provisional SPI poller. Card detection on real hardware has not been proven, and the payment itself is a mock.
- **LCD**: the I2C master does not implement ACK checking, clock stretching or multi-master arbitration. Check the backpack's address, contrast and voltage levels (see the wiring notes).
- **I2C voltage**: many LCD backpacks pull SDA/SCL up to 5 V, which is unsafe for the FPGA's 3.3 V pins without a level shifter.
- No change-making: overpaying returns all coins.
- The `tb_lcd_i2c` testbench prints `PASS` and then its own 65 ms watchdog raises an error anyway. The GHDL script stops the run before that point.

## License

No license has been chosen yet. Add a `LICENSE` file (for example MIT) before others reuse the code.
