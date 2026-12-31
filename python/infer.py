#!/usr/bin/env python3
"""Run the exact integer pipeline of the FPGA (preprocess -> 784-H-10 MLP) on a drawing, in software.

  python3 infer.py --canvas ../sim/out_7.txt        # 256x256 canvas as 65536 chars of 0/1 (any line of the file)
  python3 infer.py --mnist 12                       # MNIST test digit #12 drawn as a finger stroke (brush 24)
  python3 infer.py --png drawing.png                # dark ink on a light background, any size
  add --save-mem DIR to write DIR/canvas.mem + DIR/meta.txt for the RTL testbench (see sim/rtl_vs_python.py)
"""
import argparse, os, sys
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import hw_model as hw

HERE = os.path.dirname(os.path.abspath(__file__))
ART = " .:-=+*#%@"


def load_canvas(args):
    if args.canvas:
        for line in open(args.canvas).read().split("\n"):
            line = line.strip()
            if len(line) == 65536 and set(line) <= {"0", "1"}:
                return (np.frombuffer(line.encode(), np.uint8) == ord("1")).reshape(256, 256).astype(np.uint8)
        rows = [l.strip() for l in open(args.canvas) if l.strip()]
        if len(rows) == 256 and all(len(r) == 256 for r in rows):
            return np.array([[c == "1" for c in r] for r in rows], np.uint8)
        sys.exit("canvas file must contain 65536 chars of 0/1 on one line, or 256 lines of 256 chars")
    if args.mnist is not None:
        import train_export as te
        xtr, ytr, xte, yte = te.load_mnist(os.path.join(HERE, "mnist_data"))
        print(f"MNIST test digit #{args.mnist} is a {yte[args.mnist]}")
        return te.synth_canvas(xte[args.mnist], np.random.default_rng([9, args.mnist]), 24)
    if args.png:
        from PIL import Image
        im = Image.open(args.png).convert("L").resize((256, 256), Image.NEAREST)
        return (np.asarray(im) < 128).astype(np.uint8)
    sys.exit(__doc__)


def forward(img, model):
    W1, B1, W2, B2, K1 = model
    x = img.reshape(1, 784).astype(np.int64)
    acc1 = x @ W1.astype(np.int64).T + B1
    h = np.clip((acc1 + (1 << (K1 - 1))) >> K1, 0, 255)
    z = h @ W2.astype(np.int64).T + B2
    assert np.array_equal(z, hw.mlp_int(img.reshape(1, 784), *model))      # same arithmetic as hw_model
    return acc1[0], h[0], z[0]


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--canvas"); ap.add_argument("--mnist", type=int); ap.add_argument("--png"); ap.add_argument("--save-mem")
    ap.add_argument("--model-dir", default=os.path.join(HERE, "..", "model"))
    a = ap.parse_args()
    cv = load_canvas(a)
    model = hw.load_model(a.model_dir)
    if not cv.any(): sys.exit("empty canvas")
    bbox = hw.bbox_of(cv)
    img = hw.preprocess(cv, bbox)
    acc1, h, z = forward(img, model)
    print(f"ink pixels: {int(cv.sum())}   bounding box x {bbox[0]}..{bbox[1]}  y {bbox[2]}..{bbox[3]}   (w={bbox[1]-bbox[0]+1}, h={bbox[3]-bbox[2]+1})")
    print("28x28 picture the network sees:")
    for r in img: print("   " + "".join(ART[min(9, int(v) * 10 // 256)] * 2 for v in r))
    print(f"hidden layer: {int((h > 0).sum())} of {len(h)} neurons active, largest value {int(h.max())}, saturated (255): {int((h == 255).sum())}")
    s = np.sort(z)
    print("scores:", " ".join(f"{d}:{int(v)}" for d, v in enumerate(z)))
    print(f"answer: {int(z.argmax())}   margin (best - second best): {int(s[-1] - s[-2])}   "
          f"{'confident' if s[-1] - s[-2] >= 8000 else 'NOT SURE (margin < 8000)'}")
    if a.save_mem:
        os.makedirs(a.save_mem, exist_ok=True)
        open(os.path.join(a.save_mem, "canvas.mem"), "w").write("\n".join(map(str, cv.ravel())) + "\n")
        open(os.path.join(a.save_mem, "meta.txt"), "w").write("%x %x %x %x\n" % bbox)
        print("wrote", a.save_mem)
