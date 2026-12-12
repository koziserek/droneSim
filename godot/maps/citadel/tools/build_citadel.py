#!/usr/bin/env python3
"""Generate the seven-tier citadel greybox for Godot, plus its design documents.

Outputs
  <out.glb>            the model, as a tree of named nodes
  <design>/items.csv   every block, facility, gate, tunnel and planned item with coordinates
  <design>/DESIGN_BRIEF.md   the city plan in words and tables, generated from the same data

Modelling frame (metres): x = east, y = north, z = up.
Exported frame (glTF / Godot): X = east, Y = up, Z = south.  All coordinates in the
documents are in the Godot frame.

Usage: python3 build_citadel.py <out.glb> [design_dir] [layout.json]
Needs: numpy, trimesh, manifold3d
"""
import csv, json, math, os, sys
import numpy as np
import trimesh
from manifold3d import Manifold, CrossSection, OpType

OUT = sys.argv[1] if len(sys.argv) > 1 else "citadel_greybox.glb"
DESIGN = sys.argv[2] if len(sys.argv) > 2 else None
LAYOUT = sys.argv[3] if len(sys.argv) > 3 else None
rng = np.random.default_rng(7)

# ================================================================= key numbers
FT = 0.3048
STEP = 700 * FT / 6                       # rise per level: the top level is 700 ft above the gate
H = [STEP * i for i in range(7)]          # floor height of levels 1..7
R = [470.0, 400.0, 335.0, 272.0, 210.0, 150.0, 88.0]   # outer radius of levels 1..7 (estimate)
GATE = [0.0, -45.0, 45.0, -50.0, 52.0, -68.0]          # gate bearing of walls 1..6, degrees from east, + = north
SLOPE = [0.20, 0.20, 0.20, 0.25, 0.25]                 # ramp gradient up to gates 2..6
TOWER_H = 300 * FT                                     # 50 fathoms
WALL1_T, WALL1_H = 10.0, 30.0
WALL_T, WALL_H = 4.0, 10.0
KEEL_TIP, KEEL_BASE, KEEL_HW = 418.0, 60.0, 34.0       # prow x, root x, half-width at the root
SADDLE_Z, SADDLE_HW = 152.0, 60.0
GROUND_Z = -0.3
RAMP_W = 10.0
TUNNEL_W, TUNNEL_WALL_H = 12.0, 7.0                    # arch radius = TUNNEL_W / 2, so the crown is 13 m up

# Planning assumptions used for the capacity figures in the design brief
M2_PER_PERSON = {"dwelling": 25.0, "townhouse": 40.0, "shop": 25.0, "workshop": 25.0, "official": 30.0}
LIVING_SHARE = {"dwelling": 0.80, "townhouse": 0.60, "shop": 0.50, "workshop": 0.50, "official": 0.40}
WATER_L_PER_DAY, SIEGE_L_PER_DAY, SIEGE_DAYS = 20.0, 10.0, 60
GRAIN_T_PER_YEAR, GRAIN_T_PER_M3 = 0.25, 0.75
GRAIN_DEPTH_M, GRAIN_FLOOR_SHARE, STORE_FLOOR_M = 1.2, 0.6, 3.5
GRAIN_YIELD_T_PER_HA = 0.6                  # net of seed corn
WORKERS_PER_HA = {"grain": 1 / 6, "spring": 1 / 6, "fallow": 1 / 6, "garden": 1.0, "orchard": 1 / 4, "pasture": 1 / 30}
WORKING_SHARE = 0.5                         # share of people who can work the land
MILL_T_PER_DAY, MILL_DAYS = 0.8, 300
FIREWOOD_T_PER_PERSON, WOODLAND_T_PER_HA = 0.8, 3.0

COLORS = {
    "ground": (0.36, 0.45, 0.27), "paving": (0.74, 0.73, 0.68), "rock": (0.60, 0.60, 0.58),
    "wall_outer": (0.17, 0.17, 0.19), "walls": (0.90, 0.89, 0.85), "ramps": (0.70, 0.64, 0.52),
    "dwelling": (0.87, 0.85, 0.79), "townhouse": (0.93, 0.90, 0.80), "shop": (0.86, 0.66, 0.36),
    "workshop": (0.62, 0.50, 0.40), "official": (0.74, 0.79, 0.86),
    "square": (0.80, 0.74, 0.60), "storage": (0.55, 0.42, 0.24), "civic": (0.52, 0.64, 0.80),
    "military": (0.42, 0.46, 0.54), "water": (0.20, 0.50, 0.78), "healing": (0.62, 0.80, 0.66),
    "hospitality": (0.82, 0.52, 0.40), "citadel": (0.97, 0.97, 0.95), "gardens": (0.33, 0.55, 0.30),
    "mountain": (0.44, 0.44, 0.46), "snow": (0.95, 0.96, 0.98), "river": (0.20, 0.38, 0.55),
    "roads": (0.62, 0.56, 0.42), "out_wall": (0.56, 0.55, 0.52), "ruins": (0.50, 0.50, 0.48),
    "farms": (0.66, 0.58, 0.44), "tombs": (0.84, 0.84, 0.87), "rural": (0.80, 0.72, 0.60),
    "grain": (0.80, 0.71, 0.38), "spring": (0.58, 0.66, 0.32), "fallow": (0.50, 0.47, 0.33), "pasture": (0.44, 0.58, 0.30),
    "garden": (0.30, 0.48, 0.22), "orchard": (0.40, 0.54, 0.27), "trees": (0.18, 0.36, 0.16), "rill": (0.25, 0.45, 0.62),
}
GROUPS = ["Terrain", "Hill", "Defences", "Roads_and_ramps", "Tier1", "Tier2", "Tier3", "Tier4", "Tier5", "Tier6",
          "Tier7_Citadel", "Saddle", "Water_supply", "Townlands", "Outworks", "Spawns"]
ZONE_NODE = {"dwelling": "Dwellings", "townhouse": "Townhouses", "shop": "Shops", "workshop": "Workshops",
             "official": "Official_houses"}

def rad(d):
    return math.radians(d)

def tier_group(level):
    return "Tier7_Citadel" if level == 7 else f"Tier{level}"

def keel_hw(x):
    """Half-width of the keel at a given x."""
    return max(0.0, KEEL_HW * (KEEL_TIP - x) / (KEEL_TIP - KEEL_BASE))

# ================================================================= model nodes and the item list
NODES = {}          # node name -> dict(group, color, chunks)
ITEMS = []          # one row per thing a designer may need to find

def reg(node, group, color):
    NODES.setdefault(node, dict(group=group, color=color, chunks=[]))
    return node

def add(node, V, F):
    NODES[node]["chunks"].append((np.asarray(V, float), np.asarray(F, int)))

def add_m(node, m):
    mesh = m.to_mesh()
    add(node, np.asarray(mesh.vert_properties)[:, :3], np.asarray(mesh.tri_verts))

def item(id, name, kind, tier, pos, size=(0, 0, 0), yaw=0.0, status="greybox", priority=3, notes="",
         node="", end=None, capacity=0):
    """pos = base centre in the modelling frame; size = (along local x, along local y, height)."""
    ITEMS.append(dict(id=id, name=name, kind=kind, tier=tier, pos=tuple(float(v) for v in pos),
                      size=tuple(float(v) for v in size), yaw=float(yaw), status=status, priority=priority,
                      notes=notes, node=node, end=None if end is None else tuple(float(v) for v in end),
                      capacity=int(capacity)))

def landmark(id, name, kind, tier, priority=2, notes=""):
    """Register a node of its own for a named facility and return the node name."""
    return reg(f"{id} - {name}", tier_group(tier) if isinstance(tier, int) else tier, kind)

BOX_F = np.array([(0, 2, 1), (0, 3, 2), (4, 5, 6), (4, 6, 7), (0, 1, 5), (0, 5, 4),
                  (1, 2, 6), (1, 6, 5), (2, 3, 7), (2, 7, 6), (3, 0, 4), (3, 4, 7)])

def box(node, cx, cy, z0, lx, ly, lz, yaw_deg=0.0):
    """Box centred on (cx, cy), base at z0, lx along its local x, rotated by yaw about z."""
    hx, hy = lx / 2, ly / 2
    loc = np.array([(-hx, -hy, 0), (hx, -hy, 0), (hx, hy, 0), (-hx, hy, 0),
                    (-hx, -hy, lz), (hx, -hy, lz), (hx, hy, lz), (-hx, hy, lz)], float)
    c, s = math.cos(rad(yaw_deg)), math.sin(rad(yaw_deg))
    V = np.empty_like(loc)
    V[:, 0] = cx + loc[:, 0] * c - loc[:, 1] * s
    V[:, 1] = cy + loc[:, 0] * s + loc[:, 1] * c
    V[:, 2] = z0 + loc[:, 2]
    add(node, V, BOX_F)

def polar(r, th_deg):
    return r * math.cos(rad(th_deg)), r * math.sin(rad(th_deg))

def polar_box(node, r, th_deg, z0, tangential, radial, lz):
    x, y = polar(r, th_deg)
    box(node, x, y, z0, tangential, radial, lz, th_deg + 90)

def m_box(x0, x1, y0, y1, z0, z1):
    return Manifold.cube([x1 - x0, y1 - y0, z1 - z0]).translate([x0, y0, z0])

def m_polar_box(r, th_deg, z0, tangential, radial, lz):
    return (Manifold.cube([radial, tangential, lz]).translate([-radial / 2, -tangential / 2, 0])
            .rotate([0, 0, th_deg]).translate([*polar(r, th_deg), z0]))

def m_ring(r_out, thickness, z0, z1, seg=160):
    o = Manifold.cylinder(z1 - z0, r_out, r_out, seg)
    i = Manifold.cylinder(z1 - z0 + 2, r_out - thickness, r_out - thickness, seg).translate([0, 0, -1])
    return (o - i).translate([0, 0, z0])

def m_prism_xz(poly_xz, y0, y1):
    """Extrude a polygon given in the (x, z) plane along y."""
    p = np.array(poly_xz, float)
    area = 0.5 * np.sum(p[:, 0] * np.roll(p[:, 1], -1) - np.roll(p[:, 0], -1) * p[:, 1])
    if area < 0:
        p = p[::-1]
    m = Manifold.extrude(CrossSection([p.tolist()]), y1 - y0)
    return m.rotate([90, 0, 0]).translate([0, y1, 0])

def ribbon(node, pts, width, z):
    """Flat strip following a polyline, facing up."""
    p = np.asarray(pts, float)
    d = np.gradient(p, axis=0)
    d /= np.linalg.norm(d, axis=1)[:, None]
    n = np.stack([-d[:, 1], d[:, 0]], axis=1) * width / 2
    V = np.zeros((2 * len(p), 3))
    V[0::2, :2], V[1::2, :2], V[:, 2] = p + n, p - n, z
    F = []
    for i in range(len(p) - 1):
        a, b, c, e = 2 * i, 2 * i + 1, 2 * i + 2, 2 * i + 3
        F += [(a, b, e), (a, e, c)]
    add(node, V, F)

def smooth(pts, n=12):
    """Catmull-Rom spline through the points."""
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

for n_, g_, c_ in (("ground", "Terrain", "ground"), ("mountain", "Terrain", "mountain"), ("snow", "Terrain", "snow"),
                   ("water", "Terrain", "river"), ("rock", "Hill", "rock"), ("paving", "Hill", "paving"),
                   ("wall_outer", "Defences", "wall_outer"), ("walls", "Defences", "walls"),
                   ("ramps", "Roads_and_ramps", "ramps"), ("roads", "Roads_and_ramps", "roads"),
                   ("tombs", "Saddle", "tombs"), ("out_wall", "Outworks", "out_wall"),
                   ("ruins", "Outworks", "ruins")):
    reg(n_, g_, c_)

# ================================================================= hill, keel, tunnels
keel = Manifold.extrude(CrossSection([[(KEEL_TIP, 0), (KEEL_BASE, KEEL_HW), (KEEL_BASE, -KEEL_HW)]]), H[6])
saddle = m_box(-900, -120, -SADDLE_HW, SADDLE_HW, GROUND_Z, SADDLE_Z)
tiers = [Manifold.cylinder(H[k] - GROUND_Z, R[k], R[k], 160).translate([0, 0, GROUND_Z]) for k in range(1, 7)]
rock = Manifold.batch_boolean(tiers + [keel, saddle], OpType.Add)

tunnels, cuts = [], []                     # tunnels: (level, x, half_length)
for j in range(2, 7):                      # the road on levels 2..6 passes through the keel
    xt = R[j] + 28.0
    half = keel_hw(xt - TUNNEL_W / 2) + 6.0
    z = H[j - 1]
    barrel = (Manifold.cylinder(2 * half, TUNNEL_W / 2, TUNNEL_W / 2, 32).rotate([90, 0, 0])
              .translate([xt, half, z + TUNNEL_WALL_H]))
    cuts.append(m_box(xt - TUNNEL_W / 2, xt + TUNNEL_W / 2, -half, half, z, z + TUNNEL_WALL_H) + barrel)
    tunnels.append((j, xt, half))
    item(f"K{j}", f"Keel tunnel, tier {j}", "tunnel", j, (xt, -half, z), (TUNNEL_W, 2 * half, 13.0), 0, priority=2,
         node="rock", end=(xt, half, z), notes="Arched, 12 m wide, 13 m to the crown. Runs south to north through the keel.")

# Seventh gate: a sloping tunnel from inside the level-6 keel tunnel up to the citadel court.
CIT_X0 = tunnels[-1][1]
CIT_RUN = STEP / math.tan(rad(30))
CIT_X1 = CIT_X0 - CIT_RUN
CIT_CLEAR, CIT_HW = 9.0, 5.0
cuts.append(m_prism_xz([(CIT_X0, H[5]), (CIT_X1, H[6]), (CIT_X1, H[6] + CIT_CLEAR), (CIT_X0, H[5] + CIT_CLEAR)],
                       -CIT_HW, CIT_HW))
rock = rock - Manifold.batch_boolean(cuts, OpType.Add)
add_m("rock", rock)
add_m("paving", Manifold.cylinder(-GROUND_Z, R[0] + 25, R[0] + 25, 160).translate([0, 0, GROUND_Z]))

item("G7", "Seventh gate: sloping tunnel to the citadel", "tunnel", 7, (CIT_X0, 0, H[5]), (10.0, CIT_RUN, CIT_CLEAR), 0,
     priority=1, node="rock", end=(CIT_X1, 0, H[6]),
     notes="Starts inside keel tunnel K6, climbs west at 30 degrees, opens in the citadel court. Needs a gatehouse and lamps.")
item("KEEL", "The keel", "structure", 0, (KEEL_BASE, 0, 0), (KEEL_TIP - KEEL_BASE, 2 * KEEL_HW, H[6]), 0, priority=2,
     node="rock", end=(KEEL_TIP, 0, H[6]), notes="Rock prow from the citadel to above the main gate. Top is a walkway with parapets.")
for k in range(7):
    item(f"TIER{k + 1}", f"Tier {k + 1} floor", "structure", k + 1, (0, 0, H[k]), (2 * R[k], 2 * R[k], 0), 0, priority=3,
         node="rock" if k else "paving", notes=f"Outer radius {R[k]:.0f} m, floor {H[k]:.1f} m above the main gate.")

# ================================================================= walls and gates
gate_cut_1 = m_box(R[0] - WALL1_T - 4, R[0] + 4, -7, 7, -1, 18)
saddle_cut = m_box(-920, -119.5, -SADDLE_HW - 0.5, SADDLE_HW + 0.5, -5, 400)
add_m("wall_outer", m_ring(R[0], WALL1_T, 0, WALL1_H) - gate_cut_1 - saddle_cut)
for s in (-1, 1):
    box("wall_outer", R[0] + 2, s * 16, 0, 18, 18, 44)
for th in range(-165, 166, 15):
    if abs(th) < 10 or abs(th) > 160:
        continue
    polar_box("wall_outer", R[0] + 1, th, 0, 16, 16, 36)
item("G1", "Main gate", "gate", 1, (R[0] - WALL1_T / 2, 0, 0), (14, WALL1_T, 18), 90, priority=1, node="wall_outer",
     notes="Opening 14 m wide, 18 m high, facing east, between two 44 m towers. Needs doors and a gatehouse.")
item("WALL1", "Outer wall", "wall", 1, (0, 0, 0), (2 * R[0], 2 * R[0], WALL1_H), 0, priority=2, node="wall_outer",
     notes="Dark stone, 10 m thick, 30 m high, with a bastion every 15 degrees.")

inner_walls = []
for k in range(1, 6):
    w = m_ring(R[k], WALL_T, H[k], H[k] + WALL_H)
    w = w - m_polar_box(R[k] - WALL_T / 2, GATE[k], H[k] - 1, 10, 12, 9)
    w = w - keel - saddle_cut
    if k == 5:
        w = w - m_polar_box(R[k] - WALL_T / 2, 180, H[k] - 1, 8, 12, 9)
    inner_walls.append(w)
    for s in (-1, 1):
        polar_box("walls", R[k] - 5, GATE[k] + s * math.degrees(9.5 / R[k]), H[k], 6, 6, 17)
    gx, gy = polar(R[k] - WALL_T / 2, GATE[k])
    item(f"G{k + 1}", f"Gate {k + 1}", "gate", k + 1, (gx, gy, H[k]), (10, WALL_T, 8), GATE[k] + 90, priority=1, node="walls",
         notes=f"Opening 10 m wide, 8 m high, on bearing {GATE[k]:.0f}. Needs doors and a gatehouse.")
    item(f"WALL{k + 1}", f"Wall of tier {k + 1}", "wall", k + 1, (0, 0, H[k]), (2 * R[k], 2 * R[k], WALL_H), 0, priority=3,
         node="walls", notes="White stone, 4 m thick, 10 m above its own tier.")
item("DOOR", "Closed door to the tombs", "gate", 6, (-R[5] + WALL_T / 2, 0, H[5]), (8, WALL_T, 8), 90, priority=2, node="walls",
     notes="Opening in the west wall of tier 6, leading down to the saddle.")
cit_wall = m_ring(R[6], 3.0, H[6], H[6] + 5) - m_box(60, 100, -keel_hw(R[6]), keel_hw(R[6]), H[6] - 1, H[6] + 10)
inner_walls.append(cit_wall)
for s in (-1, 1):
    a = np.array([R[6] - 1, s * keel_hw(R[6] - 1)])
    b = np.array([KEEL_TIP, 0.0])
    n = np.array([0.0, -s * 0.8])
    pts = [(*a, H[6]), (*b, H[6]), (*(b + n), H[6]), (*(a + n), H[6]),
           (*a, H[6] + 1.4), (*b, H[6] + 1.4), (*(b + n), H[6] + 1.4), (*(a + n), H[6] + 1.4)]
    inner_walls.append(Manifold.hull_points(np.array(pts)))
add_m("walls", Manifold.batch_boolean(inner_walls, OpType.Add))

# ================================================================= ramps up to gates 2..6
ramps, ramp_solids = [], []                # ramps: (level it stands on, bearing at the foot, bearing past the gate)
for j in range(1, 6):
    k = j
    th_gate, s = GATE[k], (1 if GATE[k] > 0 else -1)
    r_in, r_out = R[k] - 0.5, R[k] + RAMP_W
    landing = math.degrees(8.0 / R[k])
    span = math.degrees(STEP / SLOPE[j - 1] / (R[k] + RAMP_W / 2))
    th_top = th_gate - s * landing
    th_start = th_top - s * span
    ramps.append((j, th_start, th_gate + s * landing))
    assert abs(th_start) > math.degrees(keel_hw(R[k]) / R[k]) + 2, f"ramp {j} runs into the keel"
    n = max(4, int(span / 2.5))
    angles = [th_start + (th_top - th_start) * i / n for i in range(n + 1)] + [th_gate + s * landing]
    heights = [H[j - 1] + STEP * i / n for i in range(n + 1)] + [H[j]]
    for i in range(len(angles) - 1):
        pts = []
        for th, z in ((angles[i], heights[i]), (angles[i + 1], heights[i + 1])):
            c, sn = math.cos(rad(th)), math.sin(rad(th))
            for r in (r_in, r_out):
                pts += [(r * c, r * sn, H[j - 1] - 0.3), (r * c, r * sn, max(z, H[j - 1] + 0.05))]
        ramp_solids.append(Manifold.hull_points(np.array(pts)))
    item(f"RAMP{j}", f"Ramp from tier {j} to gate {j + 1}", "ramp", j, (*polar(R[k] + RAMP_W / 2, th_start), H[j - 1]),
         (STEP / SLOPE[j - 1], RAMP_W, STEP), th_start + 90, priority=2, node="ramps",
         end=(*polar(R[k] + RAMP_W / 2, th_gate), H[j]),
         notes=f"10 m wide, {SLOPE[j - 1] * 100:.0f}% gradient, against the cliff of tier {j + 1}. Too steep for loaded carts: see the brief.")
ramp_solids.append(Manifold.hull_points(np.array(
    [(-R[5] + 2, y, z) for y in (-6, 6) for z in (SADDLE_Z - 0.3, H[5])] +
    [(-265, y, z) for y in (-6, 6) for z in (SADDLE_Z - 0.3, SADDLE_Z + 0.05)])))
add_m("ramps", Manifold.batch_boolean(ramp_solids, OpType.Add))

# ================================================================= where things may not be built
def blocked(level, r, th_deg, half_len):
    """True if something centred at (r, th) on this level would sit on a road, ramp, gate or the keel."""
    x, y = polar(r, th_deg)
    pad = math.degrees((half_len + 3) / r)
    if x > 0 and abs(y) < keel_hw(x) + half_len + 9:
        return True
    if level == 1 and x > 0 and abs(y) < 46:                       # court behind the main gate
        return True
    if level >= 2:
        xt = R[level] + 28.0                                       # approach to the keel tunnel
        if abs(x - xt) < 14 and abs(y) < 95:
            return True
    if level <= 5 and x < 0 and abs(y) < SADDLE_HW + half_len + 4:
        return True
    if level == 6:
        if x < 0 and abs(y) < 16 + half_len:                       # way to the closed door
            return True
        if -132 - pad < th_deg < -90 + pad and r > R[5] - 42:      # houses of healing and garden
            return True
        if 20 - pad < th_deg < 44 + pad and r > R[5] - 30:         # stables
            return True
    if level >= 2:                                                 # square inside this level's own gate
        gx, gy = polar(R[level - 1], GATE[level - 1])
        if math.hypot(x - gx, y - gy) < 24 + half_len:
            return True
    for (lv, a0, a1) in ramps:
        if lv == level and r < R[level] + RAMP_W + 14:
            if min(a0, a1) - pad - 1.5 < th_deg < max(a0, a1) + pad + 1.5:
                return True
    return False

def row_span(level, rows):
    """Radial extent of the building rows A (inner), B (middle), C (against the outer wall)."""
    r_in = R[level]
    r_out = R[level - 1] - (WALL1_T if level == 1 else WALL_T)
    spans = {"A": (r_in + 14, r_in + 24), "B": (r_in + 34, r_in + 44), "C": (r_out - 9.5, r_out - 0.5)}
    return min(spans[c][0] for c in rows), max(spans[c][1] for c in rows)

# ================================================================= the city programme
# (id, name, kind, tier, bearing, rows, length along the street, height [0 = open square], priority, notes)
PROGRAMME = [
    ("T1-MARKET", "Great market square", "square", 1, 14, "AB", 60, 0, 1, "Main food market, just inside the gate. Stalls, weigh-house, carts."),
    ("T1-MARKET-HALL", "Market hall and weigh-house", "civic", 1, 14, "C", 40, 10, 2, "Covered trading, tolls, weights and measures."),
    ("T1-WAREHOUSE", "Bonded warehouses", "storage", 1, 27, "BC", 44, 10, 2, "Bulk goods from the harbour road."),
    ("T1-GRANARY-N", "North granary", "storage", 1, 41, "BC", 46, 14, 1, "Grain store with raised floors and hoists."),
    ("T1-MILL", "Horse mills and bakehouses", "workshop", 1, 54, "B", 30, 8, 2, "Grinds grain from the granary next door."),
    ("T1-CARAVAN", "Carters' yard and stables", "hospitality", 1, -13, "BC", 50, 7, 2, "Where carts unload: goods go on by pack animal or porter."),
    ("T1-BARRACKS", "Gate garrison barracks", "military", 1, -30, "C", 50, 9, 2, "Against the outer wall beside the gate."),
    ("T1-GUESTHOUSE", "Old guesthouse", "hospitality", 1, -62, "BC", 36, 12, 2, "On the lampwrights' street."),
    ("T1-GRANARY-S", "South granary", "storage", 1, -100, "BC", 46, 14, 1, "Second grain store, away from the first in case of fire."),
    ("T1-DEPOT", "Night-soil and refuse depot", "civic", 1, 122, "C", 24, 5, 3, "Collected by cart each night and taken to the farms."),
    ("T2-MARKET", "Craft market square", "square", 2, -72, "AB", 44, 0, 2, "Workshop goods and daily food."),
    ("T2-GUILD", "Guildhall of the crafts", "civic", 2, -28, "BC", 34, 13, 3, ""),
    ("T2-BATHS", "Public baths and wash-house", "civic", 2, -97, "BC", 36, 9, 2, "Fed by the tier cistern; waste water goes to the tier-1 drain."),
    ("T2-GRANARY", "Tier-2 granary", "storage", 2, 72, "BC", 40, 13, 2, ""),
    ("T3-MARKET", "Neighbourhood market square", "square", 3, 76, "AB", 40, 0, 2, ""),
    ("T3-SCHOOL", "School and scriveners' hall", "civic", 3, 104, "BC", 30, 11, 3, ""),
    ("T3-OVENS", "Common ovens", "workshop", 3, -82, "B", 24, 8, 3, "Shared bakehouse: keeps fire out of the houses."),
    ("T3-STORE", "Tier-3 siege storehouse", "storage", 3, -110, "BC", 36, 12, 2, ""),
    ("T4-SQUARE", "Neighbourhood square", "square", 4, -82, "AB", 36, 0, 3, ""),
    ("T4-HALL", "Assembly hall", "civic", 4, -108, "BC", 34, 14, 3, ""),
    ("T4-ARMOURY", "City armoury", "military", 4, 80, "BC", 34, 11, 2, ""),
    ("T4-STORE", "Tier-4 siege storehouse", "storage", 4, 108, "BC", 32, 11, 2, ""),
    ("T5-ARCHIVE", "Archives and library", "civic", 5, 86, "BC", 36, 14, 2, "The city's records and lore."),
    ("T5-SQUARE", "Upper square", "square", 5, 116, "AB", 30, 0, 3, ""),
    ("T5-TREASURY", "Treasury and mint", "civic", 5, -102, "BC", 28, 12, 3, ""),
    ("T6-GUEST", "Guest houses for envoys", "hospitality", 6, 76, "BC", 30, 11, 3, ""),
    ("T6-OFFICERS", "Captains' lodgings", "military", 6, 112, "BC", 30, 10, 3, ""),
    ("T6-CISTERN", "Upper cistern and water tower", "water", 6, 150, "B", 20, 12, 1, "Where the pressure main arrives: tier 6 and the citadel stand above the canal. A reserve for every tier below."),
    ("T6-ARMOURY", "Citadel guard armoury", "military", 6, -48, "BC", 26, 10, 3, ""),
]
# Public fountains: (tier, bearing). Each sits on a small pocket square on the inner row, or in a market square.
FOUNTAINS = [(1, 14), (1, 62), (1, 105), (1, 150), (1, -24, "B"), (1, -58), (1, -95), (1, -135), (1, -160),
             (2, -72), (2, -30), (2, 28, "B"), (2, 62), (2, 100), (2, 140), (2, -112), (2, -150),
             (3, 76), (3, 22), (3, -35, "B"), (3, 120), (3, 155), (3, -72), (3, -118), (3, -155),
             (4, -82), (4, -25), (4, 30, "B"), (4, 72), (4, 122), (4, 155), (4, -128), (4, -155),
             (5, 116), (5, 25), (5, 70), (5, -40, "B"), (5, 150), (5, -95), (5, -140),
             (6, 76), (6, 30), (6, -30), (6, 120), (6, -160)]

PLOTS = []          # (level, bearing, half-angle, r_inner, r_outer)
problems = []
def reserve(id, level, bearing, rows, length):
    ra, rb = row_span(level, rows)
    rc = (ra + rb) / 2
    for r in (ra + 1, rc, rb - 1):
        if blocked(level, r, bearing, length / 2):
            problems.append(f"{id}: tier {level} bearing {bearing} rows {rows} is blocked at r={r:.0f}")
    half = math.degrees(length / 2 / rc)
    for (lv, b, h, pa, pb) in PLOTS:
        if lv == level and abs(b - bearing) < h + half + 0.3 and pa < rb + 1 and pb > ra - 1:
            problems.append(f"{id}: overlaps another plot on tier {level} near bearing {b}")
    PLOTS.append((level, bearing, half, ra, rb))
    return ra, rb, rc

square_of = {}      # (tier, bearing) -> centre radius of a market square, for fountains that sit in one
for (pid, name, kind, level, bearing, rows, length, height, prio, notes) in PROGRAMME:
    ra, rb, rc = reserve(pid, level, bearing, rows, length)
    node = landmark(pid, name, kind, level)
    x, y = polar(rc, bearing)
    if height == 0:
        polar_box(node, rc, bearing, H[level - 1], length, rb - ra, 0.15)
        square_of[(level, bearing)] = rc
        item(pid, name, kind, level, (x, y, H[level - 1]), (length, rb - ra, 0), bearing + 90, priority=prio, notes=notes, node=node)
    else:
        polar_box(node, rc, bearing, H[level - 1], length, rb - ra, height)
        item(pid, name, kind, level, (x, y, H[level - 1]), (length, rb - ra, height), bearing + 90, priority=prio, notes=notes, node=node)

fountain_no = {}
for (level, bearing, *frow) in FOUNTAINS:
    fountain_no[level] = fountain_no.get(level, 0) + 1
    fid = f"T{level}-FTN-{fountain_no[level]}"
    if (level, bearing) in square_of:
        rc = square_of[(level, bearing)]
    else:
        ra, rb, rc = reserve(fid, level, bearing, frow[0] if frow else "A", 14)
        sq = landmark(fid + "-SQ", "Fountain square", "square", level)
        polar_box(sq, rc, bearing, H[level - 1], 14, rb - ra, 0.15)
    node = landmark(fid, "Public fountain", "water", level)
    x, y = polar(rc, bearing)
    add_m(node, Manifold.cylinder(0.9, 2.2, 2.2, 16).translate([x, y, H[level - 1] + 0.15]))
    add_m(node, Manifold.cylinder(2.4, 0.5, 0.4, 8).translate([x, y, H[level - 1] + 0.15]))
    item(fid, "Public fountain", "water", level, (x, y, H[level - 1]), (4.4, 4.4, 2.5), 0, priority=2, node=node,
         notes="Basin with spouts, fed from the tier cistern. Overflow runs to the street drain.")
if problems:
    sys.exit("Programme does not fit:\n  " + "\n  ".join(problems))

# ================================================================= citadel (tier 7)
def cit(id, name, kind, x, y, lx, ly, lz, prio=2, notes=""):
    node = landmark(id, name, kind, 7)
    box(node, x, y, H[6], lx, ly, lz)
    item(id, name, kind, 7, (x, y, H[6]), (lx, ly, lz), 0, priority=prio, notes=notes, node=node)

node = landmark("T7-TOWER", "White tower", "citadel", 7)
tower = Manifold.cylinder(80.0, 11.0, 7.5, 8).rotate([0, 0, 22.5])
spire = Manifold.cylinder(TOWER_H - 80.0, 7.5, 0.4, 8).rotate([0, 0, 22.5]).translate([0, 0, 80.0])
add_m(node, (tower + spire).translate([-15, 0, H[6]]))
item("T7-TOWER", "White tower", "citadel", 7, (-15, 0, H[6]), (22, 22, TOWER_H), 0, priority=1, node=node,
     notes="300 ft (91.4 m) from base to pinnacle; the tip is 1,000 ft above the plain.")
cit("T7-HALL", "Tower hall", "citadel", -15, 0, 54, 26, 18, 1, "Great hall at the foot of the tower, entrance facing the fountain court.")
cit("T7-KINGS-HOUSE", "King's house", "citadel", -20, 48, 34, 20, 14)
cit("T7-FEAST-HALL", "Hall of feasts", "citadel", -20, -48, 40, 22, 15)
cit("T7-GUARD-N", "Guard lodgings (north)", "military", 30, 56, 30, 11, 9, 3)
cit("T7-GUARD-S", "Guard lodgings (south)", "military", 30, -56, 30, 11, 9, 3)
cit("T7-STORE", "Citadel storehouse and kitchens", "storage", -62, 0, 14, 30, 8, 3, "Last-stand stores for the citadel.")
node = landmark("T7-FOUNTAIN", "Fountain and the white tree", "water", 7)
add_m(node, Manifold.cylinder(1.0, 5.0, 5.0, 24).translate([32, 0, H[6]]))
add_m(node, Manifold.cylinder(5.0, 0.5, 0.4, 8).translate([24, 0, H[6]]))
add_m(node, Manifold.sphere(3.2, 12).scale([1, 1, 0.8]).translate([24, 0, H[6] + 6.5]))
item("T7-FOUNTAIN", "Fountain and the white tree", "water", 7, (28, 0, H[6]), (18, 10, 9), 0, priority=1, node=node,
     notes="Fountain at x=32, tree at x=24. Highest outlet of the water supply: this sets the pressure the siphon must hold.")

# ================================================================= named places on tier 6
for i, (th, tang, radial, hgt) in enumerate(((-98, 32, 16, 12), (-112, 26, 14, 10), (-124.5, 22, 14, 9)), 1):
    node = landmark(f"T6-HEALING-{i}", "Houses of healing", "healing", 6)
    r = R[5] - WALL_T - 10
    polar_box(node, r, th, H[5], tang, radial, hgt)
    item(f"T6-HEALING-{i}", "Houses of healing", "healing", 6, (*polar(r, th), H[5]), (tang, radial, hgt), th + 90,
         priority=1 if i == 1 else 2, node=node, notes="Hospital wards near the south wall, opening on the garden.")
node = landmark("T6-HEALING-GARDEN", "Garden of the houses of healing", "gardens", 6)
add_m(node, (Manifold.cylinder(0.3, R[5] - WALL_T - 20, R[5] - WALL_T - 20, 96)
             - Manifold.cylinder(2, R[5] - WALL_T - 36, R[5] - WALL_T - 36, 96).translate([0, 0, -1]))
      .translate([0, 0, H[5]]) ^ m_polar_box(R[5] - 30, -112, H[5] - 1, 62, 40, 3))
item("T6-HEALING-GARDEN", "Garden of the houses of healing", "gardens", 6, (*polar(R[5] - 32, -112), H[5]), (62, 16, 0), -22,
     priority=2, node=node, notes="Lawn and trees with a view east. Herb beds for the healers.")
node = landmark("T6-STABLES", "Stables for the errand-riders", "hospitality", 6)
polar_box(node, R[5] - WALL_T - 9, 32, H[5], 30, 12, 8)
item("T6-STABLES", "Stables for the errand-riders", "hospitality", 6, (*polar(R[5] - WALL_T - 9, 32), H[5]), (30, 12, 8), 122,
     priority=3, node=node)

# ================================================================= tombs on the saddle
for i, x in enumerate(range(-300, -680, -36)):
    for s in (-1, 1):
        box("tombs", x, s * 26, SADDLE_Z, 16, 14, 9)
        if i % 3 == 0:
            add_m("tombs", Manifold.sphere(6.5, 16).translate([x, s * 26, SADDLE_Z + 8]))
box("tombs", -715, 0, SADDLE_Z, 44, 60, 16)
add_m("tombs", Manifold.sphere(13, 20).translate([-715, 0, SADDLE_Z + 14]))
item("TOMBS", "The silent street and the tombs", "tombs", 0, (-300, 0, SADDLE_Z), (380, 66, 9), 0, priority=3, node="tombs",
     end=(-680, 0, SADDLE_Z), notes="22 tomb houses either side of the street, y = +-26, every 36 m.")
item("TOMB-KINGS", "House of the kings", "tombs", 0, (-715, 0, SADDLE_Z), (44, 60, 16), 0, priority=3, node="tombs",
     notes="Domed hall at the end of the street.")
item("RAMP-TOMBS", "Road from the closed door down to the saddle", "ramp", 6, (-R[5] + 2, 0, H[5]), (117, 12, 26), 0, priority=3,
     node="ramps", end=(-265, 0, SADDLE_Z))

# ================================================================= houses on the six rings
def zone_of(level, th):
    if level == 1:
        if -40 <= th <= 40:
            return "shop"
        return "workshop" if (40 < th <= 110 or -110 <= th < -40) else "dwelling"
    if level == 2:
        return "workshop" if -120 <= th <= -20 else "dwelling"
    if level == 3:
        return "shop" if 55 <= th <= 95 else "dwelling"
    if level == 4:
        return "shop" if -100 <= th <= -60 else "dwelling"
    return "townhouse" if level == 5 else "official"

def in_plot(level, r0, r1, th, half_deg):
    for (lv, b, h, pa, pb) in PLOTS:
        if lv == level and abs(b - th) < h + half_deg + math.degrees(2.0 / max(r0, 1)) and pa < r1 + 1.5 and pb > r0 - 1.5:
            return True
    return False

house_stats = {}    # (level, zone) -> [count, floor area, capacity]
for level in range(1, 7):
    serial = 0
    for row in "ABC":
        r0, r1 = row_span(level, row)
        depth, rc = r1 - r0, (r0 + r1) / 2
        th = -180.0
        while th < 180.0:
            length = rng.uniform(9, 20)
            half_deg = math.degrees(length / 2 / rc)
            centre = th + half_deg
            if centre + half_deg > 180:
                break
            if not blocked(level, rc, centre, length / 2) and not in_plot(level, r0, r1, centre, half_deg):
                height = float(rng.choice([7, 8, 9, 10, 11, 12, 14, 16, 22], p=[.14, .16, .16, .14, .12, .1, .08, .06, .04]))
                zone = zone_of(level, centre)
                node = reg(f"T{level}_{ZONE_NODE[zone]}", tier_group(level), zone)
                polar_box(node, rc, centre, H[level - 1], length, depth, height)
                serial += 1
                floors = max(1, round(height / 3.3))
                area = length * depth * floors
                cap = int(area * LIVING_SHARE[zone] / M2_PER_PERSON[zone])
                st = house_stats.setdefault((level, zone), [0, 0.0, 0])
                st[0] += 1; st[1] += area; st[2] += cap
                item(f"T{level}-H-{serial:04d}", f"{zone.capitalize()} block", zone, level, (*polar(rc, centre), H[level - 1]),
                     (length, depth, height), centre + 90, priority=3, node=node, capacity=cap,
                     notes=f"Row {row}, {floors} floors, {area:.0f} m2 floor area.")
            th = centre + half_deg + math.degrees(rng.choice([0.0, 0.0, 1.5, 4.0]) / rc)

# ================================================================= the mountain behind
MC, MR, MH = np.array([-2300.0, 0.0]), 1750.0, 2300.0
NR, NS = 26, 72
def mountain_z(x, y, i_ring=None):
    a = math.atan2(y - MC[1], x - MC[0])
    back = (1 - math.cos(a)) / 2
    edge = MR * (1 + back * (0.25 + 0.08 * math.sin(4 * a)))
    t = math.hypot(x - MC[0], y - MC[1]) / edge
    if t >= 1:
        return GROUND_Z - 1
    i = t * NR if i_ring is None else i_ring
    return MH * (1 - t) ** 1.3 * (1 + 0.10 * math.sin(7 * a + i * 0.9) + 0.05 * math.sin(13 * a - i * 1.7)) + GROUND_Z - 1

mv, mf = [(MC[0], MC[1], MH)], []
for i in range(1, NR + 1):
    for jn in range(NS):
        a = 2 * math.pi * jn / NS
        back = (1 - math.cos(a)) / 2
        edge = MR * (1 + back * (0.25 + 0.08 * math.sin(4 * a)))
        t = i / NR
        z = MH * (1 - t) ** 1.3 * (1 + 0.10 * math.sin(7 * a + i * 0.9) + 0.05 * math.sin(13 * a - i * 1.7))
        mv.append((MC[0] + edge * t * math.cos(a), MC[1] + edge * t * math.sin(a), z + GROUND_Z - 1))
idx = lambda i, jn: 1 + (i - 1) * NS + (jn % NS)
for jn in range(NS):
    mf.append((0, idx(1, jn), idx(1, jn + 1)))
    for i in range(1, NR):
        mf += [(idx(i, jn), idx(i + 1, jn), idx(i + 1, jn + 1)), (idx(i, jn), idx(i + 1, jn + 1), idx(i, jn + 1))]
mv, mf = np.array(mv), np.array(mf)
high = mv[mf][:, :, 2].mean(axis=1) > 1350
add("snow", mv, mf[high])
add("mountain", mv, mf[~high])
item("MOUNTAIN", "The mountain", "terrain", 0, (MC[0], MC[1], 0), (2 * MR, 2 * MR, MH), 0, priority=3, node="mountain",
     notes="A rough cone here; the dressing (citadel.gd) breaks it into ridges, keeping this shape above the saddle.")

# ================================================================= water supply
# A waterfall on the mountain's east flank fills a basin at the head of the saddle. From there open
# channels run along the saddle's edges to the city and are carried round it on the tier walls. That
# water stands at the saddle's level, below tiers 6 and 7: those are served by a closed pipe (an
# inverted siphon) from a header tank higher up the mountain.
#
# Only the header tank and the pipe are blocks in the model. Everything with status "dressed" is built
# when the map loads, by maps/citadel_water.gd, which is where its measurements live: keep the two in step.
HEADER_Z = H[6] + 30.0
hx = -600.0
while mountain_z(hx, 50.0) < HEADER_Z and hx > -1500:
    hx -= 5.0
node = landmark("W-HEADER", "Spring intake and header tank", "water", "Water_supply")
box(node, hx, 50, mountain_z(hx, 50.0) - 4, 16, 12, 9)
item("W-HEADER", "Spring intake and header tank", "water", 0, (hx, 50, mountain_z(hx, 50.0)), (16, 12, 5), 0, priority=1, node=node,
     notes=f"For tiers 6 and 7 only. Must stand at least {HEADER_Z:.0f} m above the gate level, 30 m above the citadel fountain. "
           "The dressing (citadel_water.gd) builds it as a stone tank set into the slope, filled by a leat from the waterfall's stream.")
node = landmark("W-SIPHON", "Siphon main along the saddle", "water", "Water_supply")   # the node keeps its first name
box(node, (hx - R[5]) / 2, 50, SADDLE_Z, -R[5] - hx, 2.4, 1.8)
item("W-SIPHON", "Pressure main along the saddle", "water", 0, (hx, 50, SADDLE_Z), (-R[5] - hx, 2.4, 1.8), 0, priority=1, node=node,
     end=(-R[5], 50, SADDLE_Z), notes="Stone-cased pipe to tiers 6 and 7, about 90 m of head at its lowest point. It lies where the leat "
                                      "runs, so the dressing hides this block: the pipe is taken to be inside the leat's north bank.")
ucx, ucy = polar(row_span(6, "B")[0] + 5, 150)
item("W-RISER", "Riser from the siphon to the upper cistern and citadel", "water", 6, (-R[5], 50, SADDLE_Z), status="planned", priority=1,
     end=(ucx, ucy, H[5]), notes="Shaft inside the rock. One branch fills the upper cistern on tier 6, one continues up to the citadel.")
item("T7-CISTERN", "Citadel cistern (underground)", "water", 7, (10, 30, H[6] - 8), (20, 14, 6), 0, status="planned", priority=2,
     notes="Under the court north of the fountain.")

CANAL_Z = SADDLE_Z + 0.6                    # water level of the channels on the saddle
FACE_X = -760.0                             # where the mountain's face meets the saddle top
CHUTE_X = -327.0                            # where tier 3's wall meets the saddle
HIGH_R, LOW_R = 207.4, 332.7                # centre lines of the channels on the walls of tiers 5 and 3
HIGH_Z = H[4] + WALL_H + 0.55               # their water levels
LOW_Z = H[2] + WALL_H + 8.3
TERRACE_X = (-776.0, -478.0)                # farm terraces on the saddle's south face, outside the outer wall
TERRACE_N, TERRACE_RISE, TERRACE_TREAD = 25, 6.0, 7.0
GLASS_X = (-612.0, -478.0)                  # glasshouses on its north face
GLASS_N, GLASS_DEPTH, GLASS_VAULT = 4, 15.0, 22.0
dressed = dict(status="dressed", node="Waterworks (citadel_water.gd)")
item("W-FALL", "Waterfall on the mountain", "water", 0, (-1128, 0, 567), (370, 13, 415), 0, priority=1, end=(FACE_X, 0, SADDLE_Z), **dressed,
     notes="A stream from high on the east flank: down the steep upper face, a pool on the shelf at 300 m, then the last 150 m "
           "to the saddle. 4 m wide at the top, 13 m at the foot.")
item("W-BASIN", "Basin at the head of the saddle", "water", 0, (-752, 0, SADDLE_Z), (16, 26, 1), 0, priority=1, **dressed,
     notes="Behind the House of the Kings, under the waterfall. Channels leave it north and south, round the head of the saddle.")
item("W-CANAL", "Canal along the south edge of the saddle", "water", 0, (-748, -46, SADDLE_Z), (534, 8, 1), 0, priority=1,
     end=(-214, -46, SADDLE_Z), **dressed,
     notes=f"Open channel, 8 m wide and 0.6 m deep between stone banks, water at {CANAL_Z:.1f} m. Sluices on its south bank feed the "
           "terraces and the south aqueduct. Five slab bridges.")
item("W-LEAT", "Leat along the north edge of the saddle", "water", 0, (-748, 50, SADDLE_Z), (421, 3, 1), 0, priority=2,
     end=(CHUTE_X, 50, SADDLE_Z), **dressed,
     notes="Open channel 3 m wide. Feeds the glasshouses and the north aqueduct. The pressure main runs in its north bank.")
item("W-DIVIDE", "Dividing basin at the city end of the canal", "water", 0, (-205, -47, SADDLE_Z), (18, 14, 1), 0, priority=1, **dressed,
     notes="Where the canal ends. The high channel leaves from its south side.")
item("AQ-HIGH", "High channel on the wall of tier 5", "water", 5, (*polar(HIGH_R, -163.1), H[4] + WALL_H), (565, 2.6, 0.9), 0, priority=1,
     end=(*polar(HIGH_R, -8), H[4] + WALL_H), **dressed,
     notes=f"The canal's own level ({HIGH_Z:.1f} m), so it needs no arches: a trough 1.8 m wide on top of the wall, from the saddle "
           "round the south side to the keel. Sluice houses at bearings -140, -95, -82, -40 and -7, above the fountains of tiers 4 and 5 "
           "and the tier-4 cistern.")
for aq_id, aq_name, b0, b1, arches, towers in (("AQ-SOUTH", "South aqueduct on the wall of tier 3", -169.45, -2.4, 139, "-155, -118, -72, -35 and -2"),
                                               ("AQ-NORTH", "North aqueduct on the wall of tier 3", 169.45, 120.0, 41, "155 and 120")):
    item(aq_id, aq_name, "water", 3, (*polar(LOW_R, b0), H[2] + WALL_H), (rad(abs(b1 - b0)) * LOW_R, 2.2, 8.6), 0, priority=1,
         end=(*polar(LOW_R, b1), H[2] + WALL_H), **dressed,
         notes=f"{arches} arches of 5.2 m span standing on the wall, the channel 8 m above it (water at {LOW_Z:.1f} m). Water towers "
               f"at bearings {towers}, above the fountains of tiers 2 and 3."
               + (" Stops short of the north side, where the race lap climbs over the walls: the north-east of each tier still "
                  "depends on the planned mains." if aq_id == "AQ-NORTH" else " Runs to the keel."))
    side = -1 if b0 < 0 else 1
    item(f"W-CHUTE-{aq_id[3]}", f"Chute down the saddle's {'south' if side < 0 else 'north'} face", "water", 3,
         (CHUTE_X, side * SADDLE_HW, LOW_Z), (4.6, 1.4, SADDLE_Z - LOW_Z), 0, priority=2, end=(CHUTE_X, side * SADDLE_HW, SADDLE_Z), **dressed,
         notes=f"Water falls {CANAL_Z - LOW_Z:.0f} m down a stone rib into a tank at the head of the {'south' if side < 0 else 'north'} aqueduct.")
terrace_m2 = TERRACE_N * TERRACE_TREAD * (TERRACE_X[1] - TERRACE_X[0])
item("FARM-TERRACES", "Farm terraces on the saddle's south face", "gardens", 0, (sum(TERRACE_X) / 2, -SADDLE_HW - TERRACE_N * TERRACE_TREAD / 2, 0),
     (TERRACE_X[1] - TERRACE_X[0], TERRACE_N * TERRACE_TREAD, SADDLE_Z), 0, priority=1, **dressed,
     notes=f"Outside the outer wall, facing the sun: {TERRACE_N} terraces, each {TERRACE_RISE:.0f} m lower and {TERRACE_TREAD:.0f} m farther out than the one "
           f"above. Vegetables, salad and trained fruit trees, watered by three stepped rills from the canal. {terrace_m2 / 1e4:.1f} ha of beds as "
           "drawn, about 3 ha clear of the mountain's slope, which buries the west end. Needs stairs, a wall at the foot and a postern.")
item("FARM-LEDGES", "Planted ledges on the saddle's south face", "gardens", 3, (-333, -SADDLE_HW - 1.5, 0), (244, 3, SADDLE_Z), 0, priority=2, **dressed,
     notes="Inside the walls the face rises straight from each tier's floor. 44 ledges 3 m deep, every 8 m up, above tiers 1 to 4: "
           "about 0.6 ha of beds. Reached from the saddle by ladders and hoists, which are not modelled.")
item("GLASSHOUSES", "Glasshouses and mushroom vaults on the saddle's north face", "gardens", 0,
     (sum(GLASS_X) / 2, SADDLE_HW + GLASS_N * GLASS_DEPTH / 2, 0), (GLASS_X[1] - GLASS_X[0], GLASS_N * GLASS_DEPTH, 6 + GLASS_VAULT * (GLASS_N - 1) + 19), 0,
     priority=1, **dressed,
     notes=f"Outside the outer wall, in the saddle's shade: {GLASS_N} lean-to glasshouses, each {GLASS_X[1] - GLASS_X[0]:.0f} m long and {GLASS_DEPTH:.0f} m deep, "
           f"stepped up the face ({(GLASS_X[1] - GLASS_X[0]) * GLASS_DEPTH * GLASS_N / 1e4:.1f} ha under glass). Each stands on a stone vault "
           "{0:.0f} m high: cool, dark and damp, for mushrooms and for keeping roots. A chute from the leat waters them.".format(GLASS_VAULT))

# ================================================================= the plain, the out-wall and the river
G = 45000.0
NG = 64                                    # a grid rather than two giant triangles: kinder to physics engines
gxs = np.linspace(-G, G, NG + 1)
gv = np.array([(x, y, GROUND_Z) for y in gxs for x in gxs])
gf = []
for iy in range(NG):
    for ix in range(NG):
        a = iy * (NG + 1) + ix
        gf += [(a, a + 1, a + NG + 2), (a, a + NG + 2, a + NG + 1)]
add("ground", gv, gf)

LEAGUE = 4828.0
def out_wall_dist(phi_deg):
    """Distance of the out-wall from the city: one league to the south-east, four to the north-east."""
    return LEAGUE + 3 * LEAGUE * max(0.0, math.cos(rad(phi_deg - 45))) ** 3

def inside_wall(x, y, margin=0.0):
    phi = math.degrees(math.atan2(y, x))
    return abs(phi) <= 112 and math.hypot(x, y) < out_wall_dist(phi) - margin

def dense(pts, step=40.0):
    """Resample a polyline to roughly even spacing."""
    p = np.asarray(pts, float)
    seg = np.linalg.norm(np.diff(p, axis=0), axis=1)
    s = np.concatenate([[0], np.cumsum(seg)])
    t = np.linspace(0, s[-1], max(2, int(s[-1] / step) + 1))
    return np.stack([np.interp(t, s, p[:, 0]), np.interp(t, s, p[:, 1])], axis=1)

def dist_to(P, x, y):
    return float(np.min(np.hypot(P[:, 0] - x, P[:, 1] - y)))

# Gates in the out-wall, by bearing
OUT_GATES = {100: ("OG-NORTH", "North gate of the out-wall", "Road to the northern provinces. Guard house and toll."),
             45: ("FORTS", "Causeway forts", "Where the road to the river city leaves the townlands."),
             -46: ("OG-HARBOUR", "Harbour gate", "Opens on the quays. Everything landed at the harbour passes here."),
             -100: ("OG-SOUTH", "South gate of the out-wall", "Road to the southern vales. Guard house and toll.")}
wall_phis = np.arange(-118, 118.01, 1.0)
wall_pts = np.array([polar(out_wall_dist(p), p) for p in wall_phis])
for i in range(len(wall_pts) - 1):
    a, b = wall_pts[i].copy(), wall_pts[i + 1].copy()
    u = (b - a) / np.linalg.norm(b - a)
    a = a + u * 9 if int(round(wall_phis[i])) in OUT_GATES else a - u * 3
    b = b - u * 9 if int(round(wall_phis[i + 1])) in OUT_GATES else b + u * 3
    box("out_wall", (a[0] + b[0]) / 2, (a[1] + b[1]) / 2, GROUND_Z, float(np.linalg.norm(b - a)), 8, 12.3,
        math.degrees(math.atan2(u[1], u[0])))
gate_pos = {}
for i, p in enumerate(wall_phis):
    key = int(round(p))
    if key not in OUT_GATES:
        continue
    g = wall_pts[i]
    u = wall_pts[i + 1] - wall_pts[i - 1]
    u /= np.linalg.norm(u)
    big = key == 45
    for s in (-1, 1):
        c = g + s * u * (30 if big else 18)
        box("out_wall", c[0], c[1], GROUND_Z, 34 if big else 16, 34 if big else 16, 26 if big else 22,
            math.degrees(math.atan2(u[1], u[0])))
    gate_pos[key] = g
    gid, gname, gnotes = OUT_GATES[key]
    item(gid, gname, "gate", 0, (g[0], g[1], 0), (18, 8, 12), math.degrees(math.atan2(u[1], u[0])), priority=2, node="out_wall",
         notes="18 m opening between two towers. " + gnotes)
townland_ha = 0.5 * sum(out_wall_dist(p) ** 2 for p in wall_phis) * rad(1.0) / 1e4
# Both ends of the wall run back to the mountain's foot, so the townlands are closed on every side.
spurs = []
for end, side in ((wall_pts[-1], 1), (wall_pts[0], -1)):
    foot = np.array([MC[0], side * 1900.0])
    n_seg = int(np.linalg.norm(foot - end) / 180) + 1
    pts = [end + (foot - end) * k / n_seg for k in range(n_seg + 1)]
    for a, b in zip(pts[:-1], pts[1:]):
        box("out_wall", (a[0] + b[0]) / 2, (a[1] + b[1]) / 2, GROUND_Z, float(np.linalg.norm(b - a)) + 6, 8, 12.3,
            math.degrees(math.atan2(b[1] - a[1], b[0] - a[0])))
    spurs.append(np.array(pts))
wall_line = np.vstack([spurs[1][::-1], wall_pts, spurs[0]])
wall_km = float(np.sum(np.linalg.norm(np.diff(wall_line, axis=0), axis=1))) / 1000
item("OUT-WALL", "Out-wall of the townlands", "wall", 0, (*wall_pts[0], 0), (0, 8, 12), 0, priority=3, node="out_wall", end=(*wall_pts[-1], 0),
     notes=f"12 m high, {wall_km:.0f} km long from the mountain's foot round to the mountain's foot again, enclosing about {townland_ha / 100:.0f} km2. Needs patrol posts every few kilometres.")

river = smooth(np.array([(21, 42), (20.5, 26), (20, 14), (19, 6), (16, -1), (11, -4.5), (6.2, -5.2),
                         (3.75, -3.95), (2.9, -7.0), (2.5, -13), (0, -26), (-6, -42)]) * 1000.0, 14)
ribbon("water", river, 900, GROUND_Z + 0.15)
item("RIVER", "The great river", "terrain", 0, (*river[0], 0), (0, 900, 0), 0, priority=3, node="water", end=(*river[-1], 0))
ruins_c = np.array([20000.0, 14000.0])
for _ in range(46):
    p = ruins_c + rng.normal(0, 520, 2)
    box("ruins", p[0], p[1], GROUND_Z, rng.uniform(20, 60), rng.uniform(16, 40), rng.uniform(5, 26), rng.uniform(0, 90))
item("RIVER-CITY", "Ruined river city", "terrain", 0, (*ruins_c, 0), (2000, 2000, 26), 0, priority=3, node="ruins")
harbour = np.array([3420.0, -3620.0])
node = landmark("HARBOUR", "Harbour quays", "storage", "Outworks")
box(node, harbour[0], harbour[1], GROUND_Z, 420, 40, 2.0, 45)
for i in range(6):
    box(node, harbour[0] - 150 + i * 30, harbour[1] - 50 + i * 30, GROUND_Z, 34, 16, 8, 45)
item("HARBOUR", "Harbour quays", "storage", 0, (*harbour, 0), (420, 40, 8), 45, priority=2, node=node,
     notes="River port outside the harbour gate, one league from the city. Imports, timber and firewood land here.")

# ================================================================= roads and streams
gate_pt = (R[0] + 22, 0.0)
ROADS = {
    "ROAD-EAST": ("Causeway to the river city", [gate_pt, (2500, 1400), (7000, 6200), tuple(gate_pos[45]), tuple(ruins_c)], 14),
    "ROAD-HARBOUR": ("Harbour road", [gate_pt, (1200, -700), (2400, -2300), tuple(gate_pos[-46]), tuple(harbour + np.array([-40, 60]))], 10),
    "ROAD-NORTH": ("North road", [gate_pt, (900, 900), (300, 3600), tuple(gate_pos[100])], 10),
    "ROAD-SOUTH": ("South road", [(1200, -700), (900, -2000), (0, -3600), tuple(gate_pos[-100])], 10),
}
road_line = {}
for rid, (rname, pts, w) in ROADS.items():
    sm = smooth(pts, 10)
    ribbon("roads", sm, w, GROUND_Z + 0.2)
    road_line[rid] = dense(sm, 30.0)
    item(rid, rname, "road", 0, (*sm[0], 0), (0, w, 0), 0, priority=3, node="roads", end=(*sm[-1], 0),
         notes=f"{w} m wide, {float(np.sum(np.linalg.norm(np.diff(sm, axis=0), axis=1))) / 1000:.1f} km.")
ROAD_PTS = np.vstack(list(road_line.values()))

def nearest_road(x, y):
    """(road id, nearest point, unit tangent, road width, distance)."""
    best = None
    for rid, P in road_line.items():
        d = np.hypot(P[:, 0] - x, P[:, 1] - y)
        i = int(np.argmin(d))
        if best is None or d[i] < best[4]:
            t = P[min(i + 1, len(P) - 1)] - P[max(i - 1, 0)]
            best = (rid, P[i], t / np.linalg.norm(t), ROADS[rid][2], float(d[i]))
    return best

# Streams run from the mountain's foot across the townlands to the river.
RILLS = {
    "RILL-1": ("Far north stream", [(-700, 2200), (800, 5200), (5500, 10500), (12500, 14800), (20300, 18000)]),
    "RILL-2": ("North stream", [(-450, 1300), (1800, 2900), (7500, 4800), (13500, 6800), (19100, 7200)]),
    "RILL-3": ("Mill stream", [(-350, 800), (700, 1050), (2600, 900), (7000, 300), (12000, -2200), (13500, -2750)]),
    "RILL-4": ("South stream", [(-300, -800), (900, -1300), (2300, -1500), (4300, -2700), (6000, -4300), (7000, -5050)]),
    "RILL-5": ("Far south stream", [(-500, -1500), (-300, -3000), (600, -4400), (2000, -6500), (2820, -8200)]),
}
reg("flat_rills", "Townlands", "rill")
rill_line = {}
for rid, (rname, pts) in RILLS.items():
    sm = smooth(pts, 12)
    ribbon("flat_rills", sm, 7, GROUND_Z + 0.12)
    rill_line[rid] = dense(sm, 30.0)
    item(rid, rname, "stream", 0, (*sm[0], 0), (0, 7, 0), 0, priority=3, node="flat_rills", end=(*sm[-1], 0),
         notes="7 m wide, in a shallow valley of the shaped land. Needs fords and a mill race at each mill.")
RILL_PTS = np.vstack(list(rill_line.values()))

for rid, P in rill_line.items():                       # planned: bridges and culverts
    for road_id, Q in road_line.items():
        d = np.min(np.hypot(P[:, None, 0] - Q[None, :, 0], P[:, None, 1] - Q[None, :, 1]), axis=1)
        close = np.where(d < 22)[0]
        if len(close):
            i = int(close[np.argmin(d[close])])
            if inside_wall(P[i, 0], P[i, 1]):
                item(f"BRIDGE-{rid[-1]}-{road_id.split('-')[1]}", f"Bridge, {ROADS[road_id][0].lower()} over the {RILLS[rid][0].lower()}",
                     "bridge", 0, (P[i, 0], P[i, 1], 0), (14, 8, 4), 0, status="planned", priority=2,
                     notes="Stone arch, high enough to fly under.")
    out = [i for i in range(len(P)) if not inside_wall(P[i, 0], P[i, 1])]
    if out:
        i = out[0]
        item(f"CULVERT-{rid[-1]}", f"Culvert, {RILLS[rid][0].lower()} under the out-wall", "bridge", 0, (P[i, 0], P[i, 1], 0), (8, 8, 3), 0,
             status="planned", priority=3, notes="Barred water gate through the wall.")

# ================================================================= things close to the city wall
CLEAR_ZONE = 300.0                                     # nothing is built this close to the outer wall
item("CLEAR-ZONE", "Open ground around the wall", "square", 0, (R[0] + CLEAR_ZONE / 2, 0, 0), (CLEAR_ZONE, 0, 0), 0, priority=3,
     notes=f"No buildings or trees within {CLEAR_ZONE:.0f} m of the outer wall: grazing only, kept clear for defence.")
SITES = []                                             # (x, y, radius) kept free of fields and farmsteads

def site(id, name, kind, x, y, lx, ly, yaw, prio, notes, radius):
    node = landmark(id, name, kind, "Townlands")
    box(node, x, y, GROUND_Z, lx, ly, 0.36, yaw)
    SITES.append((x, y, radius))
    item(id, name, kind, 0, (x, y, 0), (lx, ly, 0), yaw, priority=prio, notes=notes, node=node)
    return node

def at(cx, cy, yaw, dx, dy):
    c, s = math.cos(rad(yaw)), math.sin(rad(yaw))
    return cx + dx * c - dy * s, cy + dx * s + dy * c

node = site("STOCKYARD", "Livestock market and slaughter yards", "square", 733, 296, 120, 80, 30, 2,
            "Animals are sold and killed outside the walls. Pens, a slaughterhouse and a hide store.", 110)
for k in range(6):
    box(node, *at(733, 296, 30, -50 + k * 20, 0), GROUND_Z, 0.6, 60, 1.6, 30)
box(node, *at(733, 296, 30, 0, 48), GROUND_Z, 34, 12, 6, 30)
node = site("FAIRGROUND", "Muster field and fairground", "square", 1300, 100, 300, 200, 0, 3,
            "Open field between the east and harbour roads: fairs, musters, and room for wagon trains to wait.", 200)
node = site("BURIAL", "Common burial ground", "tombs", 1050, 1750, 160, 110, 20, 3,
            "For the townsfolk: the tombs on the saddle are for rulers only. Walled, with a lych-gate on the north road side.", 120)
node = site("QUARRY", "Quarry, lime and brick kilns", "workshop", -760, 1010, 120, 70, 35, 2,
            "At the mountain's foot: building stone, lime for mortar, bricks and tiles. Smoke stays outside the walls.", 120)
for k in range(3):
    kx, ky = at(-760, 1010, 35, -30 + k * 30, 10)
    add_m(node, Manifold.cylinder(8, 4.5, 3.5, 12).translate([kx, ky, GROUND_Z]))
box(node, *at(-760, 1010, 35, 0, -20), GROUND_Z, 40, 10, 5, 35)

# ================================================================= villages
FEATURES = {   # label, kind, length, depth, height, status, notes
    "inn": ("Wayside inn", "hospitality", 20, 10, 8, "greybox", "Stabling and a yard for carts."),
    "smithy": ("Smithy", "workshop", 10, 8, 5, "greybox", "Shoes horses, mends ploughs."),
    "barn": ("Tithe barn", "storage", 28, 10, 9, "greybox", "Village grain store and threshing floor."),
    "customs": ("Customs house", "civic", 16, 10, 8, "greybox", "Tolls on goods landed at the quays."),
    "warehouse": ("Quay warehouse", "storage", 30, 12, 8, "greybox", "Goods waiting for carts to the city."),
    "shipyard": ("Shipwright's shed", "workshop", 34, 12, 9, "greybox", "Builds and mends river boats."),
    "press": ("Oil and cider press", "workshop", 14, 9, 6, "greybox", "Presses the fruit of the orchards around it."),
    "woodyard": ("Wood yard", "storage", 40, 30, 0, "planned", "Firewood and timber arrive here: none grows inside the out-wall."),
}
VILLAGES = [
    ("V1", "Northgate village", (-1150, 7050), 20, ["inn", "smithy", "barn", "woodyard"]),
    ("V2", "Crossways", (520, 2950), 16, ["inn", "smithy", "barn"]),
    ("V3", "Millbridge", (2250, 1230), 18, ["inn", "smithy", "barn"]),
    ("V4", "Midway", (7000, 6200), 16, ["inn", "barn"]),
    ("V5", "Causeway village", (13300, 13300), 18, ["inn", "smithy", "barn"]),
    ("V6", "Harbour village", (3200, -3300), 22, ["inn", "customs", "warehouse", "warehouse", "shipyard", "woodyard"]),
    ("V7", "Southgate village", (-700, -4500), 16, ["inn", "smithy", "barn"]),
    ("V8", "Orchard village", (850, -2150), 14, ["barn", "press"]),
    ("V9", "Eastfield", (9300, -700), 12, ["barn", "smithy"]),
    ("V10", "Northfield", (6000, 10900), 12, ["barn"]),
    ("V11", "Rillside", (11000, 5950), 12, ["barn", "smithy"]),
]
reg("village_houses", "Townlands", "rural")
village_at = {}
rural_pop = 0
for (vid, vname, centre, n, feats) in VILLAGES:
    rid, p, tan, width, d = nearest_road(*centre)
    on_road = d < 400
    c = np.array(p if on_road else centre, float)
    ang = math.degrees(math.atan2(tan[1], tan[0])) if on_road else float(rng.uniform(0, 180))
    if not on_road:                                    # off the roads: line the village up beside the nearest stream
        dd = np.hypot(RILL_PTS[:, 0] - c[0], RILL_PTS[:, 1] - c[1])
        k = int(np.argmin(dd))
        if dd[k] < 150 and 0 < k < len(RILL_PTS) - 1:
            rt = RILL_PTS[k + 1] - RILL_PTS[k - 1]
            rt /= np.linalg.norm(rt)
            ang = math.degrees(math.atan2(rt[1], rt[0]))
            c = RILL_PTS[k] + np.array([-rt[1], rt[0]]) * 45.0
    u = np.array([math.cos(rad(ang)), math.sin(rad(ang))])
    v = np.array([-u[1], u[0]])
    half_w = width / 2 if on_road else 3.0
    L = (n / 2) * 17.0
    for k in range(n):
        side = 1 if k % 2 == 0 else -1
        along = -L / 2 + (k // 2 + 0.5) * 17.0 + rng.uniform(-2, 2)
        lx, ly, lz = rng.uniform(9, 14), rng.uniform(6, 8), rng.uniform(4.5, 7)
        pos = c + u * along + v * side * (half_w + 5 + ly / 2 + rng.uniform(0, 4))
        box("village_houses", pos[0], pos[1], GROUND_Z, lx, ly, lz, ang)
        item(f"{vid}-H-{k + 1:02d}", f"Village house, {vname}", "rural", 0, (pos[0], pos[1], 0), (lx, ly, lz), ang, priority=3,
             node="village_houses", capacity=5)
    slots = [(-L / 2 - 24, 1), (L / 2 + 24, 1), (-L / 2 - 24, -1), (L / 2 + 24, -1), (-L / 2 - 60, 1), (L / 2 + 60, -1)]
    seen = {}
    for feat, (along, side) in zip(feats, slots):
        label, kind, lx, ly, lz, status, notes = FEATURES[feat]
        seen[feat] = seen.get(feat, 0) + 1
        fid = f"{vid}-{feat.upper()}" + (f"-{seen[feat]}" if feats.count(feat) > 1 else "")
        pos = c + u * along + v * side * (half_w + 6 + ly / 2)
        if status == "planned":
            item(fid, f"{label}, {vname}", kind, 0, (pos[0], pos[1], 0), (lx, ly, lz), ang, status="planned", priority=3, notes=notes)
        else:
            fnode = landmark(fid, f"{label} ({vname})", kind, "Townlands")
            box(fnode, pos[0], pos[1], GROUND_Z, lx, ly, lz, ang)
            item(fid, f"{label}, {vname}", kind, 0, (pos[0], pos[1], 0), (lx, ly, lz), ang, priority=3, notes=notes, node=fnode)
    if not on_road:                                    # a cart track to the nearest road
        ribbon("roads", dense([tuple(c), tuple(p)], 60.0), 5, GROUND_Z + 0.2)
        item(f"TRACK-{vid}", f"Cart track from {vname} to the {ROADS[rid][0].lower()}", "road", 0, (c[0], c[1], 0), (0, 5, 0), 0, priority=3,
             node="roads", end=(p[0], p[1], 0), notes=f"{d / 1000:.1f} km.")
    village_at[vid] = (c, ang, L)
    rural_pop += n * 5
    item(vid, vname, "village", 0, (c[0], c[1], 0), (L + 130, 60, 0), ang, priority=2, capacity=n * 5, node="village_houses",
         notes=f"{n} houses along the {'road' if on_road else 'lane'}, plus " + ", ".join(FEATURES[f][0].lower() for f in feats)
               + ". Needs a well, a green and garden plots behind the houses.")
VILLAGE_PTS = np.array([c for (c, a, l) in village_at.values()])

# ================================================================= watermills and the tannery
mill_no = 0
MILL_PTS = []
for rid, P in rill_line.items():
    s = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(P, axis=0), axis=1))])
    target = 1200.0
    while mill_no < 12:
        i = int(np.searchsorted(s, target))
        if i >= len(P) - 1 or not inside_wall(P[i, 0], P[i, 1], 300):
            break
        if math.hypot(P[i, 0], P[i, 1]) > R[0] + CLEAR_ZONE and dist_to(ROAD_PTS, P[i, 0], P[i, 1]) > 30:
            t = P[i + 1] - P[i - 1]
            t /= np.linalg.norm(t)
            nrm = np.array([-t[1], t[0]])
            ang = math.degrees(math.atan2(t[1], t[0]))
            mill_no += 1
            mnode = landmark(f"MILL-{mill_no:02d}", "Watermill", "workshop", "Townlands")
            mp = P[i] + nrm * 10.5
            box(mnode, mp[0], mp[1], GROUND_Z, 12, 8, 7, ang)
            wp = P[i] + nrm * 5.2
            box(mnode, wp[0], wp[1], GROUND_Z, 5, 1.0, 5.2, ang)
            MILL_PTS.append(P[i])
            item(f"MILL-{mill_no:02d}", f"Watermill on the {RILLS[rid][0].lower()}", "workshop", 0, (mp[0], mp[1], 0), (12, 8, 7), ang,
                 priority=2, node=mnode, capacity=5, notes="Grinds grain for the city. Needs a wheel, a mill race and a pond.")
        target += 2800.0
rural_pop += mill_no * 5
P = rill_line["RILL-3"]
s = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(P, axis=0), axis=1))])
i = int(np.searchsorted(s, 5200.0))
t = P[i + 1] - P[i - 1]
t /= np.linalg.norm(t)
ang = math.degrees(math.atan2(t[1], t[0]))
tnode = landmark("TANNERY", "Tanneries and dye works", "workshop", "Townlands")
for k, (dx, dy, lx, ly, lz) in enumerate(((0, 14, 30, 10, 6), (36, 16, 22, 12, 7), (-34, 15, 20, 9, 5))):
    box(tnode, *at(P[i, 0], P[i, 1], ang, dx, dy), GROUND_Z, lx, ly, lz, ang)
SITES.append((P[i, 0], P[i, 1], 120))
item("TANNERY", "Tanneries and dye works", "workshop", 0, (*at(P[i, 0], P[i, 1], ang, 0, 15.5), 0), (100, 22, 7), ang, priority=3, node=tnode, capacity=30,
     notes="Downstream of the city and the mills, where the smell and the waste water do no harm.")
rural_pop += 30

# ================================================================= farmsteads
reg("farmsteads", "Townlands", "farms")
FARM_PTS = []
tries = 0
while len(FARM_PTS) < 110 and tries < 40000:
    tries += 1
    phi = rng.uniform(-110, 110)
    r = out_wall_dist(phi) * math.sqrt(rng.uniform(0.01, 0.95))
    x, y = polar(r, phi)
    if r < R[0] + CLEAR_ZONE + 60 or not inside_wall(x, y, 250) or mountain_z(x, y) > 0:
        continue
    if dist_to(ROAD_PTS, x, y) < 60 or dist_to(RILL_PTS, x, y) < 45:
        continue
    if np.min(np.hypot(VILLAGE_PTS[:, 0] - x, VILLAGE_PTS[:, 1] - y)) < 450:
        continue
    if any(math.hypot(x - sx, y - sy) < sr + 150 for (sx, sy, sr) in SITES):
        continue
    if any(math.hypot(x - fx, y - fy) < 650 for (fx, fy) in FARM_PTS):
        continue
    if math.hypot(x - 2200, y + 500) < 200:            # keep the townlands spawn point clear
        continue
    rid, p, tan, width, d = nearest_road(x, y)
    yaw = math.degrees(math.atan2(tan[1], tan[0]))
    box("farmsteads", *at(x, y, yaw, 0, 0), GROUND_Z, 13, 7, 6, yaw)                 # house
    box("farmsteads", *at(x, y, yaw, 6, 22), GROUND_Z, 9, 18, 7, yaw)                # barn
    box("farmsteads", *at(x, y, yaw, -20, 12), GROUND_Z, 12, 6, 4.5, yaw)            # byre
    oast = rng.uniform() < 0.4
    if oast:
        box("farmsteads", *at(x, y, yaw, -16, -12), GROUND_Z, 5, 5, 9, yaw)          # oast
    for (dx, dy, lx, ly) in ((24, -14, 16, 0.6), (24, 2, 16, 0.6), (16, -6, 0.6, 16), (32, -6, 0.6, 16)):   # sheepfold
        box("farmsteads", *at(x, y, yaw, dx, dy), GROUND_Z, lx, ly, 1.5, yaw)
    FARM_PTS.append((x, y))
    item(f"F-{len(FARM_PTS):03d}", "Farmstead", "farm", 0, (x, y, 0), (60, 50, 9 if oast else 7), yaw, priority=3, node="farmsteads",
         capacity=8, notes="House, barn, byre and sheepfold" + (", with an oast" if oast else "") + f". {d:.0f} m from the {ROADS[rid][0].lower()}.")
rural_pop += len(FARM_PTS) * 8
SETTLE_PTS = np.vstack([VILLAGE_PTS, np.array(FARM_PTS)])

# ================================================================= fields
# A patchwork of plots laid out in rings around the city. Arable land follows a three-field
# rotation: winter grain, spring crops, fallow.
LAND_USE = {"grain": "Winter grain", "spring": "Spring crops", "fallow": "Fallow", "pasture": "Pasture and water meadow",
            "garden": "Market gardens", "orchard": "Orchards"}
for k in LAND_USE:
    reg(f"flat_{k}", "Townlands", k)
reg("orchard_trees", "Townlands", "trees")
field_ha = {k: 0.0 for k in LAND_USE}
tree_count = 0

def pyramid(node, x, y, half, height):
    V = [(x - half, y - half, GROUND_Z), (x + half, y - half, GROUND_Z), (x + half, y + half, GROUND_Z),
         (x - half, y + half, GROUND_Z), (x, y, GROUND_Z + height)]
    add(node, V, [(0, 1, 4), (1, 2, 4), (2, 3, 4), (3, 0, 4)])

r0 = R[0] + 80.0
DR, ARC, GAP = 320.0, 340.0, 7.0
while r0 < 19400:
    rc = r0 + DR / 2
    n_arc = max(1, int(rad(224.0) * rc / ARC))
    for j in range(n_arc):
        p0, p1 = -112 + 224.0 * j / n_arc, -112 + 224.0 * (j + 1) / n_arc
        pc = (p0 + p1) / 2
        x, y = polar(rc, pc)
        if r0 + DR > out_wall_dist(pc) - 120 or mountain_z(x, y) > 0 or mountain_z(*polar(r0, pc)) > 0:
            continue
        if any(math.hypot(x - sx, y - sy) < sr + 120 for (sx, sy, sr) in SITES):
            continue
        d_rill = dist_to(RILL_PTS, x, y)
        d_set = float(np.min(np.hypot(SETTLE_PTS[:, 0] - x, SETTLE_PTS[:, 1] - y)))
        if rc < R[0] + CLEAR_ZONE:
            choice = {"pasture": 1.0}
        elif rc < 1700:
            choice = {"garden": .45, "orchard": .25, "pasture": .20, "grain": .10}
        elif d_rill < 200:
            choice = {"pasture": .70, "garden": .10, "grain": .10, "spring": .10}
        elif d_set < 300:
            choice = {"orchard": .30, "garden": .15, "pasture": .15, "grain": .15, "spring": .15, "fallow": .10}
        else:
            choice = {"grain": .29, "spring": .29, "fallow": .27, "pasture": .13, "orchard": .02}
        use = str(rng.choice(list(choice), p=list(choice.values())))
        da = math.degrees(GAP / rc)
        quad = [(*polar(r0 + GAP, p0 + da), GROUND_Z + 0.05), (*polar(r0 + DR - GAP, p0 + da), GROUND_Z + 0.05),
                (*polar(r0 + DR - GAP, p1 - da), GROUND_Z + 0.05), (*polar(r0 + GAP, p1 - da), GROUND_Z + 0.05)]
        add(f"flat_{use}", quad, [(0, 1, 2), (0, 2, 3)])
        field_ha[use] += (DR - 2 * GAP) * (rad(p1 - p0) * rc - 2 * GAP) / 1e4
        if use == "orchard" and (rc < 5000 or float(np.min(np.hypot(VILLAGE_PTS[:, 0] - x, VILLAGE_PTS[:, 1] - y))) < 900):
            for a in range(4):
                for b in range(4):
                    tx, ty = polar(r0 + 50 + a * (DR - 100) / 3, p0 + (p1 - p0) * (0.18 + 0.64 * b / 3))
                    if dist_to(ROAD_PTS, tx, ty) > 18 and dist_to(RILL_PTS, tx, ty) > 10:
                        pyramid("orchard_trees", tx, ty, 3.4, 8.0)
                        tree_count += 1
    r0 += DR
for k, label in LAND_USE.items():
    item(f"LAND-{k.upper()}", label, "land", 0, (3000, 0, 0), (0, 0, 0), 0, priority=3, node=f"flat_{k}",
         notes=f"{field_ha[k]:,.0f} ha in plots of about 10 ha. Needs hedges, crops and field barns."
               + (f" {tree_count:,} placeholder trees near the city and villages." if k == "orchard" else ""))

# ================================================================= planned items (no geometry yet)
population = sum(v[2] for v in house_stats.values())
tier_pop = {lv: sum(v[2] for (l, z), v in house_stats.items() if l == lv) for lv in range(1, 7)}
for lv in range(1, 6):
    key = next(((l, b) for (l, b) in square_of if l == lv), None)
    b = key[1]
    vol = tier_pop[lv] * SIEGE_L_PER_DAY * SIEGE_DAYS / 1000.0
    item(f"T{lv}-CISTERN", f"Tier-{lv} cistern (under the square)", "water", lv, (*polar(square_of[key], b), H[lv - 1] - 7), (0, 0, 6),
         b + 90, status="planned", priority=1,
         notes=f"About {vol:,.0f} m3: {SIEGE_DAYS} days at {SIEGE_L_PER_DAY:.0f} litres a head for the {tier_pop[lv]:,} people of this tier. Fills from the tier above.")
for lv in range(6, 1, -1):
    (rl, a0, a1) = next(r for r in ramps if r[0] == lv - 1)
    item(f"W-MAIN-{lv}-{lv - 1}", f"Water main from tier {lv} down to tier {lv - 1}", "water", lv, (*polar(R[lv - 1] + 2, a1), H[lv - 1]),
         status="planned", priority=2, end=(*polar(R[lv - 1] + 2, a0), H[lv - 2]),
         notes="Covered channel under the ramp, overflow from the upper cistern to the lower.")
for nm, b in (("N", 90), ("S", -90)):
    item(f"DRAIN-{nm}", f"Storm drain outfall ({'north' if b > 0 else 'south'})", "civic", 1, (*polar(R[0], b), 0), status="planned",
         priority=2, notes="Street drains of every tier fall to tier 1 and leave under the outer wall here, to a ditch on the plain.")
for lv, b in ((1, 100), (2, -140), (3, 140), (4, -140), (5, 140)):
    item(f"STAIR-{lv}-{lv + 1}", f"Foot stair from tier {lv} to tier {lv + 1}", "stair", lv, (*polar(R[lv] + 3, b), H[lv - 1]), (4, 40, STEP),
         b + 90, status="planned", priority=3, end=(*polar(R[lv] - 2, b), H[lv]),
         notes="Optional and not in the book: a second way up on foot, away from the single road. Narrow, with a postern door.")
item("HOIST", "Goods hoist on the keel", "storage", 2, (R[2] + 28, -keel_hw(R[2] + 28) - 4, H[1]), (6, 6, STEP), 0, status="planned",
     priority=3, notes="Optional and not in the book: treadwheel cranes at the keel tunnels, lifting stores tier to tier beside the steep ramps.")
item("GATE-COURT", "Court behind the main gate", "square", 1, (R[0] - WALL1_T - 22, 0, 0), (44, 90, 0), 0, priority=2, node="paving",
     notes="Open paved court between the gate and the foot of the keel. Kept clear for traffic and for defence.")
for lv, nm in ((1, "Lampwrights' street and main street"), (2, "Main street"), (3, "Main street"), (4, "Main street"),
               (5, "Main street"), (6, "Main street")):
    r0 = row_span(lv, "A")[1]
    item(f"T{lv}-STREET", f"{nm}, tier {lv}", "road", lv, (0, r0 + 5, H[lv - 1]), (0, 10, 0), 0, priority=3,
         notes=f"10 m wide ring street between rows A and B, radius {r0:.0f} to {r0 + 10:.0f} m. A 6 m back lane runs between rows B and C.")

# ================================================================= spawn points
mid = lambda lv: row_span(lv, "A")[1] + 5.0
SPAWNS = [
    ("Spawn_1_MainGate", (R[0] + 50, 0, GROUND_Z + 0.3), (0, 0, 60)),
    ("Spawn_2_KeelTip", (KEEL_TIP - 70, 0, H[6] + 0.3), (2000, 0, 0)),
    ("Spawn_3_FountainCourt", (44, 0, H[6] + 0.3), (-15, 0, H[6] + 120)),
    ("Spawn_4_Level3Street", (0, -mid(3), H[2] + 0.3), (200, -mid(3) + 40, H[2])),
    ("Spawn_5_Tombs", (-285, 0, SADDLE_Z + 0.3), (-700, 0, SADDLE_Z + 10)),
    ("Spawn_6_Townlands", (2200, -500, GROUND_Z + 0.3), (0, 0, 150)),
    ("Spawn_7_Millbridge", (*village_at["V3"][0], GROUND_Z + 0.3), (*(village_at["V3"][0] + np.array([-300.0, -160.0])), 30)),
    ("Spawn_8_Harbour", (harbour[0] + 60, harbour[1] + 60, GROUND_Z + 2.3), (0, 0, 200)),
]
for name, pos, look in SPAWNS:
    item(name, "Drone spawn point", "spawn", 0, pos, status="greybox", priority=3, node=name)

# ================================================================= export the model
def gl(v):
    """Modelling frame -> glTF / Godot frame."""
    v = np.asarray(v, float)
    return np.stack([v[..., 0], v[..., 2], -v[..., 1]], axis=-1)

scene = trimesh.Scene()
base = scene.graph.base_frame
for g in GROUPS:
    scene.graph.update(frame_to=g, frame_from=base, matrix=np.eye(4))
stats = {}
for node, info in NODES.items():
    if not info["chunks"]:
        continue
    Vs, Fs, off = [], [], 0
    for V, F in info["chunks"]:
        Vs.append(V); Fs.append(F + off); off += len(V)
    V, F = gl(np.vstack(Vs)), np.vstack(Fs)
    tri = V[F]
    nrm = np.cross(tri[:, 1] - tri[:, 0], tri[:, 2] - tri[:, 0])
    ln = np.linalg.norm(nrm, axis=1)
    keep = ln > 1e-9
    tri, nrm = tri[keep], nrm[keep] / ln[keep][:, None]
    mesh = trimesh.Trimesh(vertices=tri.reshape(-1, 3), faces=np.arange(len(tri) * 3).reshape(-1, 3),
                           vertex_normals=np.repeat(nrm, 3, axis=0), process=False)
    mesh.visual = trimesh.visual.TextureVisuals(material=trimesh.visual.material.PBRMaterial(
        name=info["color"], baseColorFactor=[*COLORS[info["color"]], 1.0], metallicFactor=0.0, roughnessFactor=0.9))
    scene.add_geometry(mesh, node_name=node, geom_name=node, parent_node_name=info["group"])
    stats[node] = int(len(tri))

for name, pos, look in SPAWNS:
    p, l = gl(pos), gl(look)
    d = l - p
    M = trimesh.transformations.rotation_matrix(math.atan2(-d[0], -d[2]), [0, 1, 0])
    M[:3, 3] = p
    scene.graph.update(frame_to=name, frame_from="Spawns", matrix=M)

for it in ITEMS:                          # planned items become empty nodes, so they show up in the scene tree
    if it["status"] == "planned":
        M = np.eye(4)
        M[:3, 3] = gl(it["pos"])
        parent = tier_group(it["tier"]) if 1 <= it["tier"] <= 7 else "Outworks"
        if it["kind"] == "water" and it["id"].startswith("W-"):
            parent = "Water_supply"
        it["node"] = f"TODO {it['id']} - {it['name']}"
        scene.graph.update(frame_to=it["node"], frame_from=parent, matrix=M)

scene.export(OUT, include_normals=True)

# ================================================================= design documents
def bearing_radius(pos):
    return math.degrees(math.atan2(pos[1], pos[0])), math.hypot(pos[0], pos[1])

def rows_for(it):
    p = gl(it["pos"])
    b, r = bearing_radius(it["pos"])
    row = dict(id=it["id"], name=it["name"], kind=it["kind"], tier=it["tier"], status=it["status"], priority=it["priority"],
               x=round(float(p[0]), 1), y=round(float(p[1]), 1), z=round(float(p[2]), 1),
               rot_y_deg=round((it["yaw"] + 180) % 360 - 180, 1),
               size_x=round(it["size"][0], 1), size_y=round(it["size"][2], 1), size_z=round(it["size"][1], 1),
               bearing_deg=round(b, 1), radius_m=round(r, 1), capacity=it["capacity"],
               end_x="", end_y="", end_z="", node=it["node"], notes=it["notes"])
    if it["end"] is not None:
        e = gl(it["end"])
        row.update(end_x=round(float(e[0]), 1), end_y=round(float(e[1]), 1), end_z=round(float(e[2]), 1))
    return row

ROWS = [rows_for(it) for it in ITEMS]
facilities = [r for r in ROWS if r["kind"] not in M2_PER_PERSON and r["kind"] not in ("spawn", "rural")]
brief_rows = [r for r in facilities if r["kind"] != "farm"]

# ---- supply figures
stores = [it for it in ITEMS if it["kind"] == "storage" and it["status"] == "greybox" and it["id"] not in ("HARBOUR", "T1-WAREHOUSE")]
store_m3 = sum(it["size"][0] * it["size"][1] * GRAIN_FLOOR_SHARE * GRAIN_DEPTH_M * max(1, int(it["size"][2] / STORE_FLOOR_M))
               for it in stores)
store_t = store_m3 * GRAIN_T_PER_M3
total_pop = population + rural_pop
grain_year = total_pop * GRAIN_T_PER_YEAR
water_day = population * WATER_L_PER_DAY / 1000.0
siege_m3 = population * SIEGE_L_PER_DAY * SIEGE_DAYS / 1000.0
farmed_ha = sum(field_ha.values())
grain_made = (field_ha["grain"] + field_ha["spring"]) * GRAIN_YIELD_T_PER_HA
workers_needed = sum(field_ha[k] * WORKERS_PER_HA[k] for k in field_ha)
rural_workers = rural_pop * WORKING_SHARE
from_city = max(0.0, workers_needed - rural_workers)
mill_t = mill_no * MILL_T_PER_DAY * MILL_DAYS
firewood_t = total_pop * FIREWOOD_T_PER_PERSON
route = 0.0
for lv in range(1, 7):
    r_mid = row_span(lv, "A")[1] + 5
    own = 0.0 if lv == 1 else abs(GATE[lv - 1])
    nxt = abs(GATE[lv]) if lv <= 5 else 0.0
    route += rad(own + nxt) * r_mid
route += CIT_RUN / math.cos(rad(30)) + 60
gaps = {}
for lv in range(1, 7):
    bs = sorted(f[1] for f in FOUNTAINS if f[0] == lv)
    r_mid = row_span(lv, "A")[1] + 5
    arcs = [bs[i + 1] - bs[i] for i in range(len(bs) - 1)]
    gaps[lv] = max(arcs) * math.pi / 180 * r_mid / 2 if arcs else 0

if DESIGN:
    os.makedirs(DESIGN, exist_ok=True)
    cols = ["id", "name", "kind", "tier", "status", "priority", "x", "y", "z", "rot_y_deg", "size_x", "size_y", "size_z",
            "bearing_deg", "radius_m", "capacity", "end_x", "end_y", "end_z", "node", "notes"]
    for fname, rows in (("items.csv", ROWS), ("facilities.csv", facilities)):
        with open(os.path.join(DESIGN, fname), "w", newline="") as fh:
            w = csv.DictWriter(fh, fieldnames=cols)
            w.writeheader()
            w.writerows(rows)

    def table(rows, columns):
        out = ["| " + " | ".join(h for h, _ in columns) + " |", "|" + "---|" * len(columns)]
        for r in rows:
            out.append("| " + " | ".join(str(f(r)) for _, f in columns) + " |")
        return "\n".join(out)

    pos = lambda r: f"{r['x']:.0f}, {r['y']:.0f}, {r['z']:.0f}"
    size = lambda r: "-" if not (r["size_x"] or r["size_z"]) else f"{r['size_x']:.0f} x {r['size_z']:.0f} x {r['size_y']:.0f}"
    fac_cols = [("ID", lambda r: r["id"]), ("What", lambda r: r["name"]), ("Kind", lambda r: r["kind"]),
                ("Status", lambda r: r["status"]), ("Priority", lambda r: r["priority"]),
                ("Position x, y, z", pos), ("Size l x d x h", size), ("Bearing", lambda r: f"{r['bearing_deg']:.0f}"),
                ("Notes", lambda r: r["notes"])]
    md = []
    md.append("# Citadel design brief\n")
    md.append("Generated by `tools/build_citadel.py`. Do not edit by hand: change the generator and run it again, "
              "so this brief, the item list and the model stay in step.\n")
    md.append("## How to find and replace things\n")
    md.append("- **`items.csv`** lists every block in the model, one row each: " + f"{len(ROWS):,} rows. "
              "**`facilities.csv`** is the same list without the ordinary house blocks: " + f"{len(facilities)} rows.\n"
              "- **Coordinates** are in the Godot frame, in metres: X = east, Y = up, Z = south. The origin is the centre of the "
              "city at the level of the main gate.\n"
              "- **Position** is the centre of the footprint at floor level. **Size** is length (along the street), depth, height. "
              "**`rot_y_deg`** is the rotation about Y that lines local X up with the street.\n"
              "- **To replace a block with a real building:** instance your scene at `x, y, z`, set `rotation_degrees.y` to "
              "`rot_y_deg`, fit it to `size_x` by `size_z`, then delete or hide the block. Named facilities are nodes of their own "
              "in the model (the `node` column); ordinary houses are merged per tier and zone, so hide the whole group once a tier is done.\n"
              "- **`bearing_deg`** and **`radius_m`** give the same place the way the city is laid out: bearing from east, positive "
              "to the north, and distance from the centre.\n"
              "- **Status** is `greybox` (a placeholder block exists), `planned` (nothing built yet; the model has an empty node "
              "named `TODO ...` at the spot) or `dressed` (not in the model: built when the map loads, by `maps/citadel_water.gd`).\n"
              "- **Heights outside the walls**: the model and these lists put everything on the plain at y = 0. In the map the land has "
              "a shape, and each thing stands that much higher or lower: add `land_height(x, z) + 0.3` (see `maps/citadel.gd`).\n"
              "- **Priority** 1 = landmarks and things the city cannot work without, 2 = facilities that shape a street, 3 = fill.\n"
              "- **Tier** 1 to 7 is inside the city; tier 0 is everything else: the keel, the saddle, the townlands and beyond.\n")
    md.append("## Model structure\n")
    md.append(table([dict(g=g, n=", ".join(sorted(n for n, i in NODES.items() if i["group"] == g and " - " not in n)) or "-",
                          c=sum(1 for n, i in NODES.items() if i["group"] == g and " - " in n)) for g in GROUPS if g != "Spawns"],
                    [("Group node", lambda r: r["g"]), ("Shared meshes", lambda r: r["n"]), ("Named facility nodes", lambda r: r["c"])]))
    md.append("\nSpawn points are empty nodes under `Spawns`.\n")
    md.append("The model is not all of the map. When the map loads, `maps/citadel.gd` dresses these blocks, `maps/citadel_land.gd` "
              "replaces the flat `ground` with shaped land and moves what stands on the plain onto it, and `maps/citadel_water.gd` "
              "adds the water works and the saddle's farms under a node named `Waterworks`.\n")
    md.append("## The tiers\n")
    trs = []
    for lv in range(1, 8):
        trs.append(dict(t=lv, h=H[lv - 1], r=R[lv - 1], g="east, 0" if lv == 1 else (f"{GATE[lv - 1]:.0f}" if lv <= 6 else "tunnel from tier 6"),
                        role={1: "Gate, markets, granaries, inns, noisy crafts", 2: "Workshops, craft market, baths",
                              3: "Housing, market, school", 4: "Housing, armoury, assembly hall",
                              5: "Town houses, archives, treasury", 6: "Houses of healing, guests, officers, upper cistern",
                              7: "Citadel: tower, hall, fountain court"}[lv],
                        n=sum(v[0] for (l, z), v in house_stats.items() if l == lv), p=tier_pop.get(lv, 0)))
    md.append(table(trs, [("Tier", lambda r: r["t"]), ("Floor height m", lambda r: f"{r['h']:.1f}"), ("Outer radius m", lambda r: f"{r['r']:.0f}"),
                          ("Gate bearing", lambda r: r["g"]), ("Role", lambda r: r["role"]), ("House blocks", lambda r: r["n"]),
                          ("Housing capacity", lambda r: f"{r['p']:,}")]))
    md.append("\nEach tier has three rows of buildings: **A** against the inner side (14 to 24 m from the cliff), **B** in the middle, "
              "**C** against the tier's own wall. The 10 m main street runs between A and B, a 6 m back lane between B and C, "
              "and the ramp to the next gate climbs along the cliff inside row A.\n")
    md.append("### Zones\n")
    md.append(table([dict(lv=l, z=z, c=v[0], a=v[1], p=v[2]) for (l, z), v in sorted(house_stats.items())],
                    [("Tier", lambda r: r["lv"]), ("Zone", lambda r: r["z"]), ("Blocks", lambda r: r["c"]),
                     ("Floor area m2", lambda r: f"{r['a']:,.0f}"), ("Capacity", lambda r: f"{r['p']:,}")]))
    md.append("\nZones follow bearing: on tier 1 shops lie within 40 degrees of the gate and workshops beyond them to 110 degrees on both "
              "sides; tier 2 has workshops on the south side; tiers 3 and 4 have a few shops around their squares.\n")
    md.append("## Does it work as a city?\n")
    md.append("These are planning estimates from the assumptions at the top of the generator, not facts from the book.\n")
    md.append(table([
        dict(a="Housing", b=f"{sum(v[0] for v in house_stats.values()):,} blocks, room for about {population:,} people",
             c="Enough for a city of this footprint. The book's city is half empty, so about half that would be in use."),
        dict(a="Water, daily", b=f"{water_day:,.0f} m3 a day at {WATER_L_PER_DAY:.0f} litres a head ({water_day * 1000 / 86400:.1f} litres a second)",
             c="A small part of what the waterfall brings. The canal on the saddle carries it to the city at 152 m, level with "
               "tier 5's wall: tiers 1 to 5 are fed by gravity from channels on the walls, tiers 6 and 7 by the pressure main."),
        dict(a="Water, supply", b=f"Canal 8 m wide and 0.6 m deep: on the order of 1 m3 a second at a slow walk, {86400 / water_day:,.0f} times the city's need",
             c="The surplus is the point: it waters the saddle's terraces and glasshouses, keeps the fountains running and the cisterns "
               "full, and flushes the street drains. What is left should run on to the streams, which is not modelled."),
        dict(a="Water, siege reserve", b=f"{siege_m3:,.0f} m3 for {SIEGE_DAYS} days at {SIEGE_L_PER_DAY:.0f} litres a head",
             c="Cisterns are planned under each tier's square but not built. The canal is open and outside the walls for 300 m, and "
               "the waterfall can be turned aside up the mountain: without the cisterns a siege ends when the water does."),
        dict(a="Water, reach", b="Longest walk to a fountain along the main street: " + ", ".join(f"tier {lv} {gaps[lv]:.0f} m" for lv in range(1, 7)),
             c="Acceptable. The west side of every tier is cut off by the saddle and is served from one side only. The aqueducts' "
               "water towers stand above fountains on the south side and the north-west; from bearing 120 round to the keel on the north "
               "the fountains still depend on the planned mains between cisterns."),
        dict(a="Fresh food", b=f"About 3 ha of terraces, 0.6 ha of ledges and {(GLASS_X[1] - GLASS_X[0]) * GLASS_DEPTH * GLASS_N / 1e4:.1f} ha under glass on the saddle",
             c="Vegetables, fruit and mushrooms for the citadel, the houses of healing and the upper tiers, within the walls' reach and "
               "watered all year. A garden, not a granary: at about 100 m2 a head for vegetables it feeds some 400 people. The market "
               "gardens of the townlands feed the rest."),
        dict(a="Grain stores", b=f"{grain_year:,.0f} t a year needed for city and townlands; city stores hold about {store_t:,.0f} t ({store_t / grain_year * 12:.0f} months)",
             c=f"{len(stores)} granaries and storehouses, grain {GRAIN_DEPTH_M} m deep on each floor. Generous, as a fortress city's should be."),
        dict(a="Grain supply", b=f"The townlands grow about {grain_made:,.0f} t a year",
             c="See 'Outside the walls' below: the fields cover the need with a surplus in a normal year."),
        dict(a="Road", b=f"One road, about {route / 1000:.1f} km from the main gate to the citadel, climbing {H[6]:.0f} m",
             c="Faithful to the book, but a bottleneck: every cart, water-carrier and soldier uses the same seven gates."),
        dict(a="Gradient", b="Ramps are 20 to 25%",
             c="Too steep for loaded carts (about 10% is the limit). Goods must go up by pack animal, porter or hoist, which is why the carters' yard and granaries are on tier 1."),
        dict(a="Waste", b="No sewers modelled",
             c="Planned as street drains falling to two outfalls on tier 1, plus a night-soil depot. Needs proper design."),
        dict(a="Fire", b="Stone city, shared ovens on tier 3, forges kept to the tier-1 wall",
             c="No fire-breaks. The channels on the walls of tiers 3 and 5 put running water above most of the south side."),
    ], [("Need", lambda r: r["a"]), ("Figure", lambda r: r["b"]), ("Verdict", lambda r: r["c"])]))
    md.append("\n### Water and the saddle\n")
    md.append("The saddle, the ridge that joins the city to the mountain, is the city's water main and its kitchen garden.\n")
    md.append(f"- **Source**: a waterfall on the mountain's east flank drops into a basin at the head of the saddle, behind the House of the Kings.\n"
              f"- **Canal and leat**: two open channels run east along the saddle's edges, behind the tombs: the canal (8 m wide) on "
              f"the sunny south edge, the leat (3 m) on the north. Water level {CANAL_Z:.1f} m.\n"
              f"- **High channel**: the canal's level is that of tier 5's wall top, so its water runs on along the top of that wall, "
              f"round the south of the city to the keel ({HIGH_Z:.1f} m).\n"
              f"- **Aqueducts**: at tier 3's wall a chute drops water {CANAL_Z - LOW_Z:.0f} m down each face of the saddle to an arcade standing "
              f"on that wall ({LOW_Z:.1f} m): south round to the keel, and north as far as bearing 120.\n"
              "- **Down to the fountains**: sluice houses and water towers on the channels stand above the fountains and cisterns of the "
              "tier inside the wall and the tier below it. The pipes down from them are not modelled.\n"
              f"- **Tiers 6 and 7** stand above all of this ({H[5]:.0f} and {H[6]:.0f} m). They keep the pressure main from the header tank "
              f"at {HEADER_Z:.0f} m, the upper cistern and the citadel cistern.\n"
              "- **Farms**: terraces on the south face outside the outer wall and planted ledges on it inside the walls, watered from "
              "the canal; glasshouses over mushroom vaults on the shaded north face, watered from the leat.\n")
    md.append("None of this blocks a street, a tunnel or the keel: the channels stand on walls that were already there, and nothing "
              "is built on the north side between bearings 120 and 0, where the race lap climbs from tier to tier.\n")
    md.append("\n## Outside the walls\n")
    md.append("The book describes the townlands as rich farmland: tilled fields and orchards, homesteads with oast and garner, fold "
              "and byre, and many streams running down to the river, with few people living there. The layout below is this plan's own.\n")
    md.append(f"- **{len(VILLAGES)} villages** on the roads and streams, each a row of houses with an inn, smithy or barn.\n"
              f"- **{len(FARM_PTS)} farmsteads**, at least 650 m apart: house, barn, byre and sheepfold, some with an oast.\n"
              f"- **{mill_no} watermills** along the {len(RILLS)} streams, and the tanneries downstream of them.\n"
              f"- **4 gates in the out-wall**: north, the causeway forts, the harbour gate and south. The wall is {wall_km:.0f} km long.\n"
              f"- **Close to the city**: livestock market and slaughter yards, muster field, common burial ground, quarry and kilns. "
              f"Nothing is built within {CLEAR_ZONE:.0f} m of the outer wall.\n"
              f"- **Fields** in plots of about 10 ha, laid out in rings around the city, with {tree_count:,} placeholder orchard trees.\n")
    md.append("### Land use\n")
    md.append(table([dict(u=LAND_USE[k], h=field_ha[k]) for k in LAND_USE] + [dict(u="Total farmed", h=farmed_ha)],
                    [("Use", lambda r: r["u"]), ("Area ha", lambda r: f"{r['h']:,.0f}"), ("Share", lambda r: f"{r['h'] / farmed_ha * 100:.0f}%")]))
    md.append(f"\nThe out-wall encloses about {townland_ha:,.0f} ha; the rest is the city, the mountain's foot, roads, streams and the "
              "open ground by the walls. Market gardens and orchards lie nearest the city, meadows along the streams, and the open "
              "fields beyond follow a three-field rotation.\n")
    md.append("### Villages\n")
    vrows = [r for r in ROWS if r["kind"] == "village"]
    md.append(table(vrows, [("ID", lambda r: r["id"]), ("Name", lambda r: r["name"]), ("Position x, y, z", pos),
                            ("People", lambda r: r["capacity"]), ("Notes", lambda r: r["notes"])]))
    md.append("\n### Does the countryside work?\n")
    md.append(table([
        dict(a="People", b=f"About {rural_pop:,} live outside the walls, against {population:,} in the city",
             c="Matches the book: the townlands are thinly peopled."),
        dict(a="Labour", b=f"The fields need about {workers_needed:,.0f} workers; the villages and farms supply about {rural_workers:,.0f}",
             c=(f"The other {from_city:,.0f} would have to come out from the city each day: {from_city / (population * WORKING_SHARE) * 100:.0f}% of its "
                "working people, and the far north-east fields are a 19 km walk. A thinly peopled countryside and fully farmed "
                "townlands do not fit together: either add villages in the north-east or leave the far fields as pasture.")
               if from_city > 0 else "Enough hands live on the land."),
        dict(a="Grain", b=f"{grain_made:,.0f} t grown a year against {grain_year:,.0f} t eaten",
             c=("A surplus of " + f"{grain_made - grain_year:,.0f} t in a normal year, which fills the city stores." if grain_made >= grain_year
                else "A shortfall of " + f"{grain_year - grain_made:,.0f} t, to be made up through the harbour.")),
        dict(a="Milling", b=f"{mill_no} watermills grind about {mill_t:,.0f} t a year",
             c=("Enough for all the grain eaten." if mill_t >= grain_year else
                f"About {mill_t / grain_year * 100:.0f}% of the grain eaten; the horse mills on tier 1 grind the rest and take over in a siege.")),
        dict(a="Fuel", b=f"About {firewood_t:,.0f} t of firewood a year, the yield of {firewood_t / WOODLAND_T_PER_HA:,.0f} ha of managed woodland",
             c="There is no woodland inside the out-wall. Wood must come by the north road and the river, hence the wood yards. A real weakness in a siege."),
        dict(a="Meat, milk, wool", b=f"{field_ha['pasture']:,.0f} ha of pasture and meadow",
             c="Sold at the livestock market outside the main gate; hides go to the tanneries."),
        dict(a="Trade", b="Harbour one league away, four roads, four gates in the out-wall",
             c="Imports land at the quays and travel the harbour road. Each gate has a village with an inn."),
        dict(a="Defence", b=f"{wall_km:.0f} km of out-wall",
             c="Far too long to man: it delays an enemy, no more. The villages have no defences of their own, so people and stock fall back to the city."),
        dict(a="Terrain", b="Flat in the model, shaped in the map",
             c="`tools/build_land.py` writes a height map (`land/land.bin`) that the map lays under everything outside the walls: "
               "the land falls about 38 m from the city to the river, the streams run in shallow valleys that never climb, the plain "
               "rolls gently (most slopes under 5%), a skirt of higher ground lies at the mountain's foot and hills of a few "
               "hundred metres stand on the horizon and beyond the river. Within 680 m of the centre nothing is changed. "
               "The courses of the river and streams are copied into that tool: change them in both."),
    ], [("Need", lambda r: r["a"]), ("Figure", lambda r: r["b"]), ("Verdict", lambda r: r["c"])]))
    md.append("\n### Known departures from the book\n")
    md.append("- All radii, street widths and building sizes are estimates: the book gives heights only.\n"
              "- The upper gates sit beyond 45 degrees (up to 68) so the ramps fit.\n"
              "- Markets, granaries, baths, cisterns, the whole water supply (waterfall, canal, aqueducts, pressure main), the terraces "
              "and glasshouses on the saddle, drains, foot stairs and the hoist are this plan's inventions. In the book the saddle "
              "carries only the tombs. "
              "The houses of healing, the stables, the old guesthouse, the lampwrights' street, the closed door, the tombs, the "
              "fountain, the tower and the keel come from the book.\n"
              "- Foot stairs and the goods hoist are marked optional: they ease the single-road bottleneck but are not in the book.\n"
              "- Outside the walls, the out-wall, the forts, the harbour, the river city, the farmland with its homesteads, orchards and "
              "streams come from the book. The villages and their names, the courses of the streams and roads, the mills, the "
              "livestock market, the quarry, the burial ground and the gates other than the forts are this plan's inventions.\n")
    md.append("## What to build next\n")
    for p, title in ((1, "Priority 1"), (2, "Priority 2")):
        md.append(f"### {title}\n")
        md.append(table(sorted((r for r in brief_rows if r["priority"] == p), key=lambda r: (r["tier"] or 9, r["id"])), fac_cols))
        md.append("")
    md.append("### Priority 3\n")
    md.append(table(sorted((r for r in brief_rows if r["priority"] == 3), key=lambda r: (r["tier"] or 9, r["id"])), fac_cols))
    md.append(f"\nPlus {sum(v[0] for v in house_stats.values()):,} ordinary house blocks and {sum(n for (_, _, _, n, _) in VILLAGES)} village "
              f"houses, listed in `items.csv`, and {len(FARM_PTS)} farmsteads, listed in `facilities.csv`.\n")
    open(os.path.join(DESIGN, "DESIGN_BRIEF.md"), "w").write("\n".join(md))

if LAYOUT:
    json.dump(dict(H=H, R=R, GATE=GATE, tunnels=tunnels, ramps=ramps, citadel_ramp=[CIT_X0, CIT_X1, CIT_HW],
                   spawns=[(n, list(p), list(l)) for n, p, l in SPAWNS], stats=stats, colors=COLORS,
                   keel=[KEEL_TIP, KEEL_BASE, KEEL_HW], tower_top=H[6] + TOWER_H, items=ROWS,
                   figures=dict(population=population, water_day=water_day, siege_m3=siege_m3, grain_year=grain_year,
                                store_t=store_t, townland_ha=townland_ha, route=route, gaps=gaps, rural_pop=rural_pop,
                                field_ha=field_ha, grain_made=grain_made, workers_needed=workers_needed, from_city=from_city,
                                mill_count=mill_no, mill_t=mill_t, firewood_t=firewood_t, farmsteads=len(FARM_PTS),
                                villages=[(v[0], v[1], list(map(float, village_at[v[0]][0]))) for v in VILLAGES],
                                out_gates={k: list(map(float, v)) for k, v in gate_pos.items()}, trees=tree_count, wall_km=wall_km,
                                roads={k: [v.tolist(), ROADS[k][2]] for k, v in road_line.items()},
                                rills={k: v.tolist() for k, v in rill_line.items()},
                                river=river.tolist(), out_wall=wall_line.tolist(), mills=[list(map(float, m)) for m in MILL_PTS],
                                farms=[list(map(float, m)) for m in FARM_PTS],
                                houses=sum(v[0] for v in house_stats.values()), stores=len(stores))),
              open(LAYOUT, "w"), indent=1)
print(f"wrote {OUT}: {sum(stats.values())} triangles in {len(stats)} mesh nodes, {len(ITEMS)} items "
      f"({sum(1 for i in ITEMS if i['status'] == 'planned')} planned), housing for {population:,}")
