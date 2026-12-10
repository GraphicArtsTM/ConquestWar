"""Procedural Town Hall for GENERALS CONQUEST (Blender 5 as a Python module).

Builds the model from simple solids with lots of small parts (stone by stone, tile by tile),
colors every face from one small palette texture (cheap on phones), keeps the side color
(roof, flags, shutters, crest) in separate meshes the game tints, renders previews and
exports FBX / GLB.

Needs Blender's Python module: a Python 3.11 venv with `pip install bpy`.
Run:  python scripts/models/townhall.py art/models [--fast] [--views close,rts,red|none]
Output: TownHall.fbx (import in Studio: Import 3D), fb_palette.png, preview renders.
Meshes: Plaza, Walls, Hall, Towers, Props use the palette texture; Team (TeamMain /
TeamDark) is tinted with the side color by the game. Each mesh stays under 20k triangles.
"""
import math
import os
import random
import sys

import bpy  # noqa: F401  (registers bmesh and mathutils)
import bmesh
from mathutils import Matrix, Vector

OUT = sys.argv[1] if len(sys.argv) > 1 else "out"
FAST = "--fast" in sys.argv
os.makedirs(OUT, exist_ok=True)
R = random.Random(11)

# ------------------------------------------------------------------ palette (8 x 8 swatches)
PAL = [
    (198, 190, 174), (170, 162, 148), (136, 129, 118), (238, 228, 206),  # stone L/M/D, plaster
    (88, 60, 40), (124, 86, 54), (156, 110, 66), (62, 62, 66),            # timber D, timber, planks, iron
    (54, 70, 88), (230, 182, 62), (255, 214, 130), (152, 148, 140),       # glass, gold, lamp light, cobble 1
    (126, 122, 115), (176, 170, 158), (222, 192, 112), (208, 188, 152),   # cobble 2/3, hay, sack
    (206, 72, 60), (242, 202, 72), (92, 132, 62), (192, 162, 112),        # flower red/yellow, leaf, rope
    (78, 58, 48), (34, 30, 28), (242, 240, 234), (116, 134, 74),          # roof underlay, dark, white, moss
    (182, 172, 156), (150, 92, 58),                                        # stone warm, terracotta pot
]
(STONE_L, STONE_M, STONE_D, PLASTER, TIMBER_D, TIMBER, PLANK, IRON, GLASS, GOLD, LIGHT, COB1, COB2,
 COB3, HAY, SACK, FLR, FLY, LEAF, ROPE, UNDER, DARK, WHITE, MOSS, STONE_W, POT) = range(len(PAL))
TEAM, TEAM_D = 100, 101  # tinted by the game: a separate mesh
GRID, CELL = 8, 32


def swatch_uv(i):
    gx, gy = i % GRID, i // GRID
    return ((gx + 0.5) / GRID, 1 - (gy + 0.5) / GRID)


# ------------------------------------------------------------------ builder
class Builder:
    def __init__(self):
        self.meshes = {}
        self.M = Matrix.Identity(4)
        self.target = "Hall"
        self.stack = []

    def bm(self, name):
        if name not in self.meshes:
            self.meshes[name] = bmesh.new()
        return self.meshes[name]

    def push(self, m):
        self.stack.append(self.M)
        self.M = self.M @ m

    def pop(self):
        self.M = self.stack.pop()

    def _finish(self, bm, verts, color, bevel=0.0, smooth=False):
        faces = {f for v in verts for f in v.link_faces}
        if bevel > 0:
            edges = list({e for v in verts for e in v.link_edges})
            res = bmesh.ops.bevel(bm, geom=list(verts) + edges, offset=bevel, segments=1,
                                  affect="EDGES", profile=0.5, clamp_overlap=True)
            faces |= set(res["faces"])
            faces = {f for f in faces if f.is_valid}
            for v in res.get("verts", []):
                for f in v.link_faces:
                    faces.add(f)
        idx = color
        for f in faces:
            f.material_index = idx if idx < 100 else idx - 100
            f.smooth = smooth

    def _pick(self, color):
        name = "Team" if color >= 100 else self.target
        return self.bm(name)

    def mat(self, loc, rot=(0, 0, 0), scale=(1, 1, 1)):
        from mathutils import Euler
        return (self.M @ Matrix.Translation(Vector(loc)) @ Euler(rot, "XYZ").to_matrix().to_4x4()
                @ Matrix.Diagonal((*scale, 1)))

    def box(self, color, loc, size, rot=(0, 0, 0), bevel=0.0):
        bm = self._pick(color)
        res = bmesh.ops.create_cube(bm, size=1.0, matrix=self.mat(loc, rot, size))
        self._finish(bm, res["verts"], color, bevel)

    def cyl(self, color, loc, r, h, seg=16, rot=(0, 0, 0), r2=None, smooth=True):
        bm = self._pick(color)
        res = bmesh.ops.create_cone(bm, cap_ends=True, cap_tris=False, segments=seg, radius1=r,
                                    radius2=r if r2 is None else r2, depth=h,
                                    matrix=self.mat(loc, rot))
        self._finish(bm, res["verts"], color, smooth=smooth)

    def ball(self, color, loc, r, scale=(1, 1, 1), seg=10, rot=(0, 0, 0)):
        bm = self._pick(color)
        res = bmesh.ops.create_uvsphere(bm, u_segments=seg, v_segments=max(6, seg // 2 + 1),
                                        radius=r, matrix=self.mat(loc, rot, scale))
        self._finish(bm, res["verts"], color, smooth=True)

    def poly(self, color, pts2d, depth, loc, rot=(0, 0, 0)):
        """A flat polygon (x, z points) extruded `depth` along y."""
        bm = self._pick(color)
        m = self.mat(loc, rot)
        front = [bm.verts.new(m @ Vector((x, -depth / 2, z))) for x, z in pts2d]
        back = [bm.verts.new(m @ Vector((x, depth / 2, z))) for x, z in pts2d]
        bm.faces.new(front[::-1])
        bm.faces.new(back)
        n = len(pts2d)
        for i in range(n):
            j = (i + 1) % n
            bm.faces.new((front[i], front[j], back[j], back[i]))
        self._finish(bm, front + back, color)


B = Builder()

# ------------------------------------------------------------------ dimensions
HW, HD = 8.0, 6.0          # keep half width (x) / half depth (y); the front faces -y
GROUND_H = 7.0             # stone ground floor
UP_H = 5.2                 # timber-framed upper floor
TOP = GROUND_H + 0.2 + UP_H
STONES = [STONE_L, STONE_M, STONE_M, STONE_W, STONE_D]


def stone():
    return R.choice(STONES)


# ------------------------------------------------------------------ plaza
B.target = "Plaza"
for ix in range(-9, 10):
    for iy in range(-10, 9):
        x, y = ix * 1.45, iy * 1.45 - 1.5
        e = (x / 14.2) ** 2 + ((y + 1.5) / 13.2) ** 2
        if e > 1 + R.uniform(-0.12, 0.05):
            continue
        if abs(x) < HW - 0.4 and abs(y) < HD - 0.4:
            continue  # under the keep
        B.box(R.choice([COB1, COB2, COB3, COB1]), (x + R.uniform(-.08, .08), y + R.uniform(-.08, .08),
              0.06 + R.uniform(0, 0.07)), (1.32, 1.32, 0.22), rot=(0, 0, R.uniform(-.07, .07)), bevel=0.1)
# a path of big flags from the steps to the edge of the plaza
for k in range(6):
    B.box(STONE_L, (R.uniform(-.2, .2), -9.0 - k * 1.25, 0.12), (2.6, 1.1, 0.24), rot=(0, 0, R.uniform(-.05, .05)), bevel=0.08)

# ------------------------------------------------------------------ keep: stone ground floor
B.target = "Walls"
B.box(STONE_D, (0, 0, GROUND_H / 2), (2 * HW - 0.6, 2 * HD - 0.6, GROUND_H))          # core
B.box(STONE_D, (0, 0, 0.45), (2 * HW + 0.9, 2 * HD + 0.9, 0.9), bevel=0.12)              # plinth
B.box(STONE_L, (0, 0, GROUND_H + 0.1), (2 * HW + 0.7, 2 * HD + 0.7, 0.4), bevel=0.08)    # string course

# openings per side in local wall coords: (a0, a1, z0, z1)
DOOR_W, DOOR_H = 3.6, 4.4
openings = {
    "front": [(-DOOR_W / 2, DOOR_W / 2, 0, DOOR_H + DOOR_W / 2 + 0.2), (-6.0, -5.2, 2.2, 4.8), (5.2, 6.0, 2.2, 4.8)],
    "back": [(-4.4, -3.6, 2.2, 4.8), (3.6, 4.4, 2.2, 4.8)],
    "left": [(-0.4, 0.4, 2.2, 4.8)],
    "right": [(-0.4, 0.4, 2.2, 4.8)],
}
SIDES = {  # name: (yaw, half length along the wall, distance of the wall plane)
    "front": (0.0, HW, HD),
    "right": (math.pi / 2, HD, HW),
    "back": (math.pi, HW, HD),
    "left": (-math.pi / 2, HD, HW),
}


def wall_frame(side):
    yaw, half, dist = SIDES[side]
    # local: x along the wall, -y outward, z up; wall plane at y = -dist
    return Matrix.Rotation(yaw, 4, "Z") @ Matrix.Translation((0, -dist, 0)), half


def fill_course(a0, a1, z, h, side_open):
    """Stone blocks from a0 to a1 on one course, breaking at openings."""
    cuts = [(a0, a1)]
    for (o0, o1, oz0, oz1) in side_open:
        if z + h > oz0 and z < oz1:
            nxt = []
            for c0, c1 in cuts:
                if o1 <= c0 or o0 >= c1:
                    nxt.append((c0, c1))
                else:
                    if o0 > c0:
                        nxt.append((c0, o0))
                    if o1 < c1:
                        nxt.append((o1, c1))
            cuts = nxt
    for c0, c1 in cuts:
        a = c0
        while a < c1 - 0.05:
            ln = min(R.uniform(1.3, 2.4), c1 - a)
            if c1 - (a + ln) < 0.6:
                ln = c1 - a
            B.box(stone(), (a + ln / 2, -0.05 - R.uniform(0, 0.07), z + h / 2), (ln - 0.07, 0.7, h - 0.07),
                  rot=(0, 0, 0), bevel=0.06 if not FAST else 0)
            a += ln


for side in SIDES:
    m, half = wall_frame(side)
    B.push(m)
    z, course = 0.9, 0
    while z < GROUND_H - 0.05:
        h = min(0.95, GROUND_H - z)
        # quoins: big light corner blocks, alternating length
        q = 1.7 if course % 2 == 0 else 1.0
        fill_course(-half + q, half - q, z, h, openings[side])
        for sgn in (-1, 1):
            B.box(STONE_L, (sgn * (half - q / 2 + 0.1), -0.1, z + h / 2), (q + 0.2, 0.8, h - 0.06), bevel=0.07)
        z += h
        course += 1
    # arrow-slit windows on the ground floor
    for (o0, o1, oz0, oz1) in openings[side]:
        if side == "front" and o0 < 0 < o1:
            continue
        cx = (o0 + o1) / 2
        B.box(DARK, (cx, 0.25, (oz0 + oz1) / 2), (o1 - o0, 0.6, oz1 - oz0))
        B.box(STONE_L, (cx, -0.15, oz1 + 0.18), (o1 - o0 + 0.6, 0.8, 0.36), bevel=0.05)
        B.box(STONE_L, (cx, -0.15, oz0 - 0.12), (o1 - o0 + 0.5, 0.9, 0.24), bevel=0.05)
        B.box(IRON, (cx, -0.02, (oz0 + oz1) / 2), (0.08, 0.1, oz1 - oz0))
    B.pop()

# ------------------------------------------------------------------ the door
B.target = "Hall"
m, _ = wall_frame("front")
B.push(m)
B.box(DARK, (0, 0.45, DOOR_H / 2 + 0.9), (DOOR_W, 0.5, DOOR_H + 1.8))                       # recess
B.cyl(DARK, (0, 0.45, DOOR_H), DOOR_W / 2, 0.5, seg=16, rot=(math.pi / 2, 0, 0), smooth=False)
for sgn in (-1, 1):                                                                         # leaves
    x = sgn * DOOR_W / 4
    B.box(PLANK, (x, 0.25, DOOR_H / 2 + 0.05), (DOOR_W / 2 - 0.08, 0.16, DOOR_H - 0.1))
    for k in range(4):
        B.box(TIMBER_D, (x - DOOR_W / 4 + 0.22 + k * 0.42 * sgn * sgn, 0.15, DOOR_H / 2), (0.05, 0.06, DOOR_H - 0.2))
    for zz in (1.1, 3.3):
        B.box(IRON, (x, 0.12, zz), (DOOR_W / 2 - 0.25, 0.08, 0.16))
    B.ball(IRON, (sgn * 0.35, 0.05, 2.3), 0.16, seg=8)
B.cyl(PLANK, (0, 0.27, DOOR_H), DOOR_W / 2 - 0.05, 0.14, seg=16, rot=(math.pi / 2, 0, 0), smooth=False)
for k in range(11):                                                                         # voussoirs
    a = math.pi * k / 10
    r = DOOR_W / 2 + 0.45
    big = k == 5
    B.box(STONE_L if big else STONE_W, (-math.cos(a) * r, -0.2, DOOR_H + math.sin(a) * r),
          (0.7 if big else 0.55, 0.85, 1.05 if big else 0.85), rot=(0, -(a - math.pi / 2), 0), bevel=0.05)
for sgn in (-1, 1):                                                                         # jambs
    for k in range(4):
        B.box(STONE_W, (sgn * (DOOR_W / 2 + 0.35), -0.2, 1.0 + k * 1.05), (0.75 if k % 2 else 1.0, 0.85, 0.98), bevel=0.05)
    # lanterns on brackets
    lx = sgn * 3.2
    B.box(IRON, (lx, -0.45, 4.6), (0.12, 0.9, 0.12))
    B.box(IRON, (lx, -0.85, 4.25), (0.55, 0.55, 0.08))
    B.box(LIGHT, (lx, -0.85, 3.9), (0.42, 0.42, 0.62))
    for cx in (-0.24, 0.24):
        for cy in (-0.24, 0.24):
            B.box(IRON, (lx + cx, -0.85 + cy, 3.9), (0.06, 0.06, 0.7))
    B.cyl(IRON, (lx, -0.85, 4.45), 0.34, 0.3, seg=8, r2=0.05, smooth=False)
for k in range(3):                                                                          # steps
    B.box(STONE_M if k % 2 else STONE_L, (0, -0.55 - k * 0.75, 0.75 - k * 0.3), (DOOR_W + 2.2 + k * 0.8, 0.8 + k * 0.05, 0.3),
          bevel=0.06)
B.pop()

# ------------------------------------------------------------------ timber-framed upper floor
Z0 = GROUND_H + 0.3
B.box(PLASTER, (0, 0, Z0 + UP_H / 2), (2 * HW + 0.4, 2 * HD + 0.4, UP_H))


def window(x, z, w=1.5, h=2.1):
    B.box(TIMBER, (x, -0.06, z), (w + 0.3, 0.2, h + 0.3))
    B.box(GLASS, (x, -0.12, z), (w, 0.1, h))
    B.box(TIMBER, (x, -0.2, z), (0.1, 0.08, h))
    B.box(TIMBER, (x, -0.2, z + 0.15), (w, 0.08, 0.1))
    B.box(PLANK, (x, -0.25, z - h / 2 - 0.2), (w + 0.5, 0.4, 0.14))                         # sill
    for sgn in (-1, 1):                                                                     # shutters
        B.box(TEAM_D, (x + sgn * (w / 2 + 0.45), -0.32, z), (0.75, 0.08, h + 0.1), rot=(0, 0, sgn * 0.35))
        B.box(TIMBER_D, (x + sgn * (w / 2 + 0.45), -0.38, z + 0.5), (0.7, 0.05, 0.1), rot=(0, 0, sgn * 0.35))
        B.box(TIMBER_D, (x + sgn * (w / 2 + 0.45), -0.38, z - 0.5), (0.7, 0.05, 0.1), rot=(0, 0, sgn * 0.35))
    B.box(PLANK, (x, -0.45, z - h / 2 - 0.55), (w + 0.4, 0.5, 0.4))                         # flower box
    for k in range(6):
        B.ball(R.choice([FLR, FLY, FLR, LEAF, WHITE]), (x - w / 2 + 0.1 + k * (w + 0.2) / 5, -0.45 + R.uniform(-.1, .1),
               z - h / 2 - 0.25 + R.uniform(0, .12)), 0.2, seg=6)
    for k in range(4):
        B.ball(LEAF, (x - w / 2 + 0.2 + k * w / 3, -0.6, z - h / 2 - 0.45), 0.18, scale=(1, 1, 1.6), seg=6)


for side in SIDES:
    m, half = wall_frame(side)
    B.push(m @ Matrix.Translation((0, -0.2, 0)))
    half = half + 0.2
    B.box(TIMBER_D, (0, -0.1, Z0 + 0.18), (2 * half + 0.3, 0.38, 0.36))                    # sill beam
    B.box(TIMBER_D, (0, -0.1, Z0 + UP_H - 0.15), (2 * half + 0.3, 0.38, 0.3))              # top plate
    n = 8 if side in ("front", "back") else 6
    step = 2 * half / n
    posts = [-half + i * step for i in range(n + 1)]
    for px in posts:
        B.box(TIMBER, (px, -0.12, Z0 + UP_H / 2), (0.34, 0.3, UP_H))
    for i in range(n):
        a0, a1 = posts[i], posts[i + 1]
        cx = (a0 + a1) / 2
        has_window = (side == "front" and i in (1, 2, 5, 6)) or (side == "back" and i in (2, 5)) or \
                     (side in ("left", "right") and i in (1, 4))
        crest = side == "front" and i in (3, 4)
        if has_window:
            window(cx, Z0 + UP_H / 2 + 0.2)
        elif not crest:
            B.box(TIMBER, (cx, -0.1, Z0 + UP_H / 2), (step, 0.26, 0.26))                    # mid rail
            ln = math.hypot(step, UP_H / 2 - 0.3)
            ang = math.atan2(UP_H / 2 - 0.3, step) * (1 if i % 2 else -1)
            B.box(TIMBER, (cx, -0.1, Z0 + UP_H * 0.74), (ln, 0.24, 0.24), rot=(0, ang, 0))
            B.box(TIMBER, (cx, -0.1, Z0 + UP_H * 0.26), (ln, 0.24, 0.24), rot=(0, -ang, 0))
    # the side's crest between the two middle panels of the front
    if side == "front":
        cz = Z0 + UP_H / 2 + 0.1
        B.box(GOLD, (0, -0.2, cz), (2.6, 0.12, 3.0), bevel=0.05)
        B.poly(TEAM, [(-1.15, 1.3), (1.15, 1.3), (1.15, -0.2), (0, -1.35), (-1.15, -0.2)], 0.2, (0, -0.32, cz))
        B.poly(GOLD, [(-0.35, 0.9), (0.35, 0.9), (0.35, -0.1), (0, -0.6), (-0.35, -0.1)], 0.1, (0, -0.47, cz))
        for sgn in (-1, 1):
            B.box(IRON, (0, -0.5, cz), (0.14, 0.08, 3.6), rot=(0, sgn * 0.75, 0))
            B.box(GOLD, (sgn * 1.05, -0.52, cz - 1.05), (0.4, 0.08, 0.12), rot=(0, sgn * 0.75, 0))
    B.pop()

# ------------------------------------------------------------------ main roof (ridge along x)
EAVE_Z = TOP - 0.1
SPAN = HD + 1.6            # half span incl. overhang
RISE = 7.2
LEN = HW + 1.2             # half length incl. overhang
slope = math.atan2(RISE, SPAN)
slen = math.hypot(SPAN, RISE)
for sgn in (-1, 1):        # -1 = front slope
    # underlay slab in the dark side color
    cy, cz = sgn * SPAN / 2, EAVE_Z + RISE / 2
    B.box(TEAM_D, (0, cy, cz), (2 * LEN, slen, 0.3), rot=(-sgn * slope, 0, 0))
    rows = int(slen / 0.82)
    for r in range(rows):
        t = (r + 0.5) / rows
        d = slen * (1 - t)  # distance from the ridge down the slope
        y = sgn * (d * math.cos(slope))
        z = EAVE_Z + RISE - d * math.sin(slope) + 0.22
        off = 0.55 if r % 2 else 0
        x = -LEN + off
        while x < LEN - 0.3:
            w = min(1.1, LEN - x)
            col = TEAM_D if R.random() < 0.12 else TEAM
            B.box(col, (x + w / 2, y, z), (w - 0.06, 0.98, 0.16),
                  rot=(-sgn * (slope - 0.1) + R.uniform(-.03, .03), R.uniform(-.03, .03), 0))
            x += w
# ridge caps
x = -LEN
while x < LEN:
    B.cyl(TEAM_D, (x + 0.55, 0, EAVE_Z + RISE + 0.25), 0.38, 1.0, seg=8, rot=(0, math.pi / 2, 0))
    x += 1.05
for sgn in (-1, 1):
    B.ball(GOLD, (sgn * (LEN + 0.1), 0, EAVE_Z + RISE + 0.35), 0.4, seg=10)

# gable ends: plaster triangle with timber, a round window, barge boards
for sgn in (-1, 1):
    gx = sgn * (HW + 0.15)
    inner = EAVE_Z + (SPAN - (HD + 0.2)) * math.tan(slope)
    pts = [(-(HD + 0.2), TOP - 0.1), (HD + 0.2, TOP - 0.1), (HD + 0.2, inner), (0, EAVE_Z + RISE - 0.3),
           (-(HD + 0.2), inner)]
    B.push(Matrix.Translation((gx, 0, 0)) @ Matrix.Rotation(math.pi / 2, 4, "Z"))
    B.poly(PLASTER, pts, 0.3, (0, 0, 0))
    o = -0.2 * sgn
    B.box(TIMBER, (0, o, (TOP + EAVE_Z + RISE) / 2), (0.3, 0.2, EAVE_Z + RISE - TOP - 0.2))
    B.box(TIMBER, (0, o, TOP + 2.4), (2 * HD - 1.6, 0.2, 0.28))
    for k in (-1, 1):
        B.box(TIMBER, (k * 2.6, o, TOP + 1.2), (0.26, 0.2, 2.4))
        B.box(TIMBER, (k * 3.3, o, TOP + 3.9), (3.0, 0.2, 0.24), rot=(0, k * 0.75, 0))
    B.cyl(TIMBER, (0, o * 1.3, TOP + 4.6), 0.75, 0.2, seg=14, rot=(math.pi / 2, 0, 0))
    B.cyl(GLASS, (0, o * 1.6, TOP + 4.6), 0.55, 0.2, seg=14, rot=(math.pi / 2, 0, 0))
    B.pop()
    for k in (-1, 1):  # barge boards
        B.box(TIMBER_D, (sgn * (LEN + 0.05), k * SPAN / 2, EAVE_Z + RISE / 2 + 0.2), (0.25, slen + 0.4, 0.45),
              rot=(-k * slope, 0, 0))

# dormers on the front slope
for dx in (-4.2, 4.2):
    d0 = 2.6
    y = -(SPAN - d0 * math.cos(slope)) - 0.1
    zb = EAVE_Z + d0 * math.sin(slope) - 0.2
    B.box(PLASTER, (dx, y + 1.2, zb + 1.3), (2.6, 2.6, 2.6))
    for sgn in (-1, 1):
        B.box(TIMBER, (dx + sgn * 1.25, y - 0.05, zb + 1.3), (0.24, 0.24, 2.6))
    B.box(TIMBER, (dx, y - 0.05, zb + 0.05), (2.7, 0.26, 0.26))
    B.push(Matrix.Translation((dx, y - 0.12, 0)))
    window(0, zb + 1.35, w=1.2, h=1.5)
    B.pop()
    for sgn in (-1, 1):
        B.box(TEAM, (dx + sgn * 0.85, y + 1.1, zb + 3.15), (2.1, 3.4, 0.2), rot=(0, sgn * 0.62, 0))
    B.box(TEAM_D, (dx, y + 1.1, zb + 3.75), (0.3, 3.5, 0.3))

# chimneys
for cx in (-4.8, 5.4):
    cy, h0 = 3.2, EAVE_Z + 2.6
    for k in range(7):
        B.box(STONE_M if k % 2 else STONE_W, (cx, cy, h0 + k * 0.7 + 0.35), (1.5, 1.5, 0.68), rot=(0, 0, R.uniform(-.04, .04)),
              bevel=0.04)
    B.box(STONE_L, (cx, cy, h0 + 5.0), (1.9, 1.9, 0.3), bevel=0.05)
    B.box(DARK, (cx, cy, h0 + 5.17), (1.0, 1.0, 0.1))
    for sgn in (-1, 1):
        B.box(STONE_D, (cx + sgn * 0.5, cy, h0 + 5.45), (0.25, 1.2, 0.5))

# ------------------------------------------------------------------ corner towers
def tower(x, y, r, h, roof_h, flag, slits_toward):
    B.cyl(STONE_D, (x, y, 0.6), r + 0.55, 1.2, seg=18, r2=r + 0.1)
    z, k = 1.2, 0
    while z < h - 0.1:
        ch = min(0.9, h - z)
        rr = r + R.uniform(-0.03, 0.05)
        B.cyl(R.choice([STONE_L, STONE_W, STONE_W, STONE_M]), (x, y, z + ch / 2), rr, ch - 0.05, seg=16,
              rot=(0, 0, R.uniform(0, 1)))
        z += ch
        k += 1
    # arrow slits facing out
    for a in slits_toward:
        for zz in (h * 0.35, h * 0.7):
            px, py = x + math.cos(a) * (r - 0.05), y + math.sin(a) * (r - 0.05)
            B.box(DARK, (px, py, zz), (0.3, 0.3, 1.3), rot=(0, 0, a))
            B.box(STONE_L, (x + math.cos(a) * r, y + math.sin(a) * r, zz + 0.8), (0.7, 0.4, 0.3), rot=(0, 0, a))
    # corbels + parapet band
    for i in range(16):
        a = i / 16 * math.tau
        B.box(STONE_M, (x + math.cos(a) * (r + 0.15), y + math.sin(a) * (r + 0.15), h - 0.2), (0.5, 0.45, 0.6),
              rot=(0, 0, a))
    B.cyl(STONE_L, (x, y, h + 0.45), r + 0.45, 0.9, seg=18)
    # conical roof of tile rings
    rings = 6
    base = h + 0.85
    for i in range(rings):
        t0, t1 = i / rings, (i + 1) / rings
        r0 = (r + 0.9) * (1 - t0) + 0.05
        r1 = (r + 0.9) * (1 - t1) + 0.05
        col = TEAM_D if i % 3 == 2 else TEAM
        B.cyl(col, (x, y, base + roof_h * (t0 + t1) / 2), r0 + 0.12, roof_h / rings + 0.12, seg=18, r2=r1,
              rot=(0, 0, i * 0.17))
    B.ball(GOLD, (x, y, base + roof_h + 0.2), 0.35, seg=10)
    if flag:
        B.cyl(IRON, (x, y, base + roof_h + 2.0), 0.08, 3.6, seg=6)
        for i in range(4):  # waving flag in four strips
            B.box(TEAM, (x + 0.35 + i * 0.6, y + math.sin(i * 1.3) * 0.18, base + roof_h + 3.2), (0.62, 0.08, 1.3),
                  rot=(0, 0, math.cos(i * 1.3) * 0.25))
    return base + roof_h


B.target = "Towers"
tower(-HW - 0.4, -HD - 0.4, 2.5, 15.5, 6.5, True, [math.radians(225), math.radians(-90 - 30)])
tower(HW + 0.4, -HD - 0.4, 2.5, 15.5, 6.5, True, [math.radians(-45), math.radians(-60)])
tower(-HW - 0.4, HD + 0.4, 2.1, 12.5, 5.0, False, [math.radians(135)])
tower(HW + 0.4, HD + 0.4, 2.1, 12.5, 5.0, False, [math.radians(45)])

# long banners on the front towers
for sgn in (-1, 1):
    bx, by = sgn * (HW + 0.4), -HD - 0.4 - 2.55
    B.box(IRON, (bx, by - 0.1, 13.9), (2.2, 0.12, 0.12))
    for e in (-1, 1):
        B.ball(GOLD, (bx + e * 1.15, by - 0.1, 13.9), 0.16, seg=8)
    B.box(TEAM, (bx, by, 11.2), (1.8, 0.1, 5.2))
    B.poly(TEAM, [(-0.9, 0), (0.9, 0), (0, -0.9)], 0.1, (bx, by, 8.6))
    B.box(GOLD, (bx, by - 0.08, 12.0), (0.9, 0.06, 0.9), rot=(0, math.pi / 4, 0))
    B.box(TEAM_D, (bx, by - 0.12, 12.0), (0.5, 0.06, 0.5), rot=(0, math.pi / 4, 0))
    for k in range(5):
        B.box(GOLD, (bx - 0.8 + k * 0.4, by - 0.08, 13.55), (0.12, 0.06, 0.3))

# ------------------------------------------------------------------ props around the plaza
B.target = "Props"


def barrel(x, y, rot=0.0, lying=False):
    r = (math.pi / 2, 0, rot) if lying else (0, 0, rot)
    z = 0.62 if lying else 0.0
    if lying:
        B.push(Matrix.Translation((x, y, z)) @ Matrix.Rotation(rot, 4, "Z") @ Matrix.Rotation(math.pi / 2, 4, "X"))
        x0, y0, base = 0, 0, -0.68
    else:
        B.push(Matrix.Translation((x, y, 0.22)) @ Matrix.Rotation(rot, 4, "Z"))
        x0, y0, base = 0, 0, 0
    B.cyl(PLANK, (x0, y0, base + 0.68), 0.62, 0.7, seg=14)
    B.cyl(PLANK, (x0, y0, base + 0.22), 0.62, 0.36, seg=14, r2=0.53)
    B.cyl(PLANK, (x0, y0, base + 1.14), 0.53, 0.36, seg=14, r2=0.62)
    for zz in (0.3, 1.06):
        B.cyl(IRON, (x0, y0, base + zz), 0.61, 0.1, seg=14)
    B.cyl(TIMBER_D, (x0, y0, base + 1.33), 0.5, 0.04, seg=14)
    B.pop()


def crate(x, y, z=0.22, s=1.0, rot=0.0):
    B.push(Matrix.Translation((x, y, z)) @ Matrix.Rotation(rot, 4, "Z") @ Matrix.Diagonal((s, s, s, 1)))
    B.box(PLANK, (0, 0, 0.55), (1.1, 1.1, 1.1), bevel=0.03)
    for a in (-0.5, 0.5):
        for b in (-0.5, 0.5):
            B.box(TIMBER_D, (a, b, 0.55), (0.16, 0.16, 1.14))
    for sgn in (-1, 1):
        B.box(TIMBER_D, (0, sgn * 0.56, 0.55), (1.35, 0.06, 0.14), rot=(0, 0.79, 0))
        B.box(TIMBER_D, (sgn * 0.56, 0, 0.55), (0.06, 1.35, 0.14), rot=(0.79, 0, 0))
    B.pop()


def sack(x, y, rot=0.0):
    B.ball(SACK, (x, y, 0.62), 0.5, scale=(1, 0.85, 1.15), seg=10, rot=(0, 0, rot))
    B.ball(ROPE, (x, y, 1.2), 0.14, seg=6)
    B.ball(SACK, (x, y, 1.32), 0.18, scale=(1, 1, 1.4), seg=6)


barrel(-6.6, -8.6, 0.2)
barrel(-5.4, -9.3, 0.9)
barrel(-7.4, -9.9, 0.4)
barrel(-6.2, -10.6, 1.2, lying=True)
crate(6.4, -8.5, rot=0.15)
crate(7.6, -8.9, rot=-0.1)
crate(6.9, -8.7, z=1.32, s=0.85, rot=0.4)
crate(8.3, -10.2, s=0.8, rot=0.7)
sack(5.3, -9.8, 0.3)
sack(5.0, -8.7, 1.0)

# woodpile along the left wall under a little lean-to roof
for row in range(3):
    for k in range(6 - row):
        x = -HW - 3.2 + R.uniform(-.05, .05)
        y = -2.6 + k * 0.62 + row * 0.31
        z = 0.55 + row * 0.52
        B.cyl(TIMBER, (x, y, z), 0.29, 2.4, seg=8, rot=(0, math.pi / 2, R.uniform(-.05, .05)))
        for e in (-1, 1):
            B.cyl(HAY, (x + e * 1.21, y, z), 0.24, 0.03, seg=8, rot=(0, math.pi / 2, 0))
for py in (-3.2, 1.4):
    B.box(TIMBER_D, (-HW - 4.4, py, 1.7), (0.22, 0.22, 3.4))
B.box(PLANK, (-HW - 3.3, -0.9, 3.4), (2.9, 5.2, 0.18), rot=(0, -0.3, 0))

# a hand cart with hay, by the right wall
B.push(Matrix.Translation((HW + 4.2, -1.5, 0.22)) @ Matrix.Rotation(1.35, 4, "Z"))
B.box(PLANK, (0, 0, 1.15), (3.0, 1.7, 0.18))
for sgn in (-1, 1):
    B.box(PLANK, (0, sgn * 0.85, 1.5), (3.0, 0.12, 0.6))
    B.cyl(TIMBER_D, (0.3, sgn * 1.05, 0.8), 0.8, 0.14, seg=16, rot=(math.pi / 2, 0, 0))
    B.cyl(IRON, (0.3, sgn * 1.12, 0.8), 0.18, 0.12, seg=8, rot=(math.pi / 2, 0, 0))
    for k in range(4):
        B.box(TIMBER, (0.3, sgn * 1.05, 0.8), (0.1, 0.08, 1.5), rot=(0, k * math.pi / 4, 0))
    B.box(TIMBER, (2.6, sgn * 0.55, 1.05), (2.4, 0.14, 0.14), rot=(0, 0.25, 0))
B.box(HAY, (-0.1, 0, 1.75), (2.7, 1.5, 0.8), bevel=0.15)
for k in range(5):
    B.ball(HAY, (-1.0 + k * 0.5, R.uniform(-.4, .4), 2.15), 0.45, scale=(1, 1, 0.6), seg=8)
B.pop()

# hay bales and a pitchfork
for i, (x, y) in enumerate([(HW + 3.6, 3.4), (HW + 3.8, 5.0), (HW + 3.7, 4.2)]):
    z = 0.75 if i < 2 else 2.15
    B.cyl(HAY, (x, y, z), 0.7, 1.4, seg=14, rot=(math.pi / 2, 0, 0.1 * i))
    B.cyl(ROPE, (x, y, z), 0.72, 0.1, seg=14, rot=(math.pi / 2, 0, 0.1 * i))

# lamp posts at the front of the plaza and a well-dressed banner pole
for sgn in (-1, 1):
    lx, ly = sgn * 4.0, -13.2
    B.box(STONE_M, (lx, ly, 0.35), (0.9, 0.9, 0.5), bevel=0.06)
    B.cyl(IRON, (lx, ly, 2.4), 0.12, 3.8, seg=8)
    B.box(IRON, (lx, ly, 4.35), (0.6, 0.6, 0.08))
    B.box(LIGHT, (lx, ly, 4.0), (0.45, 0.45, 0.62))
    for cx in (-0.25, 0.25):
        for cy in (-0.25, 0.25):
            B.box(IRON, (lx + cx, ly + cy, 4.0), (0.06, 0.06, 0.7))
    B.cyl(IRON, (lx, ly, 4.55), 0.36, 0.34, seg=8, r2=0.05, smooth=False)

# flower pots by the steps
for sgn in (-1, 1):
    px, py = sgn * 3.1, -8.4
    B.cyl(POT, (px, py, 0.5), 0.45, 0.8, seg=12, r2=0.55)
    for k in range(7):
        a = k / 7 * math.tau
        B.ball(R.choice([FLR, FLY, LEAF, LEAF]), (px + math.cos(a) * 0.3, py + math.sin(a) * 0.3, 1.05 + R.uniform(0, .2)),
               0.22, seg=6)

# a weapon rack and training dummy on the right of the plaza
B.push(Matrix.Translation((10.4, -7.6, 0.22)) @ Matrix.Rotation(-0.5, 4, "Z"))
for sgn in (-1, 1):
    B.box(TIMBER, (sgn * 1.1, 0, 0.9), (0.18, 0.18, 1.8))
B.box(TIMBER, (0, 0, 1.6), (2.5, 0.16, 0.16))
B.box(TIMBER, (0, 0, 0.5), (2.5, 0.16, 0.16))
for k in range(4):
    B.cyl(TIMBER, (-0.75 + k * 0.5, 0.05, 1.7), 0.05, 3.2, seg=6, rot=(0.08, 0, 0))
    B.cyl(IRON, (-0.75 + k * 0.5, 0.18, 3.4), 0.1, 0.45, seg=6, r2=0.0)
B.pop()
B.push(Matrix.Translation((-10.6, -7.8, 0.22)))
B.cyl(TIMBER_D, (0, 0, 1.0), 0.1, 2.0, seg=6)
B.ball(HAY, (0, 0, 1.6), 0.45, scale=(1, 0.8, 1.3), seg=10)
B.box(TIMBER, (0, 0, 1.9), (1.8, 0.12, 0.12))
B.ball(SACK, (0, 0, 2.45), 0.32, seg=10)
B.pop()

# ------------------------------------------------------------------ meshes
bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene

pal_img = bpy.data.images.new("fb_palette", GRID * CELL, GRID * CELL, alpha=False)
px = [0.0] * (GRID * CELL * GRID * CELL * 4)
for i, (r, g, b) in enumerate(PAL):
    gx, gy = i % GRID, i // GRID
    for yy in range(CELL):
        for xx in range(CELL):
            X, Y = gx * CELL + xx, (GRID - 1 - gy) * CELL + yy
            k = (Y * GRID * CELL + X) * 4
            px[k:k + 4] = [r / 255, g / 255, b / 255, 1.0]
pal_img.pixels = px
pal_path = os.path.join(OUT, "fb_palette.png")
pal_img.filepath_raw = pal_path
pal_img.file_format = "PNG"
pal_img.save()


def palette_material():
    m = bpy.data.materials.new("FB_Palette")
    m.use_nodes = True
    nt = m.node_tree
    bsdf = nt.nodes["Principled BSDF"]
    bsdf.inputs["Roughness"].default_value = 0.85
    tex = nt.nodes.new("ShaderNodeTexImage")
    tex.image = pal_img
    tex.interpolation = "Closest"
    nt.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
    return m


def flat_material(name, rgb, rough=0.8):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (*[(c / 255) ** 2.2 for c in rgb], 1)
    b.inputs["Roughness"].default_value = rough
    return m


PALM = palette_material()
TEAM_MAIN = flat_material("FB_TeamMain", (63, 114, 217))
TEAM_DARK = flat_material("FB_TeamDark", (40, 78, 160))

objects = {}
for name, bm in B.meshes.items():
    uv = bm.loops.layers.uv.new("UVMap")
    for f in bm.faces:
        for e in f.edges:
            if len(e.link_faces) == 2:
                if e.link_faces[0].normal.angle(e.link_faces[1].normal, 0) > math.radians(38):
                    e.smooth = False
            else:
                e.smooth = False
        if name != "Team":
            u, v = swatch_uv(f.material_index)
            for lp in f.loops:
                lp[uv].uv = (u, v)
            f.material_index = 0
        else:
            for lp in f.loops:
                lp[uv].uv = (0.5, 0.5)
    me = bpy.data.meshes.new("TownHall_" + name)
    bm.to_mesh(me)
    bm.free()
    if name == "Team":
        me.materials.append(TEAM_MAIN)
        me.materials.append(TEAM_DARK)
    else:
        me.materials.append(PALM)
    ob = bpy.data.objects.new("TownHall_" + name, me)
    scene.collection.objects.link(ob)
    objects[name] = ob
    me.calc_loop_triangles()
    print(f"{ob.name}: {len(me.loop_triangles)} triangles")

# ------------------------------------------------------------------ export (only the model)
bpy.ops.object.select_all(action="DESELECT")
for ob in objects.values():
    ob.select_set(True)
bpy.context.view_layer.objects.active = objects["Hall"]
bpy.ops.export_scene.fbx(filepath=os.path.join(OUT, "TownHall.fbx"), use_selection=True, path_mode="COPY",
                         embed_textures=True, mesh_smooth_type="FACE", axis_forward="-Z", axis_up="Y",
                         apply_scale_options="FBX_SCALE_UNITS")
bpy.ops.export_scene.gltf(filepath=os.path.join(OUT, "TownHall.glb"), export_format="GLB", use_selection=True)

# ------------------------------------------------------------------ preview scene
WORLD_OBJS = []


def preview_mesh(name, build, mat):
    bm = bmesh.new()
    build(bm)
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    for p in me.polygons:
        p.use_smooth = True
    me.materials.append(mat)
    ob = bpy.data.objects.new(name, me)
    scene.collection.objects.link(ob)
    return ob


# ground like Roblox terrain grass: two greens with noise and a fine bump
g = bpy.data.materials.new("Ground")
g.use_nodes = True
nt = g.node_tree
bsdf = nt.nodes["Principled BSDF"]
bsdf.inputs["Roughness"].default_value = 0.95
noise = nt.nodes.new("ShaderNodeTexNoise")
noise.inputs["Scale"].default_value = 0.08
ramp = nt.nodes.new("ShaderNodeValToRGB")
ramp.color_ramp.elements[0].color = ((86 / 255) ** 2.2, (118 / 255) ** 2.2, (52 / 255) ** 2.2, 1)
ramp.color_ramp.elements[1].color = ((132 / 255) ** 2.2, (156 / 255) ** 2.2, (70 / 255) ** 2.2, 1)
nt.links.new(noise.outputs["Fac"], ramp.inputs["Fac"])
fine = nt.nodes.new("ShaderNodeTexNoise")
fine.inputs["Scale"].default_value = 18.0
mix = nt.nodes.new("ShaderNodeMix")
mix.data_type = "RGBA"
mix.inputs["Factor"].default_value = 0.25
nt.links.new(ramp.outputs["Color"], mix.inputs["A"])
nt.links.new(fine.outputs["Color"], mix.inputs["B"])
nt.links.new(mix.outputs["Result"], bsdf.inputs["Base Color"])
bump = nt.nodes.new("ShaderNodeBump")
bump.inputs["Strength"].default_value = 0.35
nt.links.new(fine.outputs["Fac"], bump.inputs["Height"])
nt.links.new(bump.outputs["Normal"], bsdf.inputs["Normal"])
preview_mesh("Ground", lambda bm: bmesh.ops.create_grid(bm, x_segments=1, y_segments=1, size=160), g)

dirt = flat_material("Dirt", (150, 118, 82), 1.0)
preview_mesh("Road", lambda bm: bmesh.ops.create_cube(bm, size=1, matrix=Matrix.Translation((0, -30, 0.0))
                                                      @ Matrix.Diagonal((5.5, 34, 0.12, 1))), dirt)

TREE_COLS = [(228, 139, 60), (233, 184, 74), (201, 87, 59), (121, 163, 74), (214, 160, 63)]
tree_mats = [flat_material(f"Leaf{i}", c, 0.9) for i, c in enumerate(TREE_COLS)]
trunk = flat_material("Trunk", (107, 74, 50))
pine_mat = flat_material("Pine", (47, 107, 86))
TR = random.Random(5)


def blob_tree(x, y, s):
    m = TR.choice(tree_mats)

    def build(bm):
        for (ox, oy, oz, r) in [(0, 0, 4.6, 3.0), (1.9, 0.6, 4.0, 2.2), (-1.3, -0.4, 6.0, 2.0), (-1.6, 1.3, 3.9, 1.7)]:
            bmesh.ops.create_uvsphere(bm, u_segments=14, v_segments=10, radius=r * s,
                                      matrix=Matrix.Translation((x + ox * s, y + oy * s, oz * s)))
    preview_mesh("Tree", build, m)
    preview_mesh("Trunk", lambda bm: bmesh.ops.create_cone(bm, cap_ends=True, segments=8, radius1=0.5 * s,
                                                           radius2=0.4 * s, depth=3 * s,
                                                           matrix=Matrix.Translation((x, y, 1.5 * s))), trunk)


def pine(x, y, s):
    def build(bm):
        for (r, h, z) in [(3.2, 4.6, 1.6), (2.6, 4.0, 4.0), (1.8, 3.4, 6.2)]:
            bmesh.ops.create_cone(bm, cap_ends=True, segments=12, radius1=r * s, radius2=0, depth=h * s,
                                  matrix=Matrix.Translation((x, y, (z + h / 2) * s)))
    preview_mesh("Pine", build, pine_mat)


for i in range(70):
    a = TR.uniform(0, math.tau)
    d = TR.uniform(21, 46)
    x, y = math.cos(a) * d, math.sin(a) * d * 0.9 + 6
    if abs(x) < 7 and y < -10:
        continue  # keep the road open
    ang = math.degrees(math.atan2(y, x)) % 360
    if 190 < ang < 320 and d < 40:
        continue  # keep the view from the cameras open
    if TR.random() < 0.3:
        pine(x, y, TR.uniform(0.9, 1.3))
    else:
        blob_tree(x, y, TR.uniform(0.85, 1.3))

# light: warm afternoon sun and a sky fill
sun = bpy.data.lights.new("Sun", "SUN")
sun.energy = 4.2
sun.angle = math.radians(4)
sun.color = (1.0, 0.92, 0.8)
sob = bpy.data.objects.new("Sun", sun)
sob.rotation_euler = (math.radians(48), 0, math.radians(-38))
scene.collection.objects.link(sob)
world = bpy.data.worlds.new("World")
world.use_nodes = True
world.node_tree.nodes["Background"].inputs["Color"].default_value = (0.42, 0.56, 0.75, 1)
world.node_tree.nodes["Background"].inputs["Strength"].default_value = 1.1
scene.world = world

scene.render.engine = "CYCLES"
scene.cycles.device = "CPU"
scene.cycles.samples = 24 if FAST else 96
scene.cycles.use_denoising = True
scene.view_settings.view_transform = "Standard"
scene.view_settings.exposure = 0.0
scene.render.resolution_x = 1600
scene.render.resolution_y = 1000
scene.render.resolution_percentage = 50 if FAST else 100

cam_data = bpy.data.cameras.new("Cam")
cam = bpy.data.objects.new("Cam", cam_data)
scene.collection.objects.link(cam)
scene.camera = cam


def shoot(name, loc, target, lens):
    cam.location = loc
    d = Vector(target) - Vector(loc)
    cam.rotation_euler = d.to_track_quat("-Z", "Y").to_euler()
    cam_data.lens = lens
    scene.render.filepath = os.path.join(OUT, name + ".png")
    bpy.ops.render.render(write_still=True)
    print("rendered", name)


views = sys.argv[sys.argv.index("--views") + 1].split(",") if "--views" in sys.argv else ["close", "rts", "red"]
if "close" in views:
    shoot("townhall_close", (-27, -36, 21), (0, -2, 7.5), 40)
if "rts" in views:
    shoot("townhall_rts", (-16, -62, 66), (0, -4, 3), 35)
if "red" in views:
    TEAM_MAIN.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (
        *[(c / 255) ** 2.2 for c in (212, 74, 58)], 1)
    TEAM_DARK.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (
        *[(c / 255) ** 2.2 for c in (160, 48, 40)], 1)
    shoot("townhall_red", (30, -30, 26), (0, 0, 8), 40)
