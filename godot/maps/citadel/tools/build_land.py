#!/usr/bin/env python3
"""Shape the open land around the citadel: writes ../land/land.bin.

The greybox (build_citadel.py) models the plain flat. This gives it a shape:
the land falls from the city to the great river, the streams run in shallow
valleys that only ever go downhill, the plain rolls, a skirt of higher ground
lies at the mountain's foot and hills rise towards the horizon.

Nothing changes within 680 m of the city's centre, under the saddle's flanks
or along the first stretch of road outside the main gate: there the land is
exactly the greybox's level (-0.3 m).

The result is three square grids of heights, each four times coarser and
wider than the one before, read by `maps/citadel_land.gd`, which draws the
ground from them and answers `land_height(x, z)`.

The courses of the river and the streams are copied from build_citadel.py
(RIVER, RILLS): change them there and here together.

All coordinates here are Godot's: x east, z SOUTH, heights up.

Usage: python3 build_land.py [out.bin]
Needs: numpy
"""
import math, os, struct, sys
import numpy as np

OUT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "land", "land.bin")

GROUND = -0.3                 # the greybox's ground level
RIVER_LEVEL = -38.0           # water surface of the great river
PAD_RADIUS = 680.0            # the land is left alone this close to the city
MOUNTAIN = (-2300.0, 0.0, 1750.0)   # centre x, z and radius, as in the greybox
HARBOUR = (3420.0, 3620.0)
RUINS = (20000.0, -14000.0)

# (nodes per side, half-width in metres), finest first. Each coarser grid's
# cell is a whole multiple of the finer one's and their borders line up.
LEVELS = [(321, 4000.0), (321, 16000.0), (161, 64000.0)]


def smooth(pts, n=12):
    """Catmull-Rom spline through the points (as in build_citadel.py)."""
    p = np.asarray(pts, float)
    p = np.vstack([2 * p[0] - p[1], p, 2 * p[-1] - p[-2]])
    out = []
    for i in range(1, len(p) - 2):
        for t in np.linspace(0, 1, n, endpoint=False):
            t2, t3 = t * t, t * t * t
            out.append(0.5 * ((2 * p[i]) + (-p[i - 1] + p[i + 1]) * t +
                              (2 * p[i - 1] - 5 * p[i] + 4 * p[i + 1] - p[i + 2]) * t2 +
                              (-p[i - 1] + 3 * p[i] - 3 * p[i + 1] + p[i + 2]) * t3))
    out.append(p[-2])
    return np.array(out)


def dense(pts, step):
    """Resample a polyline to roughly even spacing."""
    p = np.asarray(pts, float)
    seg = np.linalg.norm(np.diff(p, axis=0), axis=1)
    s = np.concatenate([[0], np.cumsum(seg)])
    t = np.linspace(0, s[-1], max(2, int(s[-1] / step) + 1))
    return np.stack([np.interp(t, s, p[:, 0]), np.interp(t, s, p[:, 1])], axis=1)


def south(pts):
    """Generator frame (x east, y north) to Godot's (x east, z south)."""
    p = np.asarray(pts, float).copy()
    p[:, 1] = -p[:, 1]
    return p


RIVER = dense(south(smooth(np.array([(21, 42), (20.5, 26), (20, 14), (19, 6), (16, -1), (11, -4.5), (6.2, -5.2),
                                     (3.75, -3.95), (2.9, -7.0), (2.5, -13), (0, -26), (-6, -42)]) * 1000.0, 14)), 60.0)
RILLS = [dense(south(smooth(p, 12)), 12.0) for p in (
    [(-700, 2200), (800, 5200), (5500, 10500), (12500, 14800), (20300, 18000)],
    [(-450, 1300), (1800, 2900), (7500, 4800), (13500, 6800), (19100, 7200)],
    [(-350, 800), (700, 1050), (2600, 900), (7000, 300), (12000, -2200), (13500, -2750)],
    [(-300, -800), (900, -1300), (2300, -1500), (4300, -2700), (6000, -4300), (7000, -5050)],
    [(-500, -1500), (-300, -3000), (600, -4400), (2000, -6500), (2820, -8200)],
)]


# Village centres, from the design brief.
VILLAGES = np.array([(-1148, -7059), (500, -2960), (2282, -1199), (6998, -6198), (13257, -13373), (3214, 3300),
                     (-658, 4514), (833, 2153), (9309, 703), (5971, -10931), (10961, -6104)], float)


def smoothstep(a, b, x):
    t = np.clip((x - a) / (b - a), 0.0, 1.0)
    return t * t * (3 - 2 * t)


def smootherstep(a, b, x):
    t = np.clip((x - a) / (b - a), 0.0, 1.0)
    return t * t * t * (t * (t * 6 - 15) + 10)


def perlin(x, z, seed):
    """Gradient noise in -1..1, the same for the same point whatever grid asks."""
    xi, zi = np.floor(x).astype(np.int64), np.floor(z).astype(np.int64)
    fx, fz = x - xi, z - zi

    def grad(ix, iz, dx, dz):
        h = (ix * 374761393 + iz * 668265263 + seed * 1442695041) & 0xFFFFFFFF
        h = ((h ^ (h >> 13)) * 1274126177) & 0xFFFFFFFF
        h ^= h >> 16
        a = h.astype(np.float64) * (2 * math.pi / 4294967296.0)
        return np.cos(a) * dx + np.sin(a) * dz

    u = fx * fx * fx * (fx * (fx * 6 - 15) + 10)
    v = fz * fz * fz * (fz * (fz * 6 - 15) + 10)
    a = grad(xi, zi, fx, fz) * (1 - u) + grad(xi + 1, zi, fx - 1, fz) * u
    b = grad(xi, zi + 1, fx, fz - 1) * (1 - u) + grad(xi + 1, zi + 1, fx - 1, fz - 1) * u
    return (a * (1 - v) + b * v) * 1.41


def to_line(P, x, z, chunk=20000):
    """For each point: distance to the polyline P, index of the nearest vertex,
    and which side of the line it is on (+1 left of the direction of travel)."""
    x, z = np.ravel(x), np.ravel(z)
    d = np.empty(len(x)); idx = np.empty(len(x), np.int64); side = np.empty(len(x))
    tx, tz = np.gradient(P[:, 0]), np.gradient(P[:, 1])
    for s in range(0, len(x), chunk):
        e = slice(s, s + chunk)
        dx, dz = x[e, None] - P[None, :, 0], z[e, None] - P[None, :, 1]
        dd = dx * dx + dz * dz
        i = np.argmin(dd, axis=1)
        r = np.arange(len(i))
        d[e] = np.sqrt(dd[r, i]); idx[e] = i
        side[e] = np.sign(tx[i] * dz[r, i] - tz[i] * dx[r, i])
    return d, idx, side


CITY_SIDE = to_line(RIVER, np.array([0.0]), np.array([0.0]))[2][0]


def pad_distance(x, z):
    """How far outside the untouched ground a point is (0 or less: inside)."""
    def box(x0, x1, hz):
        dx = np.maximum(np.maximum(x0 - x, x - x1), 0.0)
        dz = np.maximum(np.abs(z) - hz, 0.0)
        return np.hypot(dx, dz)
    d = np.hypot(x, z) - PAD_RADIUS
    d = np.minimum(d, box(0.0, 1000.0, 80.0))        # the road out of the main gate
    d = np.minimum(d, box(-1150.0, 0.0, 300.0))      # under the saddle, its terraces and glasshouses
    return d


def base(x, z):
    """The land before the streams cut into it, relative to the greybox's level."""
    shape = np.shape(x)
    x, z = np.ravel(x).astype(float), np.ravel(z).astype(float)
    r = np.hypot(x, z)
    d_riv, _, side = to_line(RIVER, x, z)
    far_bank = side != CITY_SIDE

    # Rolling ground: gentle by the city, bolder farther out.
    roll = perlin(x / 2400.0, z / 2400.0, 1) + 0.3 * perlin(x / 950.0 + 7.3, z / 950.0 - 2.1, 2) \
        + 0.6 * perlin(x / 6000.0 - 3.7, z / 6000.0 + 9.2, 3)
    amp = 22.0 + 22.0 * smoothstep(1500.0, 5000.0, r) + 30.0 * smoothstep(9000.0, 22000.0, r)
    h = roll * amp
    # Here and there a hill that stands on its own.
    knoll = np.maximum(perlin(x / 1900.0 + 11.1, z / 1900.0 - 5.3, 6) - 0.2, 0.0)
    h += 150.0 * knoll ** 1.5 * smoothstep(900.0, 2600.0, r)
    # Hills towards the horizon, and beyond the river.
    ridge = 1.0 - np.abs(perlin(x / 9000.0 + 1.7, z / 9000.0 + 4.4, 4))
    ridge = ridge * ridge * (0.75 + 0.5 * perlin(x / 3100.0, z / 3100.0, 5))
    far = smoothstep(14000.0, 40000.0, r)
    far = np.maximum(far, np.where(far_bank, smoothstep(1500.0, 9000.0, d_riv) * 0.7, 0.0))
    h += far * (50.0 + 480.0 * ridge)
    # Streams keep to the low ground: the hills stand back from them.
    d_rill = np.full(len(x), 1e9)
    for P in RILLS:
        d_rill = np.minimum(d_rill, to_line(P[::5], x, z)[0])
    h = (h + 2.0) * (0.25 + 0.75 * smoothstep(80.0, 1100.0, d_rill)) - 2.0
    # And the villages stand on easy ground.
    d_village = np.min(np.hypot(x[:, None] - VILLAGES[None, :, 0], z[:, None] - VILLAGES[None, :, 1]), axis=1)
    h *= 0.3 + 0.7 * smoothstep(150.0, 800.0, d_village)

    # The river valley: flood plain by the water, then the valley side.
    side_up = smoothstep(700.0, 4600.0, d_riv)
    plain = RIVER_LEVEL - GROUND + 3.0 + 4.0 * smoothstep(450.0, 1500.0, d_riv)
    h = np.maximum(plain * (1.0 - side_up) + h * side_up, plain)
    # Islands of dry ground for the harbour quays and the ruined river city.
    for (px, pz), flat, edge in ((HARBOUR, 280.0, 520.0), (RUINS, 800.0, 1300.0)):
        k = 1.0 - smoothstep(flat, edge, np.hypot(x - px, z - pz))
        h = h * (1.0 - k) + (RIVER_LEVEL - GROUND + 1.0) * k
        d_riv = d_riv + k * 2000.0
    # The channel itself.
    bank = smoothstep(430.0, 500.0, d_riv)
    h = (RIVER_LEVEL - GROUND - 5.0) * (1.0 - bank) + h * bank

    # A skirt of higher ground at the mountain's foot, burying its hem.
    mx, mz, mr = MOUNTAIN
    a = np.arctan2(-(z - mz), x - mx)
    back = (1.0 - np.cos(a)) * 0.5
    edge = mr * (1.0 + back * (0.25 + 0.08 * np.sin(4.0 * a)))
    out = np.hypot(x - mx, z - mz) - edge
    skirt = 1.0 - smoothstep(-150.0, 1800.0, out)
    h = h * smoothstep(-300.0, 500.0, out) + 14.0 * skirt * skirt
    # Deep inside the mountain's footprint, keep well under its rock.
    h = np.where(out < -150.0, np.minimum(h, 14.0 - 60.0 * smoothstep(-150.0, -500.0, out)), h)

    h *= smootherstep(0.0, 650.0, pad_distance(x, z))
    return h.reshape(shape)


# The beds of the streams: a little below the land along the way, and never
# rising downstream, so the water always has somewhere to go.
BEDS = []
for P in RILLS:
    ground = base(P[:, 0], P[:, 1])
    # Smooth the profile over about 300 m before lowering it.
    k = 25
    padded = np.concatenate([np.full(k, ground[0]), ground, np.full(k, ground[-1])])
    ground = np.convolve(padded, np.ones(2 * k + 1) / (2 * k + 1), mode="valid")
    BEDS.append(np.minimum.accumulate(ground - 2.5))


def land(x, z, cell):
    """Height of the land relative to the greybox's level, for a grid of this cell size."""
    shape = np.shape(x)
    h = np.ravel(base(x, z))
    xr, zr = np.ravel(x).astype(float), np.ravel(z).astype(float)
    keep = smoothstep(0.0, 120.0, pad_distance(xr, zr))
    floor_w = max(14.0, 0.75 * cell)
    side_w = max(70.0, 2.5 * cell)
    for P, bed in zip(RILLS, BEDS):
        near = np.where((xr > P[:, 0].min() - 600) & (xr < P[:, 0].max() + 600) & (zr > P[:, 1].min() - 600) & (zr < P[:, 1].max() + 600))[0]
        if len(near) == 0:
            continue
        d, i, _ = to_line(P, xr[near], zr[near])
        cut = (1.0 - smoothstep(floor_w, floor_w + side_w, d)) * keep[near]
        h[near] -= cut * np.maximum(h[near] - bed[i], 0.0)
    return h.reshape(shape)


def main():
    grids = []
    for n, half in LEVELS:
        axis = np.linspace(-half, half, n)
        x, z = np.meshgrid(axis, axis)                   # rows are z, columns x
        cell = 2 * half / (n - 1)
        grids.append(land(x, z, cell) + GROUND)
        print(f"grid {n}x{n}, cell {cell:.0f} m: {grids[-1].min():.1f} .. {grids[-1].max():.1f} m")
    # Where a finer grid ends, its outermost nodes take the coarser grid's
    # slope, so the two sheets of ground meet without a crack.
    for k in range(len(LEVELS) - 2, -1, -1):
        (n, half), (cn, chalf) = LEVELS[k], LEVELS[k + 1]
        caxis = np.linspace(-chalf, chalf, cn)
        axis = np.linspace(-half, half, n)
        coarse = grids[k + 1]
        # Towards its edge the finer grid gives way to the coarser one's
        # smoother shape, so there is no step where they meet.
        rows = np.array([np.interp(axis, caxis, row) for row in coarse])
        fill = np.array([np.interp(axis, caxis, col) for col in rows.T]).T
        inward = np.minimum.outer(np.minimum(np.arange(n), n - 1 - np.arange(n)), np.minimum(np.arange(n), n - 1 - np.arange(n)))
        w = smoothstep(0.0, 14.0, inward.astype(float))
        grids[k] = fill * (1.0 - w) + grids[k] * w
        for edge in (-half, half):
            j = int(round((edge + chalf) / (2 * chalf) * (cn - 1)))
            assert abs(caxis[j] - edge) < 1e-6
            grids[k][0 if edge < 0 else n - 1, :] = np.interp(axis, caxis, coarse[j, :])
            grids[k][:, 0 if edge < 0 else n - 1] = np.interp(axis, caxis, coarse[:, j])
    pad = grids[0][np.hypot(*np.meshgrid(np.linspace(-4000, 4000, 321), np.linspace(-4000, 4000, 321))) < PAD_RADIUS]
    assert np.all(pad.astype("<f4") == np.float32(GROUND)), "the ground by the city moved"
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, "wb") as f:
        f.write(b"LAND")
        f.write(struct.pack("<if", len(LEVELS), RIVER_LEVEL))
        for (n, half), g in zip(LEVELS, grids):
            f.write(struct.pack("<if", n, half))
            f.write(g.astype("<f4").tobytes())
    print("wrote", OUT, os.path.getsize(OUT), "bytes")
    return grids


if __name__ == "__main__":
    main()
