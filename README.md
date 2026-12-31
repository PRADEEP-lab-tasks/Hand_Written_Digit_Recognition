# Handwritten digit recogniser: Basys 3 + 3.5" SPI touch TFT

Draw a digit on the screen and lift your finger. About 0.7 s later the digit shows on the 7-segment display and on LED 6-15.

`touch -> 256x256 1-bit canvas -> bounding box -> 28x28 -> MLP 784-128-10 (int8, one multiplier, ~1 ms) -> display`

## 0. Check your display first
This code is for the **SPI** module: **ILI9488** (320x480) + **XPT2046/HR2046**, with pins labelled
`CS RESET DC SDI SCK LED SDO T_CLK T_CS T_DIN T_DO T_IRQ`.
A shield with `LCD_D0..D7` pins is a parallel display and will **not** work with this driver.

## 1. Wiring (power off)
| Display | Basys 3 | | Display | Basys 3 |
|---|---|---|---|---|
| VCC | JB6 (3V3) | | T_CLK | JC1 |
| GND | JB5 | | T_CS | JC2 |
| CS | JB1 | | T_DIN | JC3 |
| RESET | JB2 | | T_DO | JC4 |
| DC/RS | JB3 | | T_IRQ | JC7 |
| SDI (MOSI) | JB4 | | SDO (MISO) | not connected |
| SCK | JB7 | | LED (backlight) | JB12 (3V3) |

Never drive a Pmod pin with 5 V. Some modules have a solder pad (often J1) to bridge for 3.3 V supply;
check yours if the screen is dim or stays white.

## 2. Build and program (Vivado)
Either `vivado -mode batch -source build.tcl`, or in the GUI:
1. New RTL project, part **xc7a35tcpg236-1**.
2. Add `rtl/*.v`, `model/*.mem`, `model/model_params.vh` (set its type to *Verilog Header*).
3. Settings > General > Verilog options: add `model/` to the include paths.
4. Add `constraints/basys3_digit.xdc`, set `top` as top, Generate Bitstream, program in Hardware Manager.

## 3. First run
- LED0: init sequence sent (the link is write-only, so this does not prove the screen got it).
- The screen should turn dark gray with a black drawing square and a gray CLEAR bar below it.
- LED1 lights while a touch is being read. btnU or the gray bar clears. btnC resets.

## 4. Fix the touch orientation and calibration
1. Draw. If the ink moves the wrong way, try the switches: sw15 swap X/Y, sw14 flip X, sw13 flip Y.
2. sw0 up shows raw X (hex), sw1 up shows raw Y. Read the value at the left and right screen edges, then top and bottom.
   If you needed swap, left/right comes from raw Y and top/bottom from raw X.
3. In `rtl/top.v` set `X_MIN/X_MAX` (left/right) and `Y_MIN/Y_MAX` (top/bottom), smaller number as MIN,
   e.g. `X_MIN = 'h12C`. Set `SWAP_XY/FLIP_X/FLIP_Y` to match your switches, put them down and rebuild.

## 5. Retrain (optional; weights are already in model/)
    pip install numpy scipy scikit-image
    cd python && python3 train_export.py --hidden 128      # 32 or 64 also work
Downloads MNIST, re-renders every digit as a finger stroke, trains, and writes `model/` and `sim/tv/`.

## 6. Simulate
`sim/run_sim.sh` (iverilog, Verilator 5, numpy).

## Tools (step-by-step guide: digit_recogniser_technical_guide.pdf)
| Tool | Use |
|---|---|
| `python/infer.py --canvas F / --png F / --mnist N` | run the exact integer pipeline in Python; shows the 28x28 picture, hidden layer, scores, margin |
| `sim/rtl_vs_python.py --canvas F` | run the Verilog (iverilog) on any drawing and compare every picture byte and score with Python |
| `python/calibrate.py points.txt` | turn raw touch readings at known pixels into X_MIN/X_MAX/Y_MIN/Y_MAX/SWAP/FLIP for `rtl/top.v` |
| `python/gen_tft_init.py` | rebuild the ILI9488 start-up table from the TFT_eSPI header and check `rtl/tft_ili9488.v` |
| `sim/trace_mlp.v` | cycle-by-cycle trace of the multiply-accumulate pipeline |
| `sim/tb_tft_timing.v` | measures the screen driver at the real SPI speed (67 ticks per byte + 68 per rectangle) |
| `sim/tb_scen.v` | `tb_top` variant: `+strokes=file` and prints when each answer appears |
| `model/float_weights.npz`, `quant_info.json` | float weights and scale factors (s1, s2, K1) saved by `train_export.py` |

## What has and has not been checked
- int8 accuracy on 10,000 MNIST test digits re-rendered as strokes: **96.75%**. Expect less with real fingers.
- Core: image bytes and logits match Python on 10 vectors.
- Whole design with modelled touch and LCD chips: 10/10 scripted digits, identical logits in Python.
- Yosys synthesis estimate: ~1.3k LUTs, ~1k flip-flops, 24 RAMB36 + 2 RAMB18, 7 DSP.
- **Not checked:** Vivado build, timing at 100 MHz, and anything on real hardware.
