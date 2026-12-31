"""Recompute each simulated canvas in Python and compare the logits with the RTL's."""
import glob, sys, numpy as np
sys.path.insert(0, "../python"); import hw_model as hw
model, bad = hw.load_model("../model"), 0
files = sorted(glob.glob("out_*.txt"))
for f in files:
    lg, bits = open(f).read().split("\n")[:2]
    c = (np.frombuffer(bits.encode(), np.uint8) == ord("1")).reshape(256, 256).astype(np.uint8)
    ref = hw.mlp_int(hw.preprocess(c).reshape(1, 784), *model)[0]
    bad += not np.array_equal(ref, np.array(lg.split(), dtype=np.int64))
print(f"Python cross-check: {len(files) - bad}/{len(files)} canvases give identical logits")
sys.exit(bad != 0 or not files)
