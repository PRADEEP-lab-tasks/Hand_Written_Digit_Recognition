#!/usr/bin/env python3
"""Turn raw touch readings at known screen positions into the parameters of rtl/top.v.

Touch the screen at several known pixel positions, read raw X (sw0 up) and raw Y (sw1 up) from the 7-segment
display (hex!), and give one line per touch:   screen_x screen_y raw_x raw_y     (screen is 320 wide, 480 high)

  python3 calibrate.py points.txt        # decimal numbers, or 0x... hex, '#' starts a comment
  python3 calibrate.py --demo            # self-test on a simulated panel
"""
import sys
import numpy as np

W, H = 320, 480


def map_axis(u, mn, mx, size, flip):
    """Exactly what rtl/top.v does for one axis."""
    scale = (size << 16) // (mx - mn)
    p = (max(u - mn, 0) * scale) >> 16
    p = min(p, size - 1)
    return size - 1 - p if flip else p


def fit(P):
    P = np.asarray(P, float)
    sx, sy, rx, ry = P.T
    corr = lambda a, b: abs(np.corrcoef(a, b)[0, 1])
    swap = corr(sx, ry) > corr(sx, rx)                    # horizontal screen axis driven by raw Y?
    ux, uy = (ry, rx) if swap else (rx, ry)               # raw channel that follows screen X / screen Y
    ax, bx = np.polyfit(sx, ux, 1)                        # u = a*s + b
    ay, by = np.polyfit(sy, uy, 1)
    out = dict(SWAP_XY=int(swap), FLIP_X=int(ax < 0), FLIP_Y=int(ay < 0))
    ex, ey = sorted([bx, ax * W + bx]), sorted([by, ay * H + by])   # raw value at screen edge 0 and at edge 320 / 480
    out.update(X_MIN=int(round(ex[0])), X_MAX=int(round(ex[1])), Y_MIN=int(round(ey[0])), Y_MAX=int(round(ey[1])))
    return out, (ux, uy)


def residual(P, par):
    P = np.asarray(P, float); err = []
    for sx, sy, rx, ry in P:
        rx, ry = int(rx), int(ry)
        ux, uy = (ry, rx) if par["SWAP_XY"] else (rx, ry)
        px = map_axis(ux, par["X_MIN"], par["X_MAX"], W, par["FLIP_X"])
        py = map_axis(uy, par["Y_MIN"], par["Y_MAX"], H, par["FLIP_Y"])
        err.append((px - sx, py - sy))
    return np.array(err)


def report(P):
    par, _ = fit(P)
    e = residual(P, par)
    print("paste into rtl/top.v (module parameters):")
    print(f"    X_MIN = {par['X_MIN']}, X_MAX = {par['X_MAX']}, Y_MIN = {par['Y_MIN']}, Y_MAX = {par['Y_MAX']},")
    print(f"    SWAP_XY = {par['SWAP_XY']}, FLIP_X = {par['FLIP_X']}, FLIP_Y = {par['FLIP_Y']}")
    print(f"error at your {len(P)} points (pixels):  x mean {np.abs(e[:,0]).mean():.1f} max {np.abs(e[:,0]).max():.0f}   "
          f"y mean {np.abs(e[:,1]).mean():.1f} max {np.abs(e[:,1]).max():.0f}")
    if len(P) < 4: print("warning: use at least 4 points, spread over the whole screen")
    if np.abs(e).max() > 6: print("warning: error above 6 pixels - re-measure the worst point, or the panel is not linear")
    return par, e


def demo():
    rng = np.random.default_rng(1)
    truth = dict(SWAP_XY=1, FLIP_X=1, FLIP_Y=0, X_MIN=420, X_MAX=3710, Y_MIN=260, Y_MAX=3850)
    pts = []
    for fx, fy in [(.1, .1), (.9, .1), (.1, .9), (.9, .9), (.5, .5), (.5, .2), (.2, .6)]:
        sx, sy = fx * W, fy * H
        u = truth["X_MAX"] - (sx / W) * (truth["X_MAX"] - truth["X_MIN"])       # flipped horizontal axis
        v = truth["Y_MIN"] + (sy / H) * (truth["Y_MAX"] - truth["Y_MIN"])
        rx, ry = v + rng.normal(0, 12), u + rng.normal(0, 12)                   # swapped: raw X follows screen Y
        pts.append((sx, sy, round(rx), round(ry)))
    print("simulated panel, truth:", truth)
    par, e = report(pts)
    ok = all(par[k] == truth[k] for k in ("SWAP_XY", "FLIP_X", "FLIP_Y")) and all(abs(par[k] - truth[k]) < 150 for k in ("X_MIN", "X_MAX", "Y_MIN", "Y_MAX")) and np.abs(e).max() < 6
    print("self-test", "OK" if ok else "FAILED"); sys.exit(not ok)


if __name__ == "__main__":
    if len(sys.argv) == 2 and sys.argv[1] == "--demo": demo()
    if len(sys.argv) != 2: sys.exit(__doc__)
    rows = []
    for ln in open(sys.argv[1]):
        ln = ln.split("#")[0].split()
        if ln: rows.append([int(t, 0) for t in ln])
    report(rows)
