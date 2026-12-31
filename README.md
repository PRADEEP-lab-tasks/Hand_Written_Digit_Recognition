# Handwritten Digit Recogniser on a Basys 3 FPGA

Draw a digit on a touch screen, lift your finger, and the FPGA shows which digit it was. The neural network runs entirely in Verilog on the FPGA, with 8-bit integers and a single multiplier.

| | |
|---|---|
| **Board** | Digilent Basys 3 (Artix-7 XC7A35T) |
| **Display** | 3.5" SPI TFT, ILI9488 (320 × 480) with XPT2046 touch |
| **Network** | 784-128-10 MLP, int8 weights, 101,770 parameters |
| **Accuracy** | 96.75% on 10,000 MNIST test digits redrawn as brush strokes |
| **Compute time** | 1.09 ms at 100 MHz, after a 0.7 s wait for the pen to lift |
| **Languages** | Verilog, Python (NumPy) |

> **Status:** verified in simulation. The Vivado build, timing at 100 MHz, the physical board and real handwriting have not been tested yet. See [Status](#status).

## How it works

```mermaid
flowchart TB
    subgraph PC["Training: once, on a PC (Python)"]
        direction LR
        A["MNIST digits"] --> B["Redraw as<br/>brush strokes"] --> C["Train<br/>784-128-10"] --> D["Quantise<br/>to int8"]
    end
    subgraph FPGA["Inference: every drawing (Verilog)"]
        direction LR
        E["Touch"] --> F["256 x 256<br/>canvas"] --> G["28 x 28<br/>picture"] --> H["Neural<br/>network"] --> I["7-segment<br/>and LEDs"]
    end
    PC ==>|"trained weights (.mem files)"| FPGA

    classDef train fill:#F59E0B,stroke:#92400E,stroke-width:2px,color:#1F1300
    classDef input fill:#38BDF8,stroke:#075985,stroke-width:2px,color:#04202E
    classDef prep fill:#2DD4BF,stroke:#115E59,stroke-width:2px,color:#03211D
    classDef net fill:#7C3AED,stroke:#4C1D95,stroke-width:3px,color:#FFFFFF
    classDef answer fill:#4ADE80,stroke:#166534,stroke-width:2px,color:#052E13
    class A,B,C,D train
    class E,F input
    class G prep
    class H net
    class I answer
    style PC fill:#FEF3C7,stroke:#F59E0B,stroke-width:2px,color:#78350F
    style FPGA fill:#E0F2FE,stroke:#0284C7,stroke-width:2px,color:#0C4A6E
    linkStyle default stroke:#64748B,stroke-width:2px
    linkStyle 7 stroke:#7C3AED,stroke-width:4px
```

1. **Touch:** each touch point stamps a 24 × 24 brush into a 1-bit canvas in block RAM and onto the screen.
2. **Preprocess:** 0.7 s after the pen lifts, the ink is cropped to a square and shrunk to 28 × 28 (7,196 clock cycles).
3. **Network:** one multiply-accumulate unit computes both layers (102,186 clock cycles).
4. **Answer:** the digit with the highest score appears on the 7-segment display and on LED6 to LED15.

The network is trained on MNIST digits redrawn with the same kind of brush, because the screen's thick strokes look different from original MNIST. In a test with a retrained copy, training on original MNIST gave only 82.4% on brush strokes, against 97.0% with redrawn digits.

## Repository layout

```
rtl/            Verilog source
  top.v           top level, touch mapping, control state machine
  preproc.v       canvas to 28 x 28 picture
  mlp.v           neural network
  tft_ili9488.v   screen driver
  xpt2046.v       touch reader
  spi_byte.v      SPI engine
  seg7.v          7-segment display
python/         reference model, training, inference, touch calibration
model/          trained weights (.mem) and model_params.vh
sim/            testbenches and test vectors
constraints/    Basys 3 pin assignments
docs/           technical guide (PDF)
build.tcl       Vivado build script
```

## Wiring

> **Use 3.3 V only.** Never connect 5 V to a Pmod pin. Switch the board off before wiring.

This driver needs an **SPI** module. Parallel shields with pins `LCD_D0` to `LCD_D7` will not work.

| Display pin | Basys 3 | | Touch pin | Basys 3 |
|---|---|---|---|---|
| VCC | JB6 (3.3 V) | | T_CLK | JC1 |
| GND | JB5 | | T_CS | JC2 |
| CS | JB1 | | T_DIN | JC3 |
| RESET | JB2 | | T_DO | JC4 |
| DC/RS | JB3 | | T_IRQ | JC7 |
| SDI (MOSI) | JB4 | | | |
| SCK | JB7 | | | |
| LED (backlight) | JB12 (3.3 V) | | | |
| SDO (MISO) | not connected | | | |

Some modules have a solder pad (often J1) that must be bridged for a 3.3 V supply. Check yours if the screen is dim or stays white.

## Build and program

You need Vivado with Artix-7 support. The trained weights are included, so you do not have to train anything.

```bash
vivado -mode batch -source build.tcl
```

The bitstream is written to `build/digit_fpga.runs/impl_1/top.bit`. Program it with the Vivado Hardware Manager.

After the build, open the timing summary and check that **WNS** (worst negative slack) is zero or positive.

## Use

Draw one large, upright digit in the black square, then lift your finger. Digits at least 2 cm tall work best.

| Control | Function |
|---|---|
| btnC | Reset |
| btnU, or the grey bar on the screen | Clear the drawing |
| sw0 / sw1 | Show raw touch X / Y in hexadecimal |
| sw15 / sw14 / sw13 | Swap X and Y / flip X / flip Y |
| LED0 | Screen start-up sequence sent |
| LED1 | Touch detected |
| LED2 | Computing |
| LED3 | Result ready |
| LED6 to LED15 | Recognised digit, 0 to 9 |

### Calibrate the touch panel

1. If the ink moves the wrong way, try sw15, sw14 and sw13.
2. Touch several known points and note the raw values shown with sw0 and sw1.
3. Save them in `python/points.txt`, one point per line: `screen_x screen_y raw_x raw_y`.
4. Run the solver and copy its output into the parameters at the top of `rtl/top.v`.
5. Put the switches down and rebuild.

```bash
cd python
python3 calibrate.py points.txt
```

## Simulate

You need Icarus Verilog, Verilator 5 and Python 3. On Windows, use WSL.

```bash
sudo apt-get install -y iverilog verilator
pip install numpy scipy scikit-image pillow

cd sim
sh run_sim.sh
```

Expected result:

```
TB_CORE PASS: 10 vectors, image bytes, logits and digit bit-exact
TB_TOP PASS: 0 errors, 10/10 digits recognised
Python cross-check: 10/10 canvases give identical logits
```

`tb_top.v` tests the whole design with simulated touch and screen chips. To compare the Verilog and Python results for one drawing:

```bash
python3 rtl_vs_python.py --canvas out_7.txt
```

## Run inference in Python

```bash
cd python
python3 infer.py --mnist 12          # an MNIST test digit
python3 infer.py --png my_digit.png  # your own image, dark ink on a light background
```

## Retrain (optional)

```bash
cd python
python3 train_export.py --hidden 128   # 32 and 64 also work
```

This downloads MNIST, redraws the digits, trains the network and exports the weights. It takes roughly 10 minutes.

- It **overwrites** `model/` and `sim/tv/`, so keep a copy first.
- Results vary slightly between computers. Five training runs gave 96.75% to 96.99%.
- Run the simulation again before you rebuild the bitstream.

## FPGA resources

Estimated with Yosys. Vivado's figures will differ.

| Resource | Used | Available | Share |
|---|---|---|---|
| LUTs | 1,329 | 20,800 | 6.4% |
| Flip-flops | 967 | 41,600 | 2.3% |
| Block RAM (36 Kbit) | 25 | 50 | 50% |
| DSP48 | 7 | 90 | 7.8% |

## Status

- [x] Verilog matches the Python model bit for bit on 10 test vectors
- [x] Full-system simulation recognises 10 of 10 scripted digits
- [x] Synthesis estimate fits the XC7A35T
- [ ] Vivado build and timing at 100 MHz
- [ ] Test on the physical board
- [ ] Accuracy on real handwriting (expect less than 96.75%)

## Known limits

- Small digits are read poorly, because the brush width is fixed and the strokes merge.
- Accuracy falls when a digit is tilted by more than about 15°.
- It reads one digit at a time.
- It always gives an answer, even when it is unsure.

## Ideas for later

- Show "?" when the best two scores are close
- Send drawings to a PC over UART to build a real handwriting dataset
- Train with smaller and more tilted digits
- Use 4-bit weights to halve the weight memory

## Documentation

The full explanation of training, inference and hardware is in the [technical guide](docs/digit_recogniser_technical_guide_v2.pdf).

## Credits

- [MNIST](http://yann.lecun.com/exdb/mnist/) handwritten digit dataset
- ILI9488 start-up sequence from [TFT_eSPI](https://github.com/Bodmer/TFT_eSPI) by Bodmer
- Pin assignments from Digilent's Basys 3 master constraints file
- Developed with help from Claude (Anthropic)
