"""Bit-exact Python models of rtl/preproc.v and rtl/mlp.v (integer arithmetic only)."""
import numpy as np

CANVAS, CORE, SUB, IMG = 256, 20, 4, 28
PAD = (IMG - CORE) // 2
RECIP_M, RECIP_SHIFT = 26215, 22          # floor(p/160) == (p*26215)>>22 for p <= 40960


def bbox_of(canvas):
    ys, xs = np.nonzero(canvas)
    return int(xs.min()), int(xs.max()), int(ys.min()), int(ys.max())


def preprocess(canvas, bbox=None):
    """(256,256) 0/1 array, canvas[y,x] -> (28,28) uint8."""
    xmin, xmax, ymin, ymax = bbox or bbox_of(canvas)
    w, h = xmax - xmin + 1, ymax - ymin + 1
    side = max(w, h)
    ox, oy = xmin - ((side - w) >> 1), ymin - ((side - h) >> 1)
    t = np.arange(CORE * SUB, dtype=np.int64)
    off = ((2 * t + 1) * side * RECIP_M) >> RECIP_SHIFT
    xs, ys = ox + off, oy + off
    okx = (xs >= 0) & (xs < CANVAS)
    oky = (ys >= 0) & (ys < CANVAS)
    bits = canvas[np.ix_(np.clip(ys, 0, 255), np.clip(xs, 0, 255))].astype(np.int64)
    bits *= oky[:, None] & okx[None, :]
    cnt = bits.reshape(CORE, SUB, CORE, SUB).sum(axis=(1, 3))
    img = np.zeros((IMG, IMG), dtype=np.uint8)
    img[PAD:PAD + CORE, PAD:PAD + CORE] = np.where(cnt >= 16, 255, cnt * 16)
    return img


def mlp_int(x_u8, W1, B1, W2, B2, K1):
    """x_u8 (N,784); returns logits (N,10)."""
    acc1 = x_u8.astype(np.int64) @ W1.astype(np.int64).T + B1
    h = np.clip((acc1 + (1 << (K1 - 1))) >> K1, 0, 255)
    return h @ W2.astype(np.int64).T + B2


def load_model(d):
    """Read the .mem files back (used by the system-level check)."""
    def rd(name, bits):
        v = np.array([int(s, 16) for s in open(f"{d}/{name}").read().split()], dtype=np.int64)
        return np.where(v >= 1 << (bits - 1), v - (1 << bits), v)
    K1 = int(open(f"{d}/model_params.vh").read().split("MODEL_K1 =")[1].split(";")[0])
    B1 = rd("b1.mem", 32)
    return rd("w1.mem", 8).reshape(len(B1), 784), B1, rd("w2.mem", 8).reshape(10, len(B1)), rd("b2.mem", 32), K1


def self_test():
    p = np.arange(0, 160 * 256 + 1, dtype=np.int64)
    assert np.array_equal((p * RECIP_M) >> RECIP_SHIFT, p // 160)
    img = preprocess(np.ones((256, 256), np.uint8))
    assert img[PAD:-PAD, PAD:-PAD].min() == 255 and img[:PAD].max() == 0


if __name__ == "__main__":
    self_test()
    print("hw_model self-test OK")
