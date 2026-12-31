#!/usr/bin/env python3
"""Train the 784-H-10 MLP on what the FPGA really sees, quantise, export .mem + golden vectors.

MNIST digits are re-rendered as finger strokes on the 256x256 one-bit canvas (skeleton + square
brush, random size / position / aspect) and passed through hw_model.preprocess().
Needs numpy, scipy, scikit-image.   python3 train_export.py --hidden 128
"""
import argparse, gzip, json, os, struct, urllib.request
from multiprocessing import Pool
import numpy as np
from scipy import ndimage
from skimage.morphology import skeletonize
import hw_model as hw

URL = "https://raw.githubusercontent.com/golbin/TensorFlow-MNIST/master/mnist/data/"
FILES = ["train-images-idx3-ubyte.gz", "train-labels-idx1-ubyte.gz",
         "t10k-images-idx3-ubyte.gz", "t10k-labels-idx1-ubyte.gz"]
BRUSH_HW = 24                      # must match BRUSH in rtl/top.v


def read_idx(path):
    d = gzip.open(path, "rb").read()
    n = d[3]
    dims = struct.unpack(">" + "I" * n, d[4:4 + 4 * n])
    return np.frombuffer(d, np.uint8, offset=4 + 4 * n).reshape(dims)


def load_mnist(path):
    os.makedirs(path, exist_ok=True)
    for f in FILES:
        if not os.path.exists(os.path.join(path, f)):
            urllib.request.urlretrieve(URL + f, os.path.join(path, f))
    return [read_idx(os.path.join(path, f)) for f in FILES]


def synth_canvas(img28, rng, brush=None):
    g = img28.astype(np.float32) / 255.0
    ys, xs = np.nonzero(g > 0.25)
    patch = g[ys.min():ys.max() + 1, xs.min():xs.max() + 1]
    k = brush or int(rng.integers(14, 29))
    S = int(rng.integers(100, 201))
    z = S / max(patch.shape)
    big = ndimage.zoom(patch, (z, z * rng.uniform(0.8, 1.15)), order=1)
    big = np.pad(big, 24)
    a, sh = np.deg2rad(rng.normal(0, 6)), rng.normal(0, 0.08)
    M = np.array([[np.cos(a), -np.sin(a)], [np.sin(a), np.cos(a)]]) @ np.array([[1, 0], [sh, 1]])
    c = (np.array(big.shape) - 1) / 2
    big = ndimage.affine_transform(big, M, offset=c - M @ c, order=1)
    mask = big > 0.45
    sk = skeletonize(mask)
    if sk.sum() < 5:
        sk = mask
    py, px = np.nonzero(sk)
    py, px = py - py.min(), px - px.min()
    h, w = py.max() + 1, px.max() + 1
    m = k // 2
    oy = int(rng.integers(m, max(m + 1, 256 - m - h)))
    ox = int(rng.integers(m, max(m + 1, 256 - m - w)))
    cv = np.zeros((256, 256), np.uint8)
    cv[np.clip(py + oy, 0, 255), np.clip(px + ox, 0, 255)] = 1
    return ndimage.maximum_filter(cv, size=k)


def _job(a):
    img, seed, brush = a
    return hw.preprocess(synth_canvas(img, np.random.default_rng(seed), brush)).reshape(784)


def render(imgs, seed, brush=None):
    with Pool() as p:
        return np.array(p.map(_job, [(im, [seed, i], brush) for i, im in enumerate(imgs)], 256))


def train(X, y, Xv, yv, H, epochs=30):
    rng = np.random.default_rng(1)
    P = [rng.normal(0, np.sqrt(2 / 784), (784, H)), np.zeros(H),
         rng.normal(0, np.sqrt(2 / H), (H, 10)), np.zeros(10)]
    P = [p.astype(np.float32) for p in P]
    m = [np.zeros_like(p) for p in P]
    v = [np.zeros_like(p) for p in P]
    t, bs = 0, 128
    for ep in range(epochs):
        lr = 1.5e-3 * 0.5 * (1 + np.cos(np.pi * ep / epochs))
        order = rng.permutation(len(X))
        for s in range(0, len(X), bs):
            i = order[s:s + bs]
            x = X[i].astype(np.float32) / 255
            W1, b1, W2, b2 = P
            a = x @ W1 + b1
            h = np.maximum(a, 0)
            z = h @ W2 + b2
            z -= z.max(1, keepdims=True)
            d = np.exp(z)
            d /= d.sum(1, keepdims=True)
            d[np.arange(len(i)), y[i]] -= 1
            d /= len(i)
            dh = (d @ W2.T) * (a > 0)
            G = [x.T @ dh + 1e-4 * W1, dh.sum(0), h.T @ d + 1e-4 * W2, d.sum(0)]
            t += 1
            for j in range(4):
                m[j] = 0.9 * m[j] + 0.1 * G[j]
                v[j] = 0.999 * v[j] + 0.001 * G[j] ** 2
                P[j] -= (lr * (m[j] / (1 - 0.9 ** t)) / (np.sqrt(v[j] / (1 - 0.999 ** t)) + 1e-8)).astype(np.float32)
        if (ep + 1) % 5 == 0:
            acc = ((np.maximum(Xv / 255 @ P[0] + P[1], 0) @ P[2] + P[3]).argmax(1) == yv).mean()
            print(f"  epoch {ep+1:2d}  float acc {acc*100:.2f}%", flush=True)
    return P, acc


def quantise(P, Xcal):
    W1, b1, W2, b2 = [p.astype(np.float64) for p in P]
    s1, s2 = 127 / np.abs(W1).max(), 127 / np.abs(W2).max()
    top = np.percentile(np.maximum(Xcal / 255 @ W1 + b1, 0), 99.9)
    K1 = int(np.ceil(np.log2(s1 * top)))
    sh = 255 * s1 / 2 ** K1
    info = dict(s1=float(s1), s2=float(s2), hidden_p999=float(top), K1=K1, hidden_scale=float(sh))
    return (np.round(W1.T * s1).astype(np.int64), np.round(b1 * 255 * s1).astype(np.int64),
            np.round(W2.T * s2).astype(np.int64), np.round(b2 * sh * s2).astype(np.int64), K1), info


def hexfile(path, a, bits):
    with open(path, "w") as f:
        f.writelines(f"{int(v) & ((1 << bits) - 1):0{bits // 4}x}\n" for v in np.ravel(a))


def export(root, q, Xte):
    W1, B1, W2, B2, K1 = q
    md, tv = f"{root}/model", f"{root}/sim/tv"
    os.makedirs(md, exist_ok=True)
    os.makedirs(tv, exist_ok=True)
    hexfile(f"{md}/w1.mem", W1, 8); hexfile(f"{md}/b1.mem", B1, 32)
    hexfile(f"{md}/w2.mem", W2, 8); hexfile(f"{md}/b2.mem", B2, 32)
    open(f"{md}/model_params.vh", "w").write(
        f"// generated by train_export.py\nlocalparam integer MODEL_H  = {len(B1)};\nlocalparam integer MODEL_K1 = {K1};\n")
    _, _, xte, _ = Xte
    cvs = [synth_canvas(xte[i], np.random.default_rng([9, i]), BRUSH_HW) for i in range(6)]
    for y0, y1, x0, x1 in [(120, 136, 0, 256), (30, 230, 2, 10), (0, 256, 0, 256), (255, 256, 255, 256)]:
        c = np.zeros((256, 256), np.uint8); c[y0:y1, x0:x1] = 1; cvs.append(c)
    meta = []
    for k, c in enumerate(cvs):
        img = hw.preprocess(c).reshape(1, 784)
        lg = hw.mlp_int(img, W1, B1, W2, B2, K1)[0]
        open(f"{tv}/canvas_{k}.mem", "w").write("\n".join(map(str, c.ravel())) + "\n")
        hexfile(f"{tv}/img_{k}.mem", img, 8); hexfile(f"{tv}/logit_{k}.mem", lg, 32)
        meta.append("%x %x %x %x %x" % (*hw.bbox_of(c), int(lg.argmax())))
    open(f"{tv}/meta.mem", "w").write("\n".join(meta) + "\n")


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--hidden", type=int, default=128, choices=[32, 64, 128])
    ap.add_argument("--mnist-dir", default="mnist_data")
    ap.add_argument("--out-dir", default="..")
    a = ap.parse_args()
    hw.self_test()
    data = load_mnist(a.mnist_dir)
    xtr, ytr, xte, yte = data
    cache = os.path.join(a.mnist_dir, "rendered.npz")
    if os.path.exists(cache):
        z = np.load(cache); X, Xv = z["X"], z["Xv"]
    else:
        print("rendering canvases ...", flush=True)
        X = np.concatenate([render(xtr, 1), render(xtr, 2)])
        Xv = render(xte, 3, BRUSH_HW)
        np.savez(cache, X=X, Xv=Xv)
    y = np.concatenate([ytr, ytr]).astype(int)
    P, facc = train(X, y, Xv, yte, a.hidden)
    q, info = quantise(P, X[:5000])
    acc = (hw.mlp_int(Xv, *q).argmax(1) == yte).mean()
    print(f"H={a.hidden} K1={q[4]}  float {facc*100:.2f}%  int8 (bit-exact model) {acc*100:.2f}%")
    export(a.out_dir, q, data)
    np.savez(f"{a.out_dir}/model/float_weights.npz", W1=P[0], b1=P[1], W2=P[2], b2=P[3])
    json.dump(info, open(f"{a.out_dir}/model/quant_info.json", "w"), indent=1)
    print("scales:", info)
