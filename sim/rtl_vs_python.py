#!/usr/bin/env python3
"""Check that the Verilog gives EXACTLY the same numbers as the Python model for any drawing.

  python3 rtl_vs_python.py --canvas out_7.txt          (same input options as python/infer.py)
  python3 rtl_vs_python.py --mnist 12 --preproc mut/preproc.v --mlp mut/mlp.v      # test a modified RTL
Needs iverilog. Compares all 784 image bytes, all 10 scores and the digit.
"""
import argparse, os, subprocess, sys
import numpy as np
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "python"))
import hw_model as hw, infer

ap = argparse.ArgumentParser()
ap.add_argument("--canvas"); ap.add_argument("--mnist", type=int); ap.add_argument("--png")
ap.add_argument("--preproc", default=os.path.join(HERE, "..", "rtl", "preproc.v"))
ap.add_argument("--mlp", default=os.path.join(HERE, "..", "rtl", "mlp.v"))
a = ap.parse_args()
for k in ("canvas", "png", "preproc", "mlp"):          # make paths absolute before changing directory
    if getattr(a, k): setattr(a, k, os.path.abspath(getattr(a, k)))
os.chdir(HERE); os.makedirs("one", exist_ok=True)
cv = infer.load_canvas(a)
bbox = hw.bbox_of(cv)
open("one/canvas.mem", "w").write("\n".join(map(str, cv.ravel())) + "\n")
open("one/meta.txt", "w").write("%x %x %x %x\n" % bbox)
subprocess.run(["iverilog", "-g2012", "-I", "../model", "-s", "tb_one", "-o", "one/tb_one.vvp", "tb_one.v", a.preproc, a.mlp],
               check=True, stderr=subprocess.DEVNULL)
run = subprocess.run(["vvp", "-n", "one/tb_one.vvp"], check=True, capture_output=True, text=True)
cyc = [l.split() for l in run.stdout.split("\n") if l.startswith("CYCLES")][0]
v = open("one/rtl_out.txt").read().split()
rtl_img = np.array([int(t, 16) for t in v[:784]]); rtl_lg = np.array([int(t) for t in v[784:794]]); rtl_digit = int(v[794])
model = hw.load_model(os.path.join(HERE, "..", "model"))
img = hw.preprocess(cv, bbox).reshape(784)
lg = hw.mlp_int(img.reshape(1, 784), *model)[0]
bad_img = np.nonzero(rtl_img != img)[0]
print(f"image bytes : {784 - len(bad_img)}/784 equal" + (f"   first mismatches (index: rtl python): " + ", ".join(f"{i}: {rtl_img[i]:02x} {img[i]:02x}" for i in bad_img[:4]) if len(bad_img) else ""))
print(f"scores      : rtl    {' '.join(map(str, rtl_lg))}")
print(f"              python {' '.join(map(str, lg))}")
print(f"clock ticks : preproc {cyc[1]}, network {cyc[2]}  (at 100 MHz: {int(cyc[1]) / 100:.1f} us and {int(cyc[2]) / 100:.1f} us)")
print(f"digit       : rtl {rtl_digit}   python {int(lg.argmax())}")
ok = not len(bad_img) and np.array_equal(rtl_lg, lg) and rtl_digit == int(lg.argmax())
print("MATCH: the Verilog is bit-exact with the Python model" if ok else "MISMATCH")
sys.exit(not ok)
