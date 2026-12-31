#!/usr/bin/env python3
"""Rebuild the ILI9488 start-up table from the TFT_eSPI source file and check it against rtl/tft_ili9488.v.

  python3 gen_tft_init.py [path/to/ILI9488_Init.h]      (downloads it from GitHub if no path is given)
Writes ../sim/tft_init_expected.mem (what the testbench expects on the wire) and prints the Verilog ROM lines.
"""
import os, re, sys, urllib.request
URL = "https://raw.githubusercontent.com/Bodmer/TFT_eSPI/master/TFT_Drivers/ILI9488_Init.h"
SYM = {"TFT_MADCTL": "0x36", "TFT_SLPOUT": "0x11", "TFT_DISPON": "0x29"}
src = open(sys.argv[1]).read() if len(sys.argv) > 1 else urllib.request.urlopen(URL).read().decode()
src = re.sub(r"#if defined \(TFT_PARALLEL.*?#else(.*?)#endif", r"\1", src, flags=re.S)       # keep the SPI branch
rows = []                                              # (type, value): 0 command, 1 data, 2 delay in ms
for kind, arg in re.findall(r"^\s*(writecommand|writedata|delay)\(\s*([^)]+?)\s*\)", src, re.M):
    rows.append(({"writecommand": 0, "writedata": 1, "delay": 2}[kind], int(SYM.get(arg, arg), 0)))
rom = [f"            7'd{i}: irom = {{2'd{t}, 8'h{v:02X}}};" for i, (t, v) in enumerate(rows)]
here = os.path.dirname(os.path.abspath(__file__))
open(os.path.join(here, "..", "sim", "tft_init_expected.mem"), "w").write("".join(f"{(t << 8) | v:03x}\n" for t, v in rows if t < 2))
rtl = open(os.path.join(here, "..", "rtl", "tft_ili9488.v")).read()
print(f"{len(rows)} table entries, {sum(t < 2 for t, v in rows)} bytes on the wire")
print("matches rtl/tft_ili9488.v" if all(r in rtl for r in rom) else "DIFFERS from rtl/tft_ili9488.v")
if "--print" in sys.argv: print("\n".join(rom))
