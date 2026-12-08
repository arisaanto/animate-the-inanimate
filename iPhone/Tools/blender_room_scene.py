# Aris's ground floor in Blender, built from the RoomPlan scan (walls, floor, positions) and dressed by hand from the
# photos in Portfolio/photos-2026-12-05 (furniture shapes, colours, the decor on the orange cabinet). Style: the
# ED-simulation render on arisaanto.github.io (pale, see-through walls, small figures, soft light).
#
# Run:  Blender -b -P blender_room_scene.py -- scene.json out.png <t seconds> <angle|top>
# scene.json: the scan items, the floor polygon, the figurine starting spots, and a take's poses (already aligned to
# the scan frame), moves and lines. Coordinates in scene.json are ARKit (x right, y up, z towards the viewer);
# Blender is z up, so a point (x, y, z) becomes (x, -z, y).
import bpy, bmesh, json, sys, math
from mathutils import Matrix, Vector

args = sys.argv[sys.argv.index("--") + 1:]
data = json.load(open(args[0])); out = args[1]
T_SHOW = float(args[2]) if len(args) > 2 else 230.0
VIEW = args[3] if len(args) > 3 else 'angle'
ROT = data.get('rot', 0.0)

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
C = Matrix(((1, 0, 0, 0), (0, 0, -1, 0), (0, 1, 0, 0), (0, 0, 0, 1)))
FLOOR = -1.075          # ARKit height of the floor (sofa, table and cabinet bottoms agree)
WALL_H = 2.45

def B(x, z, h=0.0):     # ARKit floor point + height above the floor -> Blender
    return Vector((x, -z, FLOOR + h))

# ---------- materials ----------
def lin(h):
    h = h.lstrip('#'); return tuple(((int(h[i:i + 2], 16) / 255) ** 2.2) for i in (0, 2, 4))

def mat(name, hexcol, alpha=1.0, rough=0.55, metal=0.0, emit=0.0):
    m = bpy.data.materials.new(name); m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (*lin(hexcol), 1)
    b.inputs["Roughness"].default_value = rough; b.inputs["Metallic"].default_value = metal
    if emit:
        b.inputs["Emission Color"].default_value = (*lin(hexcol), 1); b.inputs["Emission Strength"].default_value = emit
    if alpha < 1:
        b.inputs["Alpha"].default_value = alpha
        try: m.surface_render_method = 'BLENDED'
        except Exception: m.blend_method = 'BLEND'
    return m

def plank_material(px=2048, tile=4.0):
    """The wooden floor (photo 6 Dec): long warm-brown boards, about 12.5 cm wide, lengths staggered from row to row,
    each board its own tone with a faint grain along it and a thin dark joint all round. Drawn with numpy as a
    seamless 4 m tile; mapped in plan and turned with the walls, so the boards run along the long walls."""
    import numpy as np
    rng = np.random.default_rng(11)
    ppm = px / tile; rows = 32; rh = px // rows
    tones = [np.array(c) for c in ((0.55, 0.40, 0.29), (0.51, 0.37, 0.27), (0.58, 0.43, 0.31), (0.48, 0.35, 0.25),
                                   (0.60, 0.45, 0.33), (0.53, 0.39, 0.28))]
    img = np.zeros((px, px, 3)); xs_ = np.arange(px)
    for r in range(rows):
        y0 = r * rh; x = int(rng.uniform(0, px))
        cuts = []
        while len(cuts) == 0 or (cuts[-1] - cuts[0]) < px:
            cuts.append(x); x += int(rng.uniform(1.0, 2.3) * ppm)
        for a, b in zip(cuts[:-1], cuts[1:]):
            col = tones[rng.integers(len(tones))] * rng.uniform(0.95, 1.05)
            idx = np.arange(a, b) % px
            grain = 1 + 0.035 * np.sin(np.arange(b - a) / rng.uniform(8, 30) + rng.uniform(0, 6))[:, None]
            for yy_ in range(y0, y0 + rh):
                streak = 1 + 0.03 * math.sin(yy_ * rng.uniform(0.3, 0.9))
                img[yy_, idx] = col * grain * streak
            img[y0:y0 + rh, a % px] = col * 0.55                       # end joint
        img[y0, :] *= 0.6                                              # long joint
    im = bpy.data.images.new('planks', px, px)
    rgba = np.concatenate([np.clip(img, 0, 1), np.ones((px, px, 1))], axis=2)
    im.pixels.foreach_set(rgba.astype(np.float32).ravel())
    m = bpy.data.materials.new('planks'); m.use_nodes = True; nt = m.node_tree
    bsdf = nt.nodes['Principled BSDF']; bsdf.inputs['Roughness'].default_value = 0.45
    tex = nt.nodes.new('ShaderNodeTexImage'); tex.image = im
    coord = nt.nodes.new('ShaderNodeTexCoord'); mp = nt.nodes.new('ShaderNodeMapping')
    nt.links.new(coord.outputs['Object'], mp.inputs['Vector'])
    mp.inputs['Scale'].default_value = (1 / tile, 1 / tile, 1)
    nt.links.new(mp.outputs['Vector'], tex.inputs['Vector']); nt.links.new(tex.outputs['Color'], bsdf.inputs['Base Color'])
    return m, mp

def floral_material(px=1024, tile=0.6):
    """The dining table's cloth: a seamless floral print (big leaves in greens, coral, orange, pink and yellow blooms
    on cream), drawn here with numpy so no image file is needed. Matches the cloth in dining-table.jpg in kind."""
    import numpy as np
    rng = np.random.default_rng(7)
    img = np.ones((px, px, 3)) * np.array([0.96, 0.93, 0.88])
    yy, xx = np.mgrid[0:px, 0:px]
    def ellipse(cx, cy, a, b, th, col):
        for dx in (-px, 0, px):
            for dy in (-px, 0, px):
                X, Y = xx - (cx + dx), yy - (cy + dy)
                u = X * math.cos(th) + Y * math.sin(th); v = -X * math.sin(th) + Y * math.cos(th)
                img[(u / a) ** 2 + (v / b) ** 2 <= 1] = col
    hx = lambda h: np.array([int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)])
    greens = [hx(c) for c in ('3f6b3c', '5f8f4e', '86ad6c', '2d4f33', 'a3c08a')]
    blooms = [hx(c) for c in ('e8693a', 'f29a4a', 'e05a78', 'd8433a', 'f4c04e', 'f6b7a0')]
    for _ in range(70):   # leaves first
        ellipse(rng.uniform(0, px), rng.uniform(0, px), rng.uniform(40, 120), rng.uniform(10, 30), rng.uniform(0, math.pi),
                greens[rng.integers(len(greens))])
    for _ in range(26):   # then flowers: five or six petals round a darker heart
        cx, cy, r = rng.uniform(0, px), rng.uniform(0, px), rng.uniform(18, 42)
        col = blooms[rng.integers(len(blooms))]; n = int(rng.integers(5, 7)); th0 = rng.uniform(0, math.pi)
        for k in range(n):
            th = th0 + 2 * math.pi * k / n
            ellipse(cx + r * 0.75 * math.cos(th), cy + r * 0.75 * math.sin(th), r * 0.75, r * 0.42, th, col)
        ellipse(cx, cy, r * 0.32, r * 0.32, 0, col * 0.55)
    im = bpy.data.images.new('floral', px, px)
    rgba = np.concatenate([img, np.ones((px, px, 1))], axis=2)   # sRGB values in a byte image (sRGB colour space)
    im.pixels.foreach_set(rgba.astype(np.float32).ravel())
    m = bpy.data.materials.new('floral'); m.use_nodes = True; nt = m.node_tree
    bsdf = nt.nodes['Principled BSDF']; bsdf.inputs['Roughness'].default_value = 0.85
    tex = nt.nodes.new('ShaderNodeTexImage'); tex.image = im; tex.projection = 'BOX'; tex.projection_blend = 0.2
    coord = nt.nodes.new('ShaderNodeTexCoord'); mp = nt.nodes.new('ShaderNodeMapping')
    nt.links.new(coord.outputs['Object'], mp.inputs['Vector'])
    mp.inputs['Scale'].default_value = (1.95 / tile, 0.95 / tile, 0.28 / tile)   # cloth size / tile size: no stretching
    nt.links.new(mp.outputs['Vector'], tex.inputs['Vector']); nt.links.new(tex.outputs['Color'], bsdf.inputs['Base Color'])
    return m

M = dict(
    wall=mat('wall', 'eef2f2', 0.22, 0.3), wallTop=mat('wallTop', 'c9d6d8'), floor=mat('floor', 'b8834f', 1, 0.45),
    rug=mat('rug', 'e9e4da', 1, 0.9), orange=mat('orange', 'e2541c', 1, 0.3), purple=mat('purple', '5e5680', 1, 0.85),
    grey=mat('grey', 'a9a8a6', 1, 0.85), white=mat('white', 'f5f4f0', 1, 0.35), black=mat('black', '26272a', 1, 0.5),
    steel=mat('steel', '8d9196', 1, 0.3, 0.8), glass=mat('glass', 'd8ecef', 0.35, 0.05), cloth=mat('cloth', 'f1e2cf', 1, 0.8),
    leaf=mat('leaf', '6f8f5a'), flower=mat('flower', 'e08a4a'), curtain=mat('curtain', 'd9d6cf', 0.85, 0.9),
    lamp=mat('lamp', 'fff6e0', 1, 0.4, 0, 2.5), blue=mat('blue', '2d4fd6', 1, 0.3), cream=mat('cream', 'efe6cf'),
    lavender=mat('lavender', '6f6585'), vaseBlue=mat('vaseBlue', '2f4f9e', 0.6, 0.05), straw=mat('straw', 'c9a46a'), zebraW=mat('zebraW', 'f2f2f2'),
    candleA=mat('candleA', 'd98a5a'), candleB=mat('candleB', 'e7c27a'), pewter=mat('pewter', 'a7adb4', 1, 0.3, 0.7),
    bronze=mat('bronze', '7a4a26', 1, 0.35, 0.6), aris=mat('aris', '2f6fb0'), skin=mat('skin', 'd9a77f'),
    path=mat('path', '2f6fb0', 0.6), ring=mat('ring', 'ff7a2f', 0.7, 0.4, 0, 1.0), pin=mat('pin', 'ff7a2f', 1, 0.4, 0, 0.6),
    pinSilver=mat('pinSilver', '7d8a99', 1, 0.4, 0, 0.3), pinBronze=mat('pinBronze', 'b8742f', 1, 0.4, 0, 0.3),
    stair=mat('stair', 'fbfbf8', 0.9, 0.4), cushionA=mat('cushionA', '8c4a74'), cushionB=mat('cushionB', 'd2a13a'),
    throw=mat('throw', 'b88276'), dark=mat('dark', '3a3b3e', 1, 0.4), wood=mat('wood', 'c79a63'),
    kRug=mat('kRug', '8a8f94', 1, 0.95), kRugStripe=mat('kRugStripe', 'd8d2c4', 1, 0.95), tv=mat('tv', '111214', 1, 0.2), frame=mat('frame', 'cfc8b8'),
)

def box(center, size, material, rot_z=0.0, name='box', bevel=0.0):
    bpy.ops.mesh.primitive_cube_add(size=1, location=center)
    o = bpy.context.object; o.name = name; o.scale = size; o.rotation_euler = (0, 0, rot_z)
    o.data.materials.append(material)
    if bevel:
        mod = o.modifiers.new('bevel', 'BEVEL'); mod.width = bevel; mod.segments = 3
    return o

def cyl(center, r, h, material, name='cyl', verts=24):
    bpy.ops.mesh.primitive_cylinder_add(radius=r, depth=h, location=center, vertices=verts)
    o = bpy.context.object; o.name = name; o.data.materials.append(material); return o

def sphere(center, r, material, name='sphere'):
    bpy.ops.mesh.primitive_uv_sphere_add(radius=r, location=center, segments=24, ring_count=12)
    o = bpy.context.object; o.name = name; o.data.materials.append(material); bpy.ops.object.shade_smooth(); return o

def cone(center, r1, r2, h, material, name='cone'):
    bpy.ops.mesh.primitive_cone_add(radius1=r1, radius2=r2, depth=h, location=center, vertices=24)
    o = bpy.context.object; o.name = name; o.data.materials.append(material); return o

def ar_matrix(T): return Matrix([T[0:4], T[4:8], T[8:12], T[12:16]]).transposed()

def yaw_of(T):  # rotation about the vertical axis of a scan item, in Blender
    m = C @ ar_matrix(T); return math.atan2(m[1][0], m[0][0])

def lounge_chair(x, z, face):
    """The black lounge chair by the balcony doors (photo 5 Dec): a dark mesh seat that curves up into a tall
    reclined back, on a bent black wooden frame. `face` is the Blender angle the chair faces."""
    fw = Vector((math.cos(face), math.sin(face), 0)); sd = Vector((-fw.y, fw.x, 0))
    def part(off_f, off_s, h, size, pitch, name):
        o = box(B(x, z, h) + fw * off_f + sd * off_s, size, M['black'], 0, name)
        o.rotation_euler = (0, pitch, face); return o
    part(0.05, 0, 0.36, (0.5, 0.6, 0.03), math.radians(10), 'chair seat')         # dips towards the back
    part(-0.27, 0, 0.66, (0.04, 0.6, 0.62), math.radians(-18), 'chair back')      # reclined back
    part(-0.2, 0, 0.32, (0.14, 0.6, 0.03), math.radians(-50), 'chair curve')      # where seat bends into back
    for side in (-0.29, 0.29):                                                    # the bent frame, each side
        part(0.2, side, 0.18, (0.04, 0.035, 0.4), math.radians(-25), 'chair front leg')
        part(-0.2, side, 0.17, (0.04, 0.035, 0.38), math.radians(30), 'chair back leg')
        part(0.0, side, 0.33, (0.55, 0.035, 0.04), math.radians(10), 'chair rail')

items = data['items']
def first(cat, near=None):
    cands = [i for i in items if i['cat'] == cat]
    if near: cands.sort(key=lambda i: (i['T'][12] - near[0]) ** 2 + (i['T'][14] - near[1]) ** 2)
    return cands[0] if cands else None

# ---------- floor (the scan's polygon) and walls ----------
fl = data['floor']; Fm = ar_matrix(fl['T'])
corners = [Fm @ Vector((c[0], c[1], c[2], 1)) for c in fl['corners']]
mesh = bpy.data.meshes.new('floor'); bm = bmesh.new()
vs = [bm.verts.new((c.x, -c.z, FLOOR - 0.002)) for c in corners]; f = bm.faces.new(vs); f.normal_update()
if f.normal.z < 0: f.normal_flip()
bm.to_mesh(mesh); bm.free()
fo = bpy.data.objects.new('floor', mesh); scene.collection.objects.link(fo); mesh.materials.append(M['floor'])
sol = fo.modifiers.new('solid', 'SOLIDIFY'); sol.thickness = 0.12; sol.offset = -1.0

xs, zs = [c.x for c in corners], [c.z for c in corners]
for i in items:
    if i['kind'] != 'wall': continue
    T = i['T']; w = i['dims'][0]; c = Vector((T[12], T[13], T[14])); yaw = yaw_of(T)
    h = 1.3 if VIEW == 'angle' else 0.25
    box(B(c.x, c.z, h / 2), (w + 0.1, 0.1, h), M['wall'], yaw, 'wall')
    box(B(c.x, c.z, h + 0.01), (w + 0.1, 0.1, 0.02), M['wallTop'], yaw, 'wallTop')

west = min(xs) + 0.08

# Squaring furniture to the walls. The scan's walls are all turned the same small angle off the axes (-1.2 deg in
# Blender, the room's own rectilinear frame), while the furniture below is laid out along the axes. Each group is
# therefore built, then turned by that angle about the point where it meets its wall, so it lines up with the wall
# and stays touching it there. Pieces placed with a scan item's own rotation (dining table, armchair, fridge) and
# the glazing (built along the walls) are already aligned and left alone.
def _off(yaw): return ((math.degrees(yaw) + 45) % 90) - 45
_ws = [(i['dims'][0], _off(yaw_of(i['T']))) for i in items if i['kind'] == 'wall']
_ws = [(w, a) for (w, a) in _ws if abs(a) < 5]                       # the slanted east wall is not rectilinear
WALL_YAW = math.radians(sum(w * a for w, a in _ws) / sum(w for w, _ in _ws))
def mark(): bpy.context.view_layer.update(); return set(o.name for o in scene.objects)
_pm, _pmap = plank_material(); _pmap.inputs['Rotation'].default_value = (0, 0, -WALL_YAW)   # boards along the walls
fo.data.materials[0] = _pm
def square_to_walls(before, pivot_xz):
    bpy.context.view_layer.update()
    P = B(*pivot_xz); R = Matrix.Translation(P) @ Matrix.Rotation(WALL_YAW, 4, 'Z') @ Matrix.Translation(-P)
    for o in scene.objects:
        if o.name not in before: o.matrix_world = R @ o.matrix_world

# ---------- living room ----------
# Rug, coffee table with the blue bowl, purple L couch with cushions and a throw.
_g = mark()
cof = first('table', (-4.73, 2.58)); cx, cz = cof['T'][12], cof['T'][14]
box(B(cx - 0.3, cz + 0.2, 0.005), (3.0, 2.6, 0.01), M['rug'], 0, 'rug')
# The coffee table (photo 6 Dec): a white top with softly rounded corners, a matching shelf below, and a bent steel
# frame on two opposite sides (posts at the corners joined by a runner on the floor). On it: the wide-rimmed blue
# bowl with the painted wooden ball on its stand, a celadon leaf dish in one corner and two remotes by the other.
def rounded_slab(x, z, size, rad, h0, thick, m, name, n=8):
    hw = size / 2 - rad; pts = []
    for (qx, qz, a0) in ((hw, hw, 0), (-hw, hw, 90), (-hw, -hw, 180), (hw, -hw, 270)):
        for k in range(n + 1):
            a_ = math.radians(a0 + 90 * k / n); pts.append((x + qx + rad * math.cos(a_), z + qz + rad * math.sin(a_)))
    me = bpy.data.meshes.new(name); bm = bmesh.new()
    vs = [bm.verts.new((px_, -pz_, FLOOR + h0)) for (px_, pz_) in pts]
    f = bm.faces.new(vs); f.normal_update()
    if f.normal.z < 0: f.normal_flip()
    bm.to_mesh(me); bm.free()
    o = bpy.data.objects.new(name, me); scene.collection.objects.link(o); me.materials.append(m)
    sd_ = o.modifiers.new('t', 'SOLIDIFY'); sd_.thickness = thick; sd_.offset = 1
    return o
rounded_slab(cx, cz, 1.0, 0.1, 0.365, 0.035, M['white'], 'coffee top')
rounded_slab(cx, cz, 0.9, 0.08, 0.13, 0.025, M['white'], 'coffee shelf')
for side in (-1, 1):                                                 # steel frames on the north and south sides
    zf = cz + side * 0.47
    for xf in (cx - 0.44, cx + 0.44):
        cyl(B(xf, zf, 0.19), 0.011, 0.36, M['steel'], 'frame post')
    box(B(cx, zf, 0.012), (0.88, 0.03, 0.012), M['steel'], 0, 'frame runner')
    box(B(cx, zf, 0.355), (0.88, 0.025, 0.012), M['steel'], 0, 'frame rail')
BLUE = mat('bowlBlue', '1f3f9e', 1, 0.45); BLUE_IN = mat('bowlBlueIn', '17307a', 1, 0.5)
cone(B(cx, cz, 0.43), 0.11, 0.2, 0.06, BLUE, 'bowl')
cyl(B(cx, cz, 0.461), 0.105, 0.004, BLUE_IN, 'bowl well')
cyl(B(cx, cz, 0.5), 0.008, 0.09, M['black'], 'ball stand')
sphere(B(cx, cz, 0.53), 0.055, mat('ballWood', 'e9d8bd', 1, 0.7), 'painted ball')
for k in range(9):                                                   # the ball's black painted marks
    th_ = 2 * math.pi * k / 9; ph_ = (0.35 + 0.3 * (k % 3)) * math.pi
    sphere(B(cx, cz, 0.53) + Vector((math.sin(ph_) * math.cos(th_), math.sin(ph_) * math.sin(th_), math.cos(ph_))) * 0.052,
           0.012, M['black'], 'ball mark')
lf = sphere(B(cx - 0.37, cz - 0.37, 0.41), 1.0, mat('celadon', 'a9d3c6', 1, 0.3), 'leaf dish')
lf.scale = (0.08, 0.055, 0.015); lf.rotation_euler = (0, 0, 0.6)
box(B(cx + 0.33, cz + 0.27, 0.407), (0.045, 0.2, 0.012), M['black'], 0, 'remote')
box(B(cx + 0.27, cz + 0.33, 0.407), (0.045, 0.15, 0.012), M['black'], 0, 'remote')
square_to_walls(_g, (cx, cz))   # coffee table, its rug and the bowl

# Inner faces of the living room's north wall (it runs from z 4.37 at the west wall to 4.45 at the bathroom wall).
north = 4.37 - 0.05; north_e = 4.45 - 0.05
# The Guitarist's glass side table sits in the corner by the bathroom wall (x = -3.05), a small strip of floor showing.
gt = data['figurines']['guitarist']; gx, gz = gt[0], gt[2]
top = gt[1] - FLOOR
GT = 0.66                                   # table size (a little larger than draft 3)
tx_, tz_ = -3.05 - 0.05 - 0.05 - GT / 2, north_e - 0.05 - GT / 2
_g = mark()
# The side table (photo 6 Dec): a clear glass top set in a black square steel frame, four square legs and a second
# square of rails near the floor. On it, from the corner out: the lamp (black ring base round a steel disc, steel rod,
# tapered white shade), a silver wire model ship against the front of the lamp base, the tall glass vase (blue at the
# foot) of dried lavender by the wall, and a white clock radio on the couch side, its cable running down.
SIDE = (tx_, tz_, top)
def T_(u, v, h): return B(tx_ + u, tz_ + v, h)
box(T_(0, 0, top - 0.008), (GT - 0.03, GT - 0.03, 0.01), M['glass'], 0, 'glass top')
for hh in (top - 0.0125, 0.1):                                    # top frame and the low rails
    for k in (-1, 1):
        box(T_(k * (GT / 2 - 0.0125), 0, hh), (0.025, GT, 0.025), M['black'], 0, 'table frame')
        box(T_(0, k * (GT / 2 - 0.0125), hh), (GT, 0.025, 0.025), M['black'], 0, 'table frame')
for dx in (-GT / 2 + 0.0125, GT / 2 - 0.0125):
    for dz in (-GT / 2 + 0.0125, GT / 2 - 0.0125): box(T_(dx, dz, top / 2), (0.025, 0.025, top), M['black'], 0, 'table leg')
lu, lv = 0.15, 0.15
cyl(T_(lu, lv, top + 0.015), 0.14, 0.03, M['black'], 'lamp base', 48)
cyl(T_(lu, lv, top + 0.016), 0.085, 0.031, M['steel'], 'lamp base disc', 48)
cyl(T_(lu, lv, top + 0.22), 0.008, 0.4, M['steel'], 'lamp rod')
cone(T_(lu, lv, top + 0.52), 0.15, 0.12, 0.32, M['lamp'], 'shade')
# the wire ship, bow towards the wall side
su, sv = 0.05, 0.05
box(T_(su, sv, top + 0.04), (0.13, 0.03, 0.02), M['steel'], math.radians(30), 'ship hull', 0.008)
box(T_(su, sv, top + 0.025), (0.06, 0.015, 0.015), M['black'], math.radians(30), 'ship stand')
for f, hm in ((-0.04, 0.09), (0.0, 0.11), (0.04, 0.085)):
    mu, mv = su + f * math.cos(math.radians(30)), sv - f * math.sin(math.radians(30))
    cyl(T_(mu, mv, top + 0.05 + hm / 2), 0.0015, hm, M['steel'], 'ship mast', 6)
    for k in range(3):
        box(T_(mu, mv, top + 0.07 + k * hm / 4), (0.004, 0.05 - k * 0.01, 0.022), M['steel'], math.radians(30), 'ship sail')
# the vase and the lavender
vu, vv = 0.24, -0.05
cone(T_(vu, vv, top + 0.06), 0.04, 0.042, 0.12, M['vaseBlue'], 'vase foot')
cone(T_(vu, vv, top + 0.24), 0.042, 0.05, 0.24, M['glass'], 'vase')
cyl(T_(vu, vv, top + 0.17), 0.032, 0.32, M['straw'], 'lavender stems')
import random as _r; _r.seed(4)
for k in range(80):
    a_ = _r.uniform(0, 2 * math.pi); lean = _r.uniform(0, 0.35) ** 0.8; L_ = _r.uniform(0.2, 0.34)
    du, dv = math.cos(a_) * lean, math.sin(a_) * lean
    base_ = T_(vu + du * 0.08, vv + dv * 0.08, top + 0.33)
    d_ = Vector((du, -dv, 1)).normalized()
    st = cyl(base_ + d_ * L_ / 2, 0.0018, L_, M['straw'], 'lavender stem', 5)
    st.rotation_euler = d_.to_track_quat('Z', 'Y').to_euler()
    hd = cyl(base_ + d_ * (L_ + 0.035), 0.0045, 0.075, M['lavender'], 'lavender head', 6)
    hd.rotation_euler = st.rotation_euler
# the clock radio, its screen facing out from the north wall, a little towards the couch
cu, cv, cr = -0.08, 0.2, math.radians(-15)
box(T_(cu, cv, top + 0.055), (0.15, 0.06, 0.1), M['white'], cr, 'clock radio', 0.012)
box(T_(cu - 0.031 * math.sin(cr), cv - 0.031 * math.cos(cr), top + 0.06), (0.11, 0.004, 0.06), M['dark'], cr, 'clock screen')
box(T_(cu, cv + 0.03, top + 0.004), (0.1, 0.06, 0.008), M['steel'], cr, 'clock dock')
cyl(T_(cu + 0.02, cv + 0.07, top / 2), 0.003, top, M['dark'], 'clock cable', 6)
square_to_walls(_g, (tx_ + GT / 2, tz_ + GT / 2))   # glass table: its corner in the corner

# Purple L couch: back against the north wall, a gap to the west wall (the floor lamp stands in that corner), and
# its east arm just short of the glass table.
c_w, c_e = west + 0.42, tx_ - GT / 2 - 0.06   # west end just clear of the corner lamp's shade
sx, sw = (c_w + c_e) / 2, c_e - c_w
sz = north - 0.48                            # the back's rear face touches the wall
_g = mark()
# The couch (photo 6 Dec): an aubergine woven L on short steel feet. Two seat cushions on the long part and one long
# chaise cushion, two back cushions along the wall, an arm at the east end. A rose-tan throw with fringed ends hangs
# over the back near the middle; a mustard cushion and a multicoloured wave-pattern cushion sit in the chaise corner.
PUR = mat('couchFabric', '4b3f5c', 1, 0.95)
ch_x0, ch_x1 = c_w, c_w + 0.95                                       # the chaise, at the west end
zb, zf_ = sz + 0.475, sz - 0.475                                     # back and front of the long part
for (fx_, fz_) in ((c_w + 0.06, sz - 1.14), (ch_x1 - 0.06, sz - 1.14), (c_e - 0.06, zf_ + 0.06), (c_w + 0.06, zb - 0.06), (c_e - 0.06, zb - 0.06)):
    cyl(B(fx_, fz_, 0.04), 0.025, 0.08, M['steel'], 'couch foot')
box(B(sx, sz, 0.2), (sw, 0.95, 0.24), PUR, 0, 'couch base', 0.03)
box(B((ch_x0 + ch_x1) / 2, sz - 0.6, 0.2), (0.95, 1.2, 0.24), PUR, 0, 'chaise base', 0.03)
box(B((ch_x0 + ch_x1) / 2 + 0.01, sz - 0.6, 0.39), (0.92, 1.17, 0.14), PUR, 0, 'chaise cushion', 0.05)
seat_x0, seat_x1 = ch_x1 + 0.01, c_e - 0.2
for k in range(2):
    a_ = seat_x0 + (seat_x1 - seat_x0) * k / 2; b_ = seat_x0 + (seat_x1 - seat_x0) * (k + 1) / 2
    box(B((a_ + b_) / 2, sz - 0.08, 0.39), (b_ - a_ - 0.015, 0.78, 0.14), PUR, 0, 'seat cushion', 0.05)
mid = (c_w + c_e - 0.2) / 2
for (a_, b_) in ((c_w, mid), (mid, c_e - 0.2)):
    bk = box(B((a_ + b_) / 2, zb - 0.12, 0.6), (b_ - a_ - 0.015, 0.22, 0.42), PUR, 0, 'back cushion', 0.06)
    bk.rotation_euler = (math.radians(-8), 0, 0)
box(B(c_e - 0.1, sz, 0.45), (0.2, 0.95, 0.3), PUR, 0, 'couch arm', 0.05)
THROW = mat('throw', 'b5826a', 1, 0.9); FRINGE = mat('fringe', 'd9c8b5', 1, 0.9)
tx0 = mid - 0.25
box(B(tx0, zb - 0.12, 0.83), (0.55, 0.26, 0.015), THROW, 0, 'throw top', 0.005)
box(B(tx0, zb - 0.245, 0.66), (0.55, 0.015, 0.34), THROW, 0, 'throw drop', 0.005)
box(B(tx0, zb - 0.248, 0.485), (0.55, 0.012, 0.02), FRINGE, 0, 'throw fringe')
box(B(tx0, zb + 0.005, 0.76), (0.55, 0.012, 0.14), THROW, 0, 'throw back')
box(B(c_w + 0.3, zb - 0.28, 0.6), (0.4, 0.13, 0.4), mat('mustard', 'c39a2c', 1, 0.9), 0.15, 'cushion', 0.06)
def wave_material(px=256):
    import numpy as np
    img = np.ones((px, px, 3)) * np.array([0.93, 0.88, 0.78]); yy_, xx_ = np.mgrid[0:px, 0:px]
    cols = [np.array(c) for c in ((0.75, 0.2, 0.3), (0.2, 0.45, 0.55), (0.85, 0.6, 0.2), (0.45, 0.25, 0.45), (0.3, 0.55, 0.35))]
    for k in range(14):
        xc = k * px / 14 + 6 * np.sin(yy_ / 9.0 + k)
        img[np.abs(xx_ - xc) < 4] = cols[k % len(cols)]
    im = bpy.data.images.new('waves', px, px)
    im.pixels.foreach_set(np.concatenate([img, np.ones((px, px, 1))], axis=2).astype(np.float32).ravel())
    m = bpy.data.materials.new('waves'); m.use_nodes = True; nt = m.node_tree
    tex = nt.nodes.new('ShaderNodeTexImage'); tex.image = im; tex.projection = 'BOX'
    coord = nt.nodes.new('ShaderNodeTexCoord'); nt.links.new(coord.outputs['Generated'], tex.inputs['Vector'])
    nt.links.new(tex.outputs['Color'], nt.nodes['Principled BSDF'].inputs['Base Color'])
    nt.nodes['Principled BSDF'].inputs['Roughness'].default_value = 0.9
    return m
box(B(c_w + 0.62, zb - 0.32, 0.56), (0.5, 0.13, 0.32), wave_material(), -0.25, 'cushion', 0.05)
square_to_walls(_g, (sx, north))   # couch: its back along the north wall

# Grey armchair (orientation from the scan), black chair, two floor lamps, curtains on the west wall.
arm = first('sofa', (-3.58, 1.44)); ay = yaw_of(arm['T']); ax_, az_ = arm['T'][12], arm['T'][14]
# The armchair (photo 5 Dec): a grey woven tub chair whose arms and back run round at one height, slab sides
# with piped edges, a thick seat cushion, a loose back cushion and the orange one, all on a thin steel sled base.
# Local frame: x across, y to the back (front is -y).
fab = mat('fabric', '9a9896', 1, 0.97)
def ac(xl, yl, h, size, m, name, tilt=0.0, spin=0.0, bev=0.03):
    off = Vector((xl, yl, 0)); off.rotate(Matrix.Rotation(ay, 3, 'Z'))
    o = box(B(ax_, az_, h) + off, size, m, ay + spin, 'armchair ' + name, bev); o.rotation_euler = (tilt, 0, ay + spin)
    return o
for sx_ in (-0.35, 0.35):
    ac(sx_, 0.0, 0.37, (0.12, 0.8, 0.5), fab, 'side', bev=0.035)                 # arm and side in one slab
    ac(sx_, 0.0, 0.015, (0.025, 0.74, 0.02), M['steel'], 'sled', bev=0)           # the sled runner
    for yy in (-0.33, 0.33): ac(sx_, yy, 0.07, (0.02, 0.02, 0.11), M['steel'], 'sled post', bev=0)
ac(0, 0.34, 0.37, (0.82, 0.12, 0.5), fab, 'back', bev=0.035)
ac(0, -0.02, 0.22, (0.58, 0.66, 0.2), fab, 'base', bev=0.02)
ac(0, -0.04, 0.38, (0.58, 0.64, 0.13), fab, 'seat cushion', bev=0.04)
ac(0, 0.21, 0.6, (0.5, 0.13, 0.36), fab, 'back cushion', tilt=-0.25, bev=0.05)
ac(-0.08, 0.12, 0.6, (0.38, 0.09, 0.36), M['orange'], 'orange cushion', tilt=-0.3, spin=0.25, bev=0.05)
# The black lounge chair faces the coffee table's nearest corner, on the diagonal through it (Aris, 6 Dec 2026).
_g = mark()
blk = first('chair', (-6.0, 1.41)); bx, bz = blk['T'][12], blk['T'][14]
kx_, kz_ = cx + math.copysign(0.5, bx - cx), cz + math.copysign(0.5, bz - cz)
lounge_chair(bx, bz, math.atan2(-(kz_ - bz), kx_ - bx))
square_to_walls(_g, (cx, cz))   # turns with the coffee table, so it still faces the corner
# Floor lamps: one in the north-west corner beside the couch, one in the inside corner where the bathroom block's
# two walls meet (x = -2.09, z = 2.98; photo 5 Dec, the lamp beside the Villa Rotonda print).
for (lx, lz) in ((west + 0.2, north - 0.2), (-2.09 - 0.05 - 0.2, 2.98 - 0.05 - 0.2)):
    cyl(B(lx, lz, 0.75), 0.01, 1.5, M['steel']); cone(B(lx, lz, 1.55), 0.18, 0.14, 0.28, M['lamp'], 'floor lamp')

# ---------- the orange cabinet (stairs to the far wall) and its decor ----------
cab = first('storage', (-1.77, -0.68)); cz_ = cab['T'][14]; depth = cab['dims'][2]; ch = cab['dims'][1]
east = 0.25
# The west wall leans (x -7.03 at the north corner, -6.92 at the south). The cabinet stops short of it (Aris, 6 Dec
# 2026): from the glass, a gap where the curtain falls, the black subwoofer, a small gap, then the cabinet.
wall_face = -7.03 + 0.11 * (4.37 - cz_) / (4.37 + 1.06) + 0.07
_g = mark()
SUB_W, SUB_D, SUB_H = 0.18, 0.36, 0.42                  # a slim upright rectangle, narrow side to the room's length
sub_x = wall_face + 0.16 + SUB_W / 2
box(B(sub_x, cz_ + 0.02, SUB_H / 2 + 0.02), (SUB_W, SUB_D, SUB_H), M['black'], 0, 'subwoofer', 0.01)
west = sub_x + SUB_W / 2 + 0.03
box(B((west + east) / 2, cz_, 0.06 + ch / 2), (east - west, depth, ch), M['orange'], 0, 'orange cabinet', 0.01)
for k in range(1, 9):   # door seams
    x = west + k * (east - west) / 9
    box(B(x, cz_ + depth / 2 + 0.002, 0.06 + ch / 2), (0.008, 0.004, ch - 0.04), M['orange'])
CT = 0.06 + ch           # cabinet top above the floor
def on_cab(x, dz=0.0): return (x, cz_ - 0.05 + dz)
x, z = on_cab(west + 0.15); sphere(B(x, z, CT + 0.07), 0.07, M['lamp'], 'ball lamp')
# The dried bouquet (photo 6 Dec): a clear glass carafe (round-shouldered body, narrow neck, small lip) holding a tall
# fan of straight straw stems: feathery brown grass plumes and dried poppy pods with their little crowns.
x, z = on_cab(west + 0.45); V = B(x, z, CT)
cone(V + Vector((0, 0, 0.07)), 0.045, 0.05, 0.14, M['glass'], 'carafe body')
cone(V + Vector((0, 0, 0.175)), 0.05, 0.026, 0.07, M['glass'], 'carafe shoulder')
cone(V + Vector((0, 0, 0.235)), 0.026, 0.032, 0.05, M['glass'], 'carafe neck')
cyl(V + Vector((0, 0, 0.13)), 0.02, 0.24, M['straw'], 'bouquet stems')
plume_m = mat('plume', 'a08b7a', 1, 0.95); pod_m = mat('poppyPod', 'a98a76', 1, 0.8)
import random as _rb; _rb.seed(21)
for k in range(64):
    a_ = _rb.uniform(0, 2 * math.pi); lean = _rb.uniform(0.05, 0.42); L_ = _rb.uniform(0.18, 0.36)
    base_ = V + Vector((0, 0, 0.25)); d_ = Vector((math.cos(a_) * lean, math.sin(a_) * lean * 0.6, 1)).normalized()
    st = cyl(base_ + d_ * L_ / 2, 0.0016, L_, M['straw'], 'bouquet stem', 5); st.rotation_euler = d_.to_track_quat('Z', 'Y').to_euler()
    tip = base_ + d_ * L_
    if k % 3:                                       # a feathery grass plume
        o = sphere(tip + d_ * 0.04, 1.0, plume_m, 'grass plume'); o.scale = (0.007, 0.007, 0.055)
        o.rotation_euler = st.rotation_euler
    else:                                           # a poppy pod with its crown
        o = sphere(tip + d_ * 0.015, 1.0, pod_m, 'poppy pod'); o.scale = (0.014, 0.014, 0.017)
        o.rotation_euler = st.rotation_euler
        c_ = cyl(tip + d_ * 0.032, 0.009, 0.004, mat('poppyCrown', '7d6250', 1, 0.8), 'poppy crown', 10)
        c_.rotation_euler = st.rotation_euler
x, z = on_cab(west + 0.8)                            # the blue bowl: a deep round bowl with a pale rim
bw = sphere(B(x, z, CT + 0.1), 0.13, mat('navyBowl', '1c2a86', 1, 0.45), 'blue bowl'); bw.scale = (1, 1, 0.75)
bpy.ops.object.mode_set(mode='EDIT'); bpy.ops.mesh.select_all(action='DESELECT'); bpy.ops.object.mode_set(mode='OBJECT')
for v_ in bw.data.vertices: v_.select = v_.co.z > 0.001
bpy.ops.object.mode_set(mode='EDIT'); bpy.ops.mesh.delete(type='VERT'); bpy.ops.object.mode_set(mode='OBJECT')
sf_ = bw.modifiers.new('wall', 'SOLIDIFY'); sf_.thickness = 0.006
bpy.ops.mesh.primitive_torus_add(major_radius=0.127, minor_radius=0.004, location=B(x, z, CT + 0.1))
bpy.context.object.data.materials.append(M['cream']); bpy.context.object.name = 'blue bowl rim'
tv = first('television'); tx = tv['T'][12]
box(B(tx, cz_ - 0.12, CT + 0.04), (1.0, 0.12, 0.06), M['black'], 0, 'soundbar')
box(B(tx, cz_ - 0.16, CT + 0.42), (1.25, 0.04, 0.72), M['tv'], 0, 'tv')
# The decor east of the TV (photo 6 Dec): a remote in front of the TV; the slim black vase (flared foot, string tied
# round the neck) with three flat painted sunflowers; the zebra-striped cow walking towards the TV by the wall; then
# two candlesticks (spool-shaped holders with a cream sleeve) with shells and stones laid out between them in two
# lines that run from the wall to the front edge.
def cabp(x, f): return (x, cz_ - depth / 2 + f * depth)       # f: 0 at the wall, 1 at the front edge
def stripe_material():
    m = bpy.data.materials.new('zebraStripes'); m.use_nodes = True; nt = m.node_tree
    geo = nt.nodes.new('ShaderNodeNewGeometry'); wv = nt.nodes.new('ShaderNodeTexWave')
    wv.wave_type = 'BANDS'; wv.bands_direction = 'DIAGONAL'; wv.inputs['Scale'].default_value = 9.0
    wv.inputs['Distortion'].default_value = 6.0; wv.inputs['Detail'].default_value = 1.5
    ramp = nt.nodes.new('ShaderNodeValToRGB'); ramp.color_ramp.interpolation = 'CONSTANT'
    ramp.color_ramp.elements[0].color = (0.92, 0.9, 0.86, 1); ramp.color_ramp.elements[1].position = 0.55
    ramp.color_ramp.elements[1].color = (0.01, 0.01, 0.01, 1)
    nt.links.new(geo.outputs['Position'], wv.inputs['Vector']); nt.links.new(wv.outputs['Fac'], ramp.inputs['Fac'])
    nt.links.new(ramp.outputs['Color'], nt.nodes['Principled BSDF'].inputs['Base Color'])
    nt.nodes['Principled BSDF'].inputs['Roughness'].default_value = 0.3
    return m
def ell(center, sc, m, name, rot=(0, 0, 0)):
    o = sphere(center, 1.0, m, name); o.scale = sc; o.rotation_euler = rot; return o
x, z = cabp(tx + 0.3, 0.8); box(B(x, z, CT + 0.008), (0.19, 0.045, 0.016), M['black'], 0.15, 'remote')
# vase and sunflowers
vx, vz = cabp(tx + 0.88, 0.22)
cone(B(vx, vz, CT + 0.025), 0.045, 0.02, 0.05, M['black'], 'sunflower vase foot')
cyl(B(vx, vz, CT + 0.17), 0.017, 0.24, M['black'], 'sunflower vase')
cone(B(vx, vz, CT + 0.3), 0.017, 0.024, 0.03, M['black'], 'sunflower vase lip')
bpy.ops.mesh.primitive_torus_add(major_radius=0.019, minor_radius=0.004, location=B(vx, vz, CT + 0.13))
bpy.context.object.data.materials.append(M['cream']); bpy.context.object.name = 'vase string'
petal_m = mat('petal', 'e7a33c', 1, 0.6); heart_m = mat('flowerHeart', '5a3a22', 1, 0.7); stem_m = mat('stem', '3c4a2a', 1, 0.6)
def flat_flower(c, nrm, r, name):
    Rm = Vector((0, 0, 1)).rotation_difference(nrm.normalized()).to_matrix().to_4x4()
    for k in range(13):
        a_ = 2 * math.pi * k / 13
        pos = c + (Rm @ Vector((math.cos(a_) * r * 0.62, math.sin(a_) * r * 0.62, 0)))
        o = sphere(pos, 1.0, petal_m, name + ' petal'); o.scale = (r * 0.42, r * 0.15, 0.002)
        o.rotation_euler = (Rm @ Matrix.Rotation(a_, 4, 'Z')).to_euler()
    o = cyl(c, r * 0.3, 0.006, heart_m, name + ' heart'); o.rotation_euler = Rm.to_euler()
    top_ = B(vx, vz, CT + 0.3); d_ = c - top_
    o = cyl(top_ + d_ / 2, 0.0025, d_.length, stem_m, name + ' stem', 6); o.rotation_euler = d_.to_track_quat('Z', 'Y').to_euler()
for (du, dv, dh, r, nrm) in ((-0.03, 0.02, 0.17, 0.065, (0.3, -1.0, 0.5)), (0.06, 0.0, 0.14, 0.075, (0.5, -1.0, 0.4)),
                             (-0.08, 0.0, 0.1, 0.05, (-0.6, -1.0, 0.4))):
    flat_flower(B(vx + du, vz + dv, CT + 0.3 + dh), Vector(nrm), r, 'sunflower')
# the zebra cow, head towards the TV (-x)
zm = stripe_material(); ox, oz = cabp(tx + 1.38, 0.3); O = B(ox, oz, CT)
ell(O + Vector((0, 0, 0.115)), (0.085, 0.045, 0.045), zm, 'cow body')
ell(O + Vector((-0.08, 0, 0.13)), (0.04, 0.028, 0.035), zm, 'cow neck', (0, 0.5, 0))
ell(O + Vector((-0.115, 0, 0.14)), (0.035, 0.022, 0.024), zm, 'cow head', (0, 0.4, 0))
ell(O + Vector((-0.145, 0, 0.125)), (0.012, 0.016, 0.014), M['black'], 'cow muzzle')
for sy in (-1, 1):
    h_ = cone(O + Vector((-0.11, sy * 0.016, 0.17)), 0.004, 0.0015, 0.025, mat('horn', '6fae3a'), 'cow horn')
    h_.rotation_euler = (sy * -0.5, 0, 0)
    for lx in (-0.055, 0.055):
        cyl(O + Vector((lx, sy * 0.025, 0.04)), 0.009, 0.075, zm, 'cow leg', 8)
        cyl(O + Vector((lx, sy * 0.025, 0.006)), 0.01, 0.012, M['black'], 'cow hoof', 8)
ell(O + Vector((0.035, 0, 0.068)), (0.018, 0.016, 0.012), mat('udder', 'e9c8be'), 'cow udder')
t_ = cyl(O + Vector((0.09, 0, 0.09)), 0.003, 0.07, zm, 'cow tail', 6); t_.rotation_euler = (0, -0.25, 0)
# candlesticks
sleeve_m = mat('sleeve', 'e8dccb', 1, 0.6)
def candlestick(x, f, holder_hex, candle_hex):
    hm = mat('holder' + holder_hex, holder_hex, 1, 0.2); X, Z = cabp(x, f); P = B(X, Z, CT)
    cone(P + Vector((0, 0, 0.008)), 0.05, 0.044, 0.016, hm, 'candle holder')
    ell(P + Vector((0, 0, 0.032)), (0.036, 0.036, 0.022), hm, 'candle holder')
    cyl(P + Vector((0, 0, 0.065)), 0.018, 0.035, hm, 'candle holder')
    cyl(P + Vector((0, 0, 0.095)), 0.016, 0.03, sleeve_m, 'candle sleeve')
    cyl(P + Vector((0, 0, 0.215)), 0.011, 0.23, mat('candle' + candle_hex, candle_hex, 1, 0.7), 'candle')
candlestick(tx + 1.84, 0.55, '262c3a', 'b8664e')
candlestick(tx + 2.2, 0.22, '6e1a22', 'eaa97c')
stone_m = [mat('st' + h, h, 1, 0.8) for h in ('e6d7c1', 'a7876a', '8b968a', 'a2684b', '9b9b97', '5c6066', 'd9d2c8')]
import random as _rs; _rs.seed(11)
# The two lines of shells and stones (photo 6 Dec, re-read): in the photo they run straight down, parallel to the
# upright candles, which on the cabinet top means slanting lines: each starts by the wall just east of the navy
# candlestick and runs towards the front edge while drifting east, about 0.26 m along the cabinet over its depth.
for xs_ in (tx + 1.87, tx + 1.96):
    for k in range(9):
        f = 0.08 + 0.82 * k / 8 + _rs.uniform(-0.02, 0.02)
        X, Z = cabp(xs_ + 0.26 * (f - 0.08) / 0.82 + _rs.uniform(-0.008, 0.008), f)
        r_ = _rs.uniform(0.012, 0.019)
        o = sphere(B(X, Z, CT + r_ * 0.45), 1.0, _rs.choice(stone_m), 'stone'); o.scale = (r_ * 1.3, r_, r_ * 0.55)
        o.rotation_euler = (0, 0, _rs.uniform(0, 3.14))
# Around Alexander (photo 6 Dec), measured from him (x -0.82) at about 0.78 m per cabinet door: a black pebble-shaped
# tray with a raised rim (a lavender sachet card and two trinkets on it), a clear acrylic box of shells and stones
# against the wall, an egg-shaped snow globe with a figure inside on a white painted base, and a round white
# thermostat further east.
def pebble(x, z, h, sx, sy, thick, m, name, spin=0.0):
    o = cyl(B(x, z, h), 1.0, thick, m, name, 48)
    for v_ in o.data.vertices:
        if abs(v_.co.x) + abs(v_.co.y) < 1e-6: continue
        th = math.atan2(v_.co.y, v_.co.x); rr = 1 + 0.12 * math.cos(2 * th + 0.6) + 0.08 * math.cos(3 * th - 0.4)
        v_.co.x *= rr * sx; v_.co.y *= rr * sy
    o.rotation_euler = (0, 0, spin); return o
x, z = cabp(-1.92, 0.5)
pebble(x, z, CT + 0.008, 0.19, 0.13, 0.016, M['black'], 'tray', 0.15)
pebble(x, z, CT + 0.0085, 0.175, 0.115, 0.016, mat('trayFloor', '2a2d2c', 1, 0.35), 'tray floor', 0.15)
box(B(x - 0.03, z + 0.01, CT + 0.018), (0.12, 0.16, 0.003), M['white'], 0.25, 'lavender card')
sphere(B(x + 0.1, z - 0.03, CT + 0.022), 0.01, M['white'], 'tray trinket'); sphere(B(x + 0.11, z, CT + 0.022), 0.009, M['black'], 'tray trinket')
x, z = cabp(-1.4, 0.13)
box(B(x, z, CT + 0.028), (0.27, 0.075, 0.055), M['glass'], 0, 'shell box')
import random as _rk; _rk.seed(3)
for k in range(14):
    r_ = _rk.uniform(0.012, 0.022)
    o = sphere(B(x - 0.12 + 0.018 * k + _rk.uniform(-0.005, 0.005), z + _rk.uniform(-0.015, 0.015), CT + 0.012 + r_ * 0.5), 1.0,
               _rk.choice(stone_m + [mat('shellGold', 'd9b98a', 1, 0.3)]), 'shell box stone')
    o.scale = (r_ * 1.2, r_, r_ * 0.7); o.rotation_euler = (_rk.uniform(-0.5, 0.5), _rk.uniform(-0.5, 0.5), _rk.uniform(0, 3))
x, z = cabp(-1.08, 0.5)
cyl(B(x, z, CT + 0.025), 0.03, 0.05, M['white'], 'snow globe base', 32)
bpy.ops.mesh.primitive_torus_add(major_radius=0.03, minor_radius=0.004, location=B(x, z, CT + 0.05))
bpy.context.object.data.materials.append(mat('globeTrim', '8fae6a')); bpy.context.object.name = 'snow globe trim'
ell(B(x, z, CT + 0.08), (0.004, 0.004, 0.02), mat('globeFigure', 'e9d49a', 1, 0.5), 'snow globe figure')
sphere(B(x, z, CT + 0.105), 0.006, mat('globeFigure', 'e9d49a', 1, 0.5), 'snow globe figure')
ell(B(x, z, CT + 0.088), (0.03, 0.03, 0.04), mat('globeGlass', 'eef6f4', 0.25, 0.03), 'snow globe')
x, z = cabp(-0.49, 0.55)
cyl(B(x, z, CT + 0.015), 0.045, 0.03, M['white'], 'thermostat', 32)
cyl(B(x, z, CT + 0.031), 0.03, 0.003, mat('thermoFace', '7f8487', 1, 0.3), 'thermostat face', 32)
bpy.ops.mesh.primitive_torus_add(major_radius=0.045, minor_radius=0.002, location=B(x, z, CT + 0.008))
bpy.context.object.data.materials.append(mat('thermoBand', '3f5f9e')); bpy.context.object.name = 'thermostat band'
x, z = on_cab(-0.1); box(B(x, z, CT + 0.06), (0.22, 0.12, 0.12), M['orange'], 0, 'tissue box')

square_to_walls(_g, (cab['T'][12], cz_ - depth / 2))   # cabinet, subwoofer, TV and decor along the south wall

# ---------- stairs (photo 5 Dec): you step on facing the wall, coming from the fridge; then a quarter turn of
# wedge-shaped winders to the right of the inner post; then the flight climbs west along the wall, in front of and
# over the cabinet's east end. Matches the scan's two stair boxes (foot near x 0.16, upper half near x -0.72).
# Treads above the walls' cut (1.3 m) are a faint ghost in the top view, so Alexander below stays visible.
_g = mark()
south = cz_ - depth / 2 - 0.02          # wall face behind the cabinet
SW = 0.85                               # flight width
PX, PZ = -0.27, south + SW              # the inner post: west edge of the lower flight, open edge of the upper
EX = PX + SW                            # east edge of the lower flight
M['stairHigh'] = mat('stairHigh', 'fbfbf8', 0.25, 0.4)
CUT = 1.3
def stair_mat(hgt): return M['stair'] if (hgt <= CUT or VIEW == 'angle') else M['stairHigh']
def slab(poly_xz, hgt, name='tread'):   # a 4 cm tread from an outline in the floor plan
    me = bpy.data.meshes.new(name); bm = bmesh.new()
    vs = [bm.verts.new((px, -pz, FLOOR + hgt)) for (px, pz) in poly_xz]
    f = bm.faces.new(vs); f.normal_update()
    if f.normal.z < 0: f.normal_flip()
    bm.to_mesh(me); bm.free()
    o = bpy.data.objects.new(name, me); scene.collection.objects.link(o); me.materials.append(stair_mat(hgt))
    so_ = o.modifiers.new('t', 'SOLIDIFY'); so_.thickness = 0.04; so_.offset = -1
    return o
hgt = 0.0
for zf in (PZ + 0.48, PZ + 0.24):       # two straight treads at the foot, walking south towards the wall
    hgt += 0.2; slab([(PX, zf), (EX, zf), (EX, zf - 0.24), (PX, zf - 0.24)], hgt)
def edge(a):                            # where a ray from the post at angle a meets the corner square
    dx, dz = math.cos(a), -math.sin(a)
    t = min((EX - PX) / dx if dx > 1e-6 else 9, (PZ - south) / -dz if dz < -1e-6 else 9)
    return (PX + dx * t, PZ + dz * t)
n_w = 4                                 # winders turning from south to west
for k in range(n_w):
    a0, a1 = math.radians(90 * k / n_w), math.radians(90 * (k + 1) / n_w)
    poly = [(PX, PZ), edge(a0)]
    if a0 < math.atan2(PZ - south, EX - PX) < a1: poly.append((EX, south))
    poly.append(edge(a1)); hgt += 0.2; slab(poly, hgt, 'winder')
xw = PX
while hgt < 2.6 - 1e-6:                 # the upper flight, west along the wall
    hgt += 0.2; slab([(xw, PZ), (xw - 0.23, PZ), (xw - 0.23, south), (xw, south)], hgt); xw -= 0.23
post = cyl(B(PX, PZ, 1.3), 0.04, 2.6, M['stair'], 'inner post')
if VIEW == 'top': post.data.materials[0] = M['stairHigh']
# The solid inner stringer under the upper flight's open edge, and the wall handrail.
run = PX - xw; ang = math.atan2(2.6 - 1.2, run)
st = box(B((PX + xw) / 2, PZ + 0.02, 1.2 + (2.6 - 1.2) / 2 - 0.1), (math.hypot(run, 1.4), 0.04, 0.26), stair_mat(2.0), 0, 'stringer')
st.rotation_euler.y = ang                # rises towards the west

square_to_walls(_g, (PX, south))   # stairs along the south wall

# ---------- dining area and kitchen ----------
dt = first('table', (2.3, 0.2)); dx_, dz_ = dt['T'][12], dt['T'][14]; dyaw = yaw_of(dt['T'])
M['floral'] = floral_material()
box(B(dx_, dz_, 0.76), (1.95, 0.95, 0.03), M['floral'], dyaw, 'tablecloth')
box(B(dx_, dz_, 0.62), (1.97, 0.97, 0.28), M['floral'], dyaw, 'cloth drop')
for sxk in (-0.45, 0.45):
    for side in (-1, 1):
        off = Vector((sxk, side * 0.62, 0)); off.rotate(Matrix.Rotation(dyaw, 3, 'Z'))
        box(B(dx_, dz_, 0.45) + off, (0.42, 0.42, 0.04), M['black'], dyaw, 'dining chair')
        off2 = Vector((sxk, side * 0.82, 0)); off2.rotate(Matrix.Rotation(dyaw, 3, 'Z'))
        box(B(dx_, dz_, 0.7) + off2, (0.42, 0.04, 0.42), M['black'], dyaw, 'dining chair back')
for k in (-0.5, 0.5):
    off = Vector((k, 0, 0)); off.rotate(Matrix.Rotation(dyaw, 3, 'Z'))
    cone(B(dx_, dz_, 1.75) + off, 0.17, 0.05, 0.22, M['lamp'], 'pendant')
# On the cloth (photo 6 Dec): the white oval plate with its blue brush-stroke in the middle, bananas on it. Aris will set Alexander on the plate when moving him in the next take.
PLATE_TOP = 0.775 + 0.022
def on_table(u, v, h): o_ = Vector((u, v, 0)); o_.rotate(Matrix.Rotation(dyaw, 3, 'Z')); return B(dx_, dz_, h) + o_
pl = cyl(on_table(0, 0, 0.785), 1.0, 0.02, M['white'], 'plate'); pl.scale = (0.24, 0.16, 0.02); pl.rotation_euler = (0, 0, dyaw)
bpy.ops.mesh.primitive_torus_add(major_radius=1.0, minor_radius=0.05, major_segments=64, minor_segments=8, location=on_table(0, 0, 0.795))
rim = bpy.context.object; rim.name = 'plate rim'; rim.scale = (0.235, 0.155, 0.2); rim.rotation_euler = (0, 0, dyaw)
rim.data.materials.append(mat('plateRim', 'e9e6df', 1, 0.3)); bpy.ops.object.shade_smooth()
def feather_material(px=512):
    # The plate's design (photo 6 Dec): one big cobalt brush-stroke like a feather or palm frond, fanning out from a
    # point near the middle across one half of the plate, made of many thin tapering strokes, on white glaze.
    import numpy as np
    rng = np.random.default_rng(5)
    img = np.ones((px, px, 3)) * np.array([0.97, 0.96, 0.93]); yy_, xx_ = np.mgrid[0:px, 0:px] / px
    bx, by = 0.3, 0.5                                                # where the strokes start
    for k in range(34):
        a0 = math.radians(-48 + 96 * k / 33 + rng.uniform(-2, 2)); L = rng.uniform(0.42, 0.56) * (1 - 0.3 * abs(k / 33 - 0.5))
        bend = rng.uniform(0.12, 0.28)
        for t in np.linspace(0, 1, 90):
            a_ = a0 + bend * t; x_ = bx + L * t * math.cos(a_); y_ = by + L * t * math.sin(a_)
            w_ = 0.013 * (1 - 0.85 * t) + 0.002
            img[(xx_ - x_) ** 2 + (yy_ - y_) ** 2 < w_ ** 2] = np.array([0.11, 0.23, 0.62]) * rng.uniform(0.9, 1.1)
    for t in np.linspace(0, 1, 80):                                  # the darker spine along its lower edge
        x_ = bx + 0.5 * t * math.cos(-0.85 + 0.2 * t); y_ = by + 0.5 * t * math.sin(-0.85 + 0.2 * t)
        img[(xx_ - x_) ** 2 + (yy_ - y_) ** 2 < 0.007 ** 2] = np.array([0.08, 0.16, 0.48])
    im = bpy.data.images.new('feather', px, px)
    im.pixels.foreach_set(np.concatenate([img, np.ones((px, px, 1))], axis=2).astype(np.float32).ravel())
    m = bpy.data.materials.new('plateGlaze'); m.use_nodes = True; nt = m.node_tree
    tex = nt.nodes.new('ShaderNodeTexImage'); tex.image = im
    coord = nt.nodes.new('ShaderNodeTexCoord'); nt.links.new(coord.outputs['Generated'], tex.inputs['Vector'])
    nt.links.new(tex.outputs['Color'], nt.nodes['Principled BSDF'].inputs['Base Color'])
    nt.nodes['Principled BSDF'].inputs['Roughness'].default_value = 0.25
    return m
pl.data.materials[0] = feather_material()
# Bananas: a bunch of four, each a curved arc of a thin torus lying on the plate, joined at one stem, with dark tips.
BAN = mat('banana', 'f0cf3a', 1, 0.55); TIP = mat('bananaTip', '4a3520', 1, 0.7)
stem = on_table(-0.13, -0.02, PLATE_TOP + 0.02)
for j in range(4):
    R_ = 0.1; spread = math.radians(-24 + 16 * j)                   # fanned out from the stem
    bpy.ops.mesh.primitive_torus_add(major_radius=R_, minor_radius=0.019, major_segments=48, minor_segments=10)
    bn = bpy.context.object; bn.name = 'banana'; bn.data.materials.append(BAN)
    bm_b = bmesh.new(); bm_b.from_mesh(bn.data)                     # keep a 75 deg arc
    bmesh.ops.delete(bm_b, geom=[v for v in bm_b.verts if not (0 <= math.atan2(v.co.y, v.co.x) <= math.radians(75))], context='VERTS')
    bm_b.to_mesh(bn.data); bm_b.free(); bpy.ops.object.shade_smooth()
    # place the arc so its start sits at the stem and it curves away across the plate
    yaw_b = dyaw + spread
    rot = Matrix.Rotation(yaw_b, 4, 'Z') @ Matrix.Rotation(math.radians(-90), 4, 'Z')
    bn.matrix_world = Matrix.Translation(stem + Vector((0, 0, 0.012 * (j % 2)))) @ rot @ Matrix.Translation((-R_, 0, 0))
    bpy.context.view_layer.update()
    end_ = bn.matrix_world @ Vector((R_ * math.cos(math.radians(75)), R_ * math.sin(math.radians(75)), 0))
    sphere(end_, 0.012, TIP, 'banana tip')
cyl(stem + Vector((0, 0, 0.01)), 0.014, 0.04, TIP, 'banana stem').rotation_euler = (0, math.pi / 2, dyaw)
# Kitchen: one continuous run against the west kitchen wall (x = 1.3), from the peninsula's end (z = 1.83, as
# scanned) to the south... north wall (z = 4.56), so nothing floats off a wall. White base, brushed-steel top; sink and
# hob where the scan found them; the counter things from the photos; a long rug along its front.
KW = 1.3 + 0.05                       # inner face of the kitchen's west wall
KN = 4.56 - 0.05                      # inner face of the kitchen's north wall
k_z0, k_d = 1.83, 0.8                 # the peninsula's open end, counter depth
kx = KW + k_d / 2
_g = mark()
# The run, from Aris's kitchen photos (6 Dec 2026). Front (towards the balcony): brushed-steel drawer fronts with long
# bar handles, two built-in ovens side by side under the hob at the wall end, tea towels over two handles; the open
# end of the peninsula is a white panel. Top: brushed steel with an undermount sink and a black gas hob.
KS = mat('kSteel', 'b9bcbf', 1, 0.35, 0.7)
box(B(kx, (k_z0 + KN) / 2, 0.47), (k_d, KN - k_z0, 0.86), M['white'], 0, 'kitchen base', 0.01)
box(B(kx, (k_z0 + KN) / 2, 0.02), (k_d - 0.08, KN - k_z0 - 0.04, 0.04), M['dark'], 0, 'plinth')
box(B(kx + 0.01, (k_z0 + KN) / 2, 0.915), (k_d + 0.04, KN - k_z0 + 0.02, 0.03), M['steel'], 0, 'counter top')
FX = KW + k_d + 0.004                                                # the front face
OV0 = 3.3                                                            # ovens from here to the wall end
for (z0, z1) in ((k_z0 + 0.06, k_z0 + 0.66), (k_z0 + 0.68, k_z0 + 1.28), (k_z0 + 1.3, OV0 - 0.02)):
    zc, zw = (z0 + z1) / 2, z1 - z0
    for (h0, h1) in ((0.06, 0.5), (0.52, 0.88)):                     # two deep drawers per column
        box(B(FX, zc, (h0 + h1) / 2), (0.008, zw - 0.01, h1 - h0 - 0.01), KS, 0, 'drawer front')
        box(B(FX + 0.025, zc, h1 - 0.06), (0.012, zw - 0.12, 0.012), M['steel'], 0, 'bar handle')
for (z0, z1, disp) in ((OV0, OV0 + 0.6, True), (OV0 + 0.62, KN - 0.02, False)):
    zc, zw = (z0 + z1) / 2, z1 - z0
    box(B(FX, zc, 0.47), (0.008, zw - 0.01, 0.82), KS, 0, 'oven front')
    box(B(FX + 0.004, zc, 0.42), (0.006, zw - 0.14, 0.34), M['black'], 0, 'oven window')
    box(B(FX + 0.025, zc, 0.68), (0.012, zw - 0.14, 0.012), M['steel'], 0, 'oven handle')
    if disp: box(B(FX + 0.006, zc, 0.78), (0.004, 0.12, 0.05), mat('display', '7fb0ff', 1, 0.3, 0, 1.5), 0, 'oven display')
for (zc, hh) in ((k_z0 + 0.36, 0.62), (k_z0 + 0.98, 0.6)):           # tea towels over two bar handles
    box(B(FX + 0.035, zc, hh), (0.012, 0.22, 0.38), mat('towel', '4a4b50', 1, 0.95), 0, 'tea towel')
box(B(kx + 0.05, 2.6, 0.924), (0.44, 0.48, 0.02), mat('sinkIn', '9da1a5', 1, 0.3, 0.8), 0, 'sink')
cyl(B(KW + 0.08, 2.78, 1.1), 0.015, 0.34, M['steel'], 'tap'); box(B(KW + 0.17, 2.72, 1.25), (0.2, 0.02, 0.02), M['steel'], 0.5, 'spout')
box(B(KW + 0.12, 2.95, 0.98), (0.14, 0.24, 0.1), M['black'], 0, 'soap caddy')
for (oz, col) in ((2.9, 'd9eef2'), (3.0, 'e8f2d0')): cyl(B(KW + 0.12, oz, 1.06), 0.03, 0.22, mat('bottle' + col, col, 0.8, 0.2), 'soap bottle')
box(B(kx + 0.12, 2.18, 0.94), (0.32, 0.5, 0.02), M['black'], 0, 'dish rack')   # in front of the sink
for j in range(6): box(B(kx + 0.12, 2.0 + j * 0.07, 0.98), (0.3, 0.006, 0.07), M['black'], 0, 'rack wire')
cyl(B(kx + 0.18, 2.1, 1.05), 0.055, 0.2, M['glass'], 'french press'); cyl(B(kx + 0.18, 2.1, 1.16), 0.058, 0.02, M['black'])
cyl(B(kx + 0.06, 2.3, 1.06), 0.11, 0.012, M['white'], 'plate in rack').rotation_euler = (0, math.pi / 2, 0)
cyl(B(KW + 0.3, 1.98, 0.93), 0.08, 0.008, M['steel'], 'towel stand'); cyl(B(KW + 0.3, 1.98, 1.08), 0.06, 0.26, M['white'], 'paper towel')
cyl(B(KW + 0.3, 1.98, 1.26), 0.012, 0.1, M['steel'])
cyl(B(KW + 0.12, 2.2, 0.97), 0.08, 0.08, M['straw'], 'basket')
box(B(kx + 0.05, 3.15, 0.94), (0.3, 0.4, 0.02), M['wood'], 0, 'cutting board')
box(B(KW + 0.14, 3.5, 1.03), (0.18, 0.3, 0.2), mat('toasterSteel', 'c7c9cb', 1, 0.25, 0.8), 0, 'toaster')
box(B(kx + 0.08, 3.85, 0.935), (0.5, 0.58, 0.012), M['black'], 0, 'hob')
for (ox, oz) in ((-0.12, -0.15), (0.12, -0.15), (-0.12, 0.15), (0.12, 0.15)):
    cyl(B(kx + 0.08 + ox, 3.85 + oz, 0.945), 0.06, 0.008, M['dark'], 'burner')
cyl(B(kx + 0.2, 3.72, 0.98), 0.11, 0.08, M['steel'], 'pan'); cyl(B(kx + 0.2, 3.72, 1.03), 0.112, 0.012, M['steel'], 'pan lid')
sphere(B(kx - 0.04, 3.98, 1.02), 0.08, mat('chrome', 'dfe2e5', 1, 0.1, 1.0), 'teapot')
box(B(kx + 0.25, KN - 0.12, 0.96), (0.2, 0.12, 0.05), mat('glove', '8a1f1f', 1, 0.8), 0.2, 'oven glove')
for j in range(6): cyl(B(KW + 0.35 + 0.06 * j, KN - 0.06, 0.98), 0.022, 0.09, mat('spice%d' % j, ('b33a2a', 'c9a46a')[j % 2], 0.9, 0.3), 'spice jar')
for j, col in enumerate(('2b3a22', '3a2a1a')): cyl(B(KW + 0.1 + 0.06 * j, KN - 0.1, 1.08), 0.03, 0.3, mat('oil%d' % j, col, 0.9, 0.2), 'oil bottle')
for j, (col, hgt) in enumerate((('c79a63', 0.42), ('d8d8d4', 0.34), ('8f9497', 0.3))):   # boards leaning in the corner
    o_ = box(B(KW + 0.05, KN - 0.22 - 0.07 * j, 0.93 + hgt / 2), (0.015, 0.22, hgt), mat('board%d' % j, col, 1, 0.6), 0, 'leaning board')
    o_.rotation_euler = (0.0, -0.12, 0)
cyl(B(KW + 0.18, KN - 0.42, 1.0), 0.055, 0.15, mat('crock', '8a2020', 1, 0.4), 'utensil crock')
for j in range(5): cyl(B(KW + 0.18 + 0.02 * (j - 2), KN - 0.42, 1.14), 0.006, 0.22, M['black'])
box(B(KW + 0.45, KN - 0.004, 1.12), (0.75, 0.006, 0.38), M['white'], 0, 'splash panel')
# Beside the run, against the end wall (photo 6 Dec): one steel pedal bin in the corner by the glass (the "second
# bin" in the kitchen photo was its reflection), and the coffee-print apron hanging on the wall between it and the
# counter: a long tapered bib, cream with prints at the top and brown at the foot, on a dark red neck loop and ties.
bx_ = KW + k_d + 0.62
cyl(B(bx_, KN - 0.17, 0.31), 0.15, 0.62, M['steel'], 'pedal bin', 40)
lid_ = sphere(B(bx_, KN - 0.17, 0.62), 0.148, M['steel'], 'pedal bin lid'); lid_.scale = (1, 1, 0.25)
box(B(bx_, KN - 0.17 - 0.16, 0.03), (0.1, 0.06, 0.02), M['steel'], 0, 'pedal bin pedal', 0.005)
AP_CUT = 1.3 if VIEW == 'angle' else 9.0          # cut with the walls in the angled view, so nothing floats above them
def apron_piece(z0, z1, w0, w1, m, name):        # a flat trapezoid on the wall, from height z0 (width w0) to z1 (w1)
    if z0 >= AP_CUT: return None
    if z1 > AP_CUT: w1 = w0 + (w1 - w0) * (AP_CUT - z0) / (z1 - z0); z1 = AP_CUT
    o = box(B(KW + k_d + 0.33, KN - 0.012, (z0 + z1) / 2), (1, 0.008, z1 - z0), m, 0, name)
    for v_ in o.data.vertices: v_.co.x *= (w1 if v_.co.z > 0 else w0)
    return o
apron_piece(1.18, 1.62, 0.36, 0.2, mat('apronCream', 'd9c8a4', 1, 0.9), 'apron')
apron_piece(0.95, 1.18, 0.4, 0.36, mat('apronBrown', '8a5c3c', 1, 0.9), 'apron')
apron_piece(1.3, 1.45, 0.17, 0.15, mat('apronPrint', '4a2e22', 1, 0.9), 'apron print')
strap_m = mat('apronStrap', '6a1f1c', 1, 0.8)
if VIEW != 'angle': box(B(KW + k_d + 0.33, KN - 0.014, 1.68), (0.03, 0.006, 0.14), strap_m, 0, 'apron loop')
box(B(KW + k_d + 0.33, KN - 0.014, 0.85), (0.02, 0.006, 0.2), strap_m, 0, 'apron tie')
# A long rug on the floor along the counter's front, under the sink and the hob.
rug_x0 = KW + k_d + 0.08
box(B(rug_x0 + 0.33, 3.15, 0.006), (0.66, 2.2, 0.012), M['kRug'], 0, 'kitchen rug')
for j in range(-4, 5):
    box(B(rug_x0 + 0.33, 3.15 + j * 0.22, 0.013), (0.6, 0.03, 0.003), M['kRugStripe'], 0, 'rug stripe')
square_to_walls(_g, (KW, KN))   # kitchen run, its rug and the counter things
tall = first('storage', (0.04, 2.78)); TH = 2.4 if VIEW == 'top' else 1.3   # cut at the walls' height in the angled view, so it hides nothing
# The scan puts the fridge column's front on the wall line (zero depth), as in the photos: it is built into the
# block, flush with the wall, so its body goes behind the wall face (x 0.08) and nothing of it stands in the room.
box(B(0.08 - 0.3, tall['T'][14], TH / 2), (tall['dims'][0], 0.6, TH), M['white'], yaw_of(tall['T']), 'tall cupboards')
for dz in (-0.26, 0.0, 0.26):   # door seams on its front
    box(B(0.082, tall['T'][14] + dz, TH / 2), (0.004, 0.006, TH - 0.06), M['grey'])

# The front door, in the wall between the fridge and the kitchen counter (the scan's door at z 3.34; wall from x 0.02
# to 1.3). Hinged on the kitchen side, as in the kitchen photo, so it opens into the open floor and never sweeps the
# fridge front; lever on the fridge side, a doormat inside, and the swing drawn on the floor as in a plan.
DW, DZ = 0.86, 3.34
DX = (0.08 + 0.12 + 1.3 - 0.12) / 2                                  # centred between the fridge front and the pier
DH = 2.1 if VIEW == 'top' else 1.3                                   # cut with the walls in the angled view
_g = mark()
for jx in (DX - DW / 2 - 0.035, DX + DW / 2 + 0.035):
    box(B(jx, DZ, DH / 2), (0.07, 0.16, DH), M['white'], 0, 'door jamb')
box(B(DX, DZ, DH / 2), (DW, 0.05, DH), M['white'], 0, 'front door', 0.005)
for hz in (0.35, 0.95):                                             # two recessed panels on the room side
    if hz + 0.25 < DH: box(B(DX, DZ - 0.026, hz + 0.25), (DW - 0.24, 0.004, 0.5), M['frame'], 0, 'door panel')
hx = DX + DW / 2                                                     # hinge side (east)
lx = DX - DW / 2 + 0.08                                              # lever side (west)
box(B(lx + 0.05, DZ - 0.05, 1.0), (0.12, 0.02, 0.02), M['steel'], 0, 'door lever')
box(B(lx, DZ - 0.03, 1.0), (0.04, 0.012, 0.16), M['steel'], 0, 'lock plate')
box(B(DX, DZ - 0.32, 0.006), (0.7, 0.45, 0.012), mat('coir', 'a08a68', 1, 0.95), 0, 'doormat')
bpy.ops.mesh.primitive_torus_add(major_radius=DW, minor_radius=0.006, major_segments=96, minor_segments=6,
                                 location=B(hx, DZ, 0.01))
arc = bpy.context.object; arc.data.materials.append(mat('swing', 'b9c4c6', 0.8))
bm_ = bmesh.new(); bm_.from_mesh(arc.data)                       # keep only the quarter that swings into the room
bmesh.ops.delete(bm_, geom=[v for v in bm_.verts if not (v.co.x < 0.02 and v.co.y > -0.02)], context='VERTS')
bm_.to_mesh(arc.data); bm_.free()

square_to_walls(_g, (DX, DZ))   # front door in its wall

# ---------- glazing: the two glass walls (Aris's photos, 6 Dec 2026) ----------
# West wall (behind the purple couch), white frames, glass corner to corner. From the south: a narrow casement, a
# wide fixed pane, a frame column, the double doors to the balcony (glass over a low solid panel, handles where the
# leaves meet, a vent above), then a wide fixed pane to the north corner. East wall (beside the kitchen; the scan's
# 5.5 m opening), dark frames. From the south: a narrow casement, a wide fixed pane, the single glazed door (handle on
# its south side), a wide fixed pane, a narrow casement. On both, the fixed panes have a cross rail at about 0.9 m.
# Positions are fractions of each wall's length, measured from its south end, read off the photos.
GH = 1.3 if VIEW == 'angle' else 0.25                                # cut with the walls
M['gglass'] = mat('gglass', 'bcd6dc', 0.3, 0.05)
FR = {'west': mat('gframeW', 'eeebe3', 1, 0.45), 'east': mat('gframeE', '3b3e42', 1, 0.5)}
def glass_wall(s_end, n_end, name, frame, mullions, doors, rails, wide=()):
    a = (n_end - s_end).normalized(); w = (n_end - s_end).length; c = (s_end + n_end) / 2
    yaw = math.atan2(-a.y, a.x); n = Vector((-a.y, a.x))
    def at_f(f, out=0.0): return s_end + a * (w * f) + n * out
    box(B(c.x, c.y, GH / 2), (w, 0.03, GH), M['gglass'], yaw, name + ' glass')
    box(B(c.x, c.y, 0.03), (w, 0.13, 0.06), frame, yaw, name + ' sill')
    box(B(c.x, c.y, GH - 0.02), (w, 0.13, 0.04), frame, yaw, name + ' head')
    for f in mullions:
        p = at_f(f); box(B(p.x, p.y, GH / 2), (0.07, 0.13, GH), frame, yaw, name + ' mullion')
    for (f, width) in wide:                                          # a broader frame column
        p = at_f(f); box(B(p.x, p.y, GH / 2), (width, 0.13, GH), frame, yaw, name + ' column')
    for (f0, f1) in rails:
        if 0.88 < GH:
            p = at_f((f0 + f1) / 2); box(B(p.x, p.y, 0.88), (w * (f1 - f0), 0.1, 0.05), frame, yaw, name + ' rail')
    for (f0, f1, leaves, handle_f) in doors:
        # Each leaf as in the photos: a frame of stiles round one tall glass pane, a low solid panel at the bottom,
        # hinges on the outer edge; a broad jamb each side and a steel threshold across the opening.
        for f in (f0, f1):
            p = at_f(f); box(B(p.x, p.y, GH / 2), (0.1, 0.16, GH), frame, yaw, name + ' door jamb')
        p = at_f((f0 + f1) / 2); box(B(p.x, p.y, 0.008), (w * (f1 - f0), 0.14, 0.016), M['steel'], yaw, name + ' threshold')
        lw = (f1 - f0) / leaves
        for k in range(leaves):
            g0, g1 = f0 + k * lw, f0 + (k + 1) * lw
            for g in (g0, g1):                                       # the leaf's two stiles
                q = at_f(g + (0.045 / w if g == g0 else -0.045 / w))
                box(B(q.x, q.y, GH / 2), (0.09, 0.06, GH), frame, yaw, name + ' door stile')
            q = at_f((g0 + g1) / 2); ph = min(0.4, GH)
            box(B(q.x, q.y, 0.016 + ph / 2), (w * lw - 0.02, 0.05, ph - 0.016), frame, yaw, name + ' door panel')
            for hh in (0.35, 1.15):                                  # hinges on the outer edge
                if hh < GH:
                    outer = g0 if (leaves == 1 or k == 0) else g1
                    if leaves == 1 and handle_f < (g0 + g1) / 2: outer = g1
                    q = at_f(outer, 0.04); box(B(q.x, q.y, hh), (0.02, 0.02, 0.09), M['steel'], yaw, name + ' hinge')
        if 1.05 < GH:
            for sgn in (-1, 1):
                q = at_f(handle_f, 0.06 * sgn); box(B(q.x, q.y, 1.05), (0.03, 0.025, 0.18), M['steel'], yaw, name + ' handle')
openings = [i for i in items if i['kind'] == 'door' and i['dims'][0] > 2.5]
bal = max(openings, key=lambda i: i['T'][12]); T = bal['T']
bc, ba = Vector((T[12], T[14])), Vector((T[0], T[2])).normalized()
if ba.y < 0: ba = -ba                                                # point it north, so fractions run from the south
glass_wall(bc - ba * bal['dims'][0] / 2, bc + ba * bal['dims'][0] / 2, 'balcony wall', FR['east'],
           [0.0, 0.18, 0.38, 0.57, 0.83, 1.0], [(0.38, 0.57, 1, 0.405)], [(0.0, 0.38), (0.57, 1.0)])
# The floor grate inside the balcony wall (photo 6 Dec): it runs the whole length of the wall, end to end, about
# 26 cm wide, close bright steel bars across it over a dark trench.
gs, gn = bc - ba * bal['dims'][0] / 2, bc + ba * bal['dims'][0] / 2
g_a, g_n = ba, Vector((-ba.y, ba.x)); G_S, G_N = 0.42, 0.04    # it stops short of the south wall at the dining end (photo 6 Dec)
GL = bal['dims'][0] - G_S - G_N
gp = gs + g_a * (G_S + GL / 2) + g_n * 0.2; g_rot = math.atan2(-g_a.y, g_a.x)
box(B(gp.x, gp.y, 0.006), (GL, 0.26, 0.012), M['black'], g_rot, 'floor grate')
_n = int(GL / 0.022)
for j in range(_n + 1):
    q = gp + g_a * (-GL / 2 + j * GL / _n)
    box(B(q.x, q.y, 0.013), (0.006, 0.25, 0.002), M['steel'], g_rot, 'grate rib')
# At the dining end (photo 6 Dec): a handheld vacuum lies in its charging base on the floor against the south wall,
# just west of the grate's end, nose to the west; above the strip of floor past the grate, a double socket with a
# white and a black charger plugged in, their cables running down to the floor.
def bv(v2): return Vector((v2.x, -v2.y, 0))                    # an ARKit floor direction in Blender
along = bv(Vector((-math.cos(math.radians(1.2)), -math.sin(math.radians(1.2))))).normalized()   # west, along the south wall
vrot = math.atan2(along.y, along.x)
vp = gs + g_a * 0.24 + g_n * 0.52; V0 = B(vp.x, vp.y, 0)   # the wall face is ~0.17 in from the opening's end
vg = mat('vacGrey', '6f7377', 1, 0.4); vb = mat('vacBlue', 'b9c8e6', 1, 0.35)
box(V0 + Vector((0, 0, 0.02)) - along * 0.06, (0.2, 0.08, 0.04), vg, vrot, 'vacuum base', 0.012)
body = cone(V0 + Vector((0, 0, 0.065)) + along * 0.02, 0.045, 0.028, 0.3, vg, 'vacuum body')
body.rotation_euler = along.to_track_quat('Z', 'Y').to_euler(); body.scale = (1, 0.8, 1)
cyl(V0 + Vector((0, 0, 0.065)) + along * 0.18, 0.026, 0.03, mat('vacNose', '9a9ea2', 1, 0.4), 'vacuum nose', 16).rotation_euler = body.rotation_euler
box(V0 + Vector((0, 0, 0.105)) - along * 0.05, (0.2, 0.035, 0.03), vb, vrot, 'vacuum handle', 0.012)
box(V0 + Vector((0, 0, 0.09)) - along * 0.15, (0.04, 0.035, 0.06), vb, vrot, 'vacuum grip', 0.01)
sp = gs + g_a * 0.165 + g_n * 0.33; S0 = B(sp.x, sp.y, 0)
box(S0 + Vector((0, 0, 0.3)), (0.16, 0.012, 0.08), mat('socket', 'ece6d2', 1, 0.5), vrot, 'double socket')
for k, (hexc, w_) in enumerate((('f2f2f2', 0.04), ('202020', 0.045))):
    pm = mat('plug' + hexc, hexc, 1, 0.5); q_ = S0 + along * (0.035 if k else -0.035)
    box(q_ + Vector((0, 0, 0.29)) + Vector((0, 0, 0)) , (w_, 0.04, 0.06), pm, vrot, 'charger plug', 0.006)
    cyl(q_ + Vector((0, 0, 0.13)), 0.002, 0.26, pm, 'charger cable', 6)
ws_, wn_ = Vector((-6.92, -1.06)), Vector((-7.03, 4.37))
wc, wa, ww = (ws_ + wn_) / 2, (wn_ - ws_).normalized(), (wn_ - ws_).length
glass_wall(ws_, wn_, 'window wall', FR['west'], [0.0, 0.18, 0.9, 1.0], [(0.39, 0.72, 2, 0.555)],
           [(0.0, 0.36), (0.72, 1.0)], wide=[(0.375, 0.16)])
# Sheer curtains as Aris usually has them: drawn across everything but the double doors, from the south corner to
# the doors and from the doors to the north corner. Each is one thin, softly pleated sheet, pale and see-through,
# falling clear of the subwoofer.
M['sheer'] = mat('sheer', 'f4f1ea', 0.38, 0.95, 0, 0.15)
CH = 1.25 if VIEW == 'angle' else 0.2
def sheer_panel(f0, f1, name):          # from f0 to f1: fractions of the west wall from its south end
    n_ = max(8, int(abs(f1 - f0) * ww / 0.02)); bm = bmesh.new(); bot, topv = [], []
    for k in range(n_ + 1):
        d = (f0 + (f1 - f0) * k / n_) * ww
        p = ws_ + wa * d + Vector((0.1 + 0.035 * math.sin(2 * math.pi * d / 0.14), 0))
        bot.append(bm.verts.new(B(p.x, p.y, 0.02))); topv.append(bm.verts.new(B(p.x, p.y, CH)))
    for k in range(n_): bm.faces.new((bot[k], bot[k + 1], topv[k + 1], topv[k]))
    me = bpy.data.meshes.new(name); bm.to_mesh(me); bm.free()
    ob = bpy.data.objects.new(name, me); scene.collection.objects.link(ob); me.materials.append(M['sheer'])
    ob.modifiers.new('thick', 'SOLIDIFY').thickness = 0.006
    for poly in me.polygons: poly.use_smooth = True
sheer_panel(0.008, 0.375, 'curtain south')
sheer_panel(0.735, 0.992, 'curtain north')

# ---------- the figurines (drawn 2.5x so they read at room scale) and their markers ----------
poses = data['poses']
now = min(poses, key=lambda p: abs(p['t'] - T_SHOW))
spots = {'alexander': (data['figurines']['alexander'][0], data['figurines']['alexander'][2], CT),
         'guitarist': (gx, gz, top)}
BOWL_TOP = 0.461
def landing(mv):   # where a moved figurine stands: on the surface under the logged spot, never inside an object
    if mv['who'] == 'alexander':   # the voice was placed by estimate; the figurine itself stands on the dining table
        v = Vector((mv['x'] - dx_, mv['z'] - dz_)); v = v.normalized() * min(v.length, 0.4)
        on_plate = v.length < 0.15                                   # the plate in the middle of the table
        return (dx_ + v.x, dz_ + v.y, PLATE_TOP if on_plate else 0.79)
    d_ = Vector((mv['x'] - cx, mv['z'] - cz))
    # Run 33 (7 Dec 2026): Aris set him on the bowl, but the logged spot (0.45 m ahead of Aris) was 0.78 m from it.
    # As for Alexander, the figurine is drawn where it stood; the placement error is reported on the page.
    if d_.length < 1.0: d_ = d_ * (0.1 / max(d_.length, 1e-3))
    if d_.length < 0.2:   # on the blue bowl: he stands in the bowl beside the painted ball, not through it
        d_ = (d_.normalized() if d_.length > 1e-3 else Vector((1, 0))) * 0.12
        return (cx + d_.x, cz + d_.y, BOWL_TOP)
    return (mv['x'], mv['z'], 0.4)

def pickup_time(spot, drop_t):
    # Not logged: the app records only the drop ("I'm moving you here"). Inferred (simulated) as the last moment,
    # in the 15 s before the drop, that Aris was as close to the figurine as they got in that window (within 15 cm).
    win = [p for p in poses if drop_t - 15 <= p['t'] < drop_t]
    if not win: return drop_t
    dist = lambda p: math.hypot(p['x'] - spot[0], p['z'] - spot[1])
    dmin = min(dist(p) for p in win)
    return max(p['t'] for p in win if dist(p) <= dmin + 0.15)

carried = None
for mv in sorted(data.get('moves', []), key=lambda m: m['t']):
    t_pick = pickup_time(spots[mv['who']], mv['t'])
    if t_pick <= now['t'] < mv['t']: carried = mv['who']
    if mv['t'] <= now['t']: spots[mv['who']] = landing(mv)
# While carried, the figurine is in Aris's right hand, held in front at chest height (and its voice comes from there).
hd_ = math.radians(now['head']) + ROT; face_ = math.atan2(math.cos(hd_), math.sin(hd_))
fw_ = Vector((math.cos(face_), math.sin(face_))); sd_ = Vector((-fw_.y, fw_.x))
HAND_F, HAND_S, HAND_H = 0.26, -0.2, 0.9
if carried:
    hb = Vector((now['x'], -now['z'])) + fw_ * HAND_F + sd_ * HAND_S
    spots[carried] = (hb.x, -hb.y, HAND_H)

VOICE_HEX = {'alexander': '9fb3c8', 'guitarist': 'e0a060'}
# The figurines, modelled on Aris's close-ups (photos 5 Dec 2026) and drawn about 2.5x life size so they read at room
# scale. Alexander (pewter, about 10 cm): standing on a dark oval base with a name plaque and a broken column, cream
# cape behind, gilded skirt, right hand on the hip, crested helmet held at the left shoulder. The Guitarist (dark
# bronze, about 20 cm): a thin, elongated cast figure on a flat oval base, long legs, small head, the guitar across
# the hips with its neck rising to his left. Both face the camera of the angled view, or Aris's way while carried.
CAM_FACE = math.atan2(-math.cos(math.radians(-30)), math.sin(math.radians(-30)))
FIG = dict(pewter=mat('figPewter', 'a3a9b0', 1, 0.35, 0.75), gilt=mat('figGilt', 'b8843f', 1, 0.35, 0.7),
           cape=mat('figCape', 'e9e1cc', 1, 0.6), plinth=mat('figPlinth', '3a3330', 1, 0.5),
           bronze=mat('figBronze', '5b4330', 1, 0.55, 0.5))

def figurine(name, spot, pinmat, H):
    x, z, h0 = spot
    held = carried == name.lower()
    face = face_ if held else CAM_FACE
    fw = Vector((math.cos(face), math.sin(face), 0)); sv = Vector((-fw.y, fw.x, 0)); up = Vector((0, 0, 1))
    o = B(x, z, h0)
    def P(f, s_, hh): return o + (fw * f + sv * s_ + up * hh) * H
    def seg(a, b, r, m, nm):
        A, Bp = P(*a), P(*b); c = cyl((A + Bp) / 2, r * H, (Bp - A).length, m, name + ' ' + nm, 12)
        c.rotation_euler = (Bp - A).to_track_quat('Z', 'Y').to_euler(); return c
    def ell(c, size, m, nm, tilt=0.0):
        e = sphere(P(*c), 1.0, m, name + ' ' + nm); e.scale = tuple(v * H for v in size); e.rotation_euler = (tilt, 0, face)
        return e
    if name == 'Alexander':
        e = cyl(P(0, 0, 0.04), 0.3 * H, 0.08 * H, FIG['plinth'], name + ' base', 32); e.scale = (1.0, 0.75, 1); e.rotation_euler = (0, 0, face + math.pi / 2)
        box(P(0.21, 0, 0.045), (0.02 * H, 0.26 * H, 0.05 * H), FIG['gilt'], face, name + ' plaque')
        cyl(P(0.02, 0.2, 0.15), 0.06 * H, 0.14 * H, FIG['pewter'], name + ' column', 12)
        for sd_s in (-1, 1):
            seg((0.0, 0.075 * sd_s, 0.08), (0.0, 0.06 * sd_s, 0.43), 0.036, FIG['pewter'], 'leg')
            seg((0.0, 0.075 * sd_s, 0.09), (0.0, 0.07 * sd_s, 0.24), 0.045, FIG['gilt'], 'greave')
        c = cone(P(0, 0, 0.47), 0.15 * H, 0.1 * H, 0.12 * H, FIG['gilt'], name + ' skirt'); c.rotation_euler = (0, 0, face)
        c = cone(P(0, 0, 0.65), 0.085 * H, 0.115 * H, 0.25 * H, FIG['pewter'], name + ' cuirass')   # waist to chest
        c.scale = (0.75, 1, 1); c.rotation_euler = (0, 0, face)
        seg((0.0, -0.1, 0.53), (0.0, 0.1, 0.53), 0.018, FIG['gilt'], 'belt')
        # The cape: the back half of a flared cone, open at the front, hanging from the shoulders and widening
        # towards the base, so it wraps behind him like cloth instead of standing up like a board.
        bpy.ops.mesh.primitive_cone_add(radius1=0.16 * H, radius2=0.12 * H, depth=0.7 * H, vertices=32,
                                        end_fill_type='NOTHING', location=P(-0.01, 0, 0.44))
        cape = bpy.context.object; cape.name = name + ' cape'
        bm_c = bmesh.new(); bm_c.from_mesh(cape.data)
        bmesh.ops.delete(bm_c, geom=[v for v in bm_c.verts if v.co.x > -0.02 * H], context='VERTS')
        bm_c.to_mesh(cape.data); bm_c.free()
        cape.scale = (0.7, 1.05, 1); cape.rotation_euler = (0, 0, face)
        cape.modifiers.new('cloth', 'SOLIDIFY').thickness = 0.008 * H
        cape.data.materials.append(FIG['cape']); bpy.ops.object.shade_smooth()
        for sd_s in (-1, 1): sphere(P(0, 0.12 * sd_s, 0.77), 0.045 * H, FIG['pewter'], name + ' shoulder')
        seg((0, 0, 0.78), (0, 0, 0.85), 0.03, FIG['pewter'], 'neck')
        ell((0.01, 0, 0.91), (0.06, 0.055, 0.07), FIG['pewter'], 'head')
        ell((-0.012, 0, 0.94), (0.062, 0.06, 0.055), FIG['gilt'], 'hair')
        seg((0, -0.12, 0.77), (0.0, -0.22, 0.63), 0.026, FIG['pewter'], 'arm')          # right hand on the hip
        seg((0.0, -0.22, 0.63), (0.03, -0.11, 0.53), 0.024, FIG['pewter'], 'forearm')
        seg((0, 0.12, 0.77), (0.04, 0.17, 0.62), 0.026, FIG['pewter'], 'arm')            # left arm holds the helmet
        seg((0.04, 0.17, 0.62), (0.07, 0.18, 0.76), 0.024, FIG['pewter'], 'forearm')
        ell((0.07, 0.2, 0.81), (0.075, 0.07, 0.08), FIG['pewter'], 'helmet')
        ell((0.06, 0.2, 0.885), (0.09, 0.018, 0.04), FIG['plinth'], 'crest')
    else:
        e = cyl(P(0, 0, 0.012), 0.16 * H, 0.024 * H, FIG['bronze'], name + ' base', 32); e.scale = (1.0, 0.7, 1); e.rotation_euler = (0, 0, face + math.pi / 2)
        for sd_s in (-1, 1):
            seg((0.0, 0.035 * sd_s, 0.024), (0.0, 0.028 * sd_s, 0.5), 0.017, FIG['bronze'], 'leg')
        seg((0, 0, 0.49), (0, 0, 0.79), 0.028, FIG['bronze'], 'torso')
        seg((0, -0.055, 0.77), (0, 0.055, 0.77), 0.018, FIG['bronze'], 'shoulders')
        seg((0, 0, 0.79), (0, 0, 0.84), 0.012, FIG['bronze'], 'neck')
        ell((0, 0, 0.88), (0.022, 0.02, 0.045), FIG['bronze'], 'head')
        ell((0.04, -0.045, 0.54), (0.02, 0.075, 0.075), FIG['bronze'], 'guitar body', tilt=-0.7)   # figure-8 body
        ell((0.042, 0.0, 0.585), (0.02, 0.058, 0.058), FIG['bronze'], 'guitar upper body', tilt=-0.7)
        seg((0.045, 0.02, 0.6), (0.05, 0.2, 0.76), 0.011, FIG['bronze'], 'guitar neck')
        box(P(0.05, 0.215, 0.775), (0.015 * H, 0.05 * H, 0.03 * H), FIG['bronze'], face, name + ' headstock').rotation_euler = (-0.7, 0, face)
        seg((0, -0.055, 0.77), (0.02, -0.1, 0.64), 0.014, FIG['bronze'], 'arm')        # strumming arm
        seg((0.02, -0.1, 0.64), (0.06, -0.02, 0.57), 0.013, FIG['bronze'], 'forearm')
        seg((0, 0.055, 0.77), (0.03, 0.12, 0.67), 0.014, FIG['bronze'], 'arm')         # fretting arm
        seg((0.03, 0.12, 0.67), (0.055, 0.16, 0.72), 0.013, FIG['bronze'], 'forearm')
    # Always visible, speaking or not: a pin and a soft halo on its surface, both in the figurine's voice colour.
    cone(B(x, z, h0 + H + 0.2), 0.085, 0.0, 0.18, pinmat, name + ' pin').rotation_euler = (math.pi, 0, 0)
    sphere(B(x, z, h0 + H + 0.32), 0.095, pinmat, name + ' pin head')
    if not held:
        cyl(B(x, z, h0 + 0.003), 0.24, 0.004, mat(name + ' halo', VOICE_HEX[name.lower()], 0.6, 0.4, 0, 1.0), name + ' halo', 48)

figurine('Alexander', spots['alexander'], mat('pinA', '9fb3c8', 1, 0.4, 0, 0.6), 0.26)
figurine('Guitarist', spots['guitarist'], mat('pinG', 'e0a060', 1, 0.4, 0, 0.6), 0.39)

# Sound, first pass at a minimal language: each figurine has its own colour (cool silver for Alexander, warm amber
# for the Guitarist). While it speaks, thin rings spread on a level plane at its height and fade outward, and one
# hairline runs from it to Aris's head: where the voice comes from, and that it is reaching you. Nothing else.
VOICE = {'alexander': '9fb3c8', 'guitarist': 'e0a060'}
speaker = now['active'] if now['speaking'] and now['active'] in spots else None
SRC = None
if speaker:
    x, z, h = spots[speaker]; SRC = B(x, z, h + 0.12)
    for k, rr in enumerate((0.16, 0.32, 0.5, 0.7)):
        rm = mat('ring%d' % k, VOICE[speaker], 0.85 - 0.2 * k, 0.4, 0, 1.2 - 0.25 * k)
        bpy.ops.mesh.primitive_torus_add(major_radius=rr, minor_radius=0.008, location=B(x, z, h + 0.12),
                                         major_segments=64, minor_segments=8)
        bpy.context.object.data.materials.append(rm)
# ---------- Aris: a small figure facing where the head faces, and the path walked so far ----------
past = [p for p in poses if p['t'] <= now['t']]
pts = [B(p['x'], p['z'], 0.015) for p in past[-400:]]
curve = bpy.data.curves.new('path', 'CURVE'); curve.dimensions = '3D'; curve.bevel_depth = 0.02
sp = curve.splines.new('POLY'); sp.points.add(len(pts) - 1)
for k, p in enumerate(pts): sp.points[k].co = (*p, 1)
po = bpy.data.objects.new('path', curve); scene.collection.objects.link(po); curve.materials.append(M['path'])
h = math.radians(now['head']) + ROT        # heading in the run frame, turned into the scan frame
fx, fz = math.sin(h), -math.cos(h)
face = math.atan2(-fz, fx)                 # Blender angle of the facing direction
base = B(now['x'], now['z'])
# A small Aris (setup photo, 5 Dec 2026): buzzed black hair, dark grey sweatshirt, black belt with a silver buckle,
# washed dark jeans, and the phone tucked in the front of the waistband, camera out. Stylised height (head at 1.32 m)
# so it reads at room scale next to the cut walls.
fw = Vector((math.cos(face), math.sin(face), 0)); sd = Vector((-fw.y, fw.x, 0))
AM = dict(sweat=mat('sweat', '4a4c50', 1, 0.95), jeans=mat('jeans', '3d424a', 1, 0.9), belt=mat('belt', '161616', 1, 0.5),
          buckle=mat('buckle', 'c9cdd2', 1, 0.25, 0.9), hair=mat('hair', '141416', 1, 0.9), phone=mat('phone', 'e3e7ea', 1, 0.2, 0.3),
          shoe=mat('shoe', '232325', 1, 0.6))
def at(f, sdd, h): return base + fw * f + sd * sdd + Vector((0, 0, h))
for side in (-0.085, 0.085):
    box(at(0.04, side, 0.035), (0.24, 0.1, 0.07), AM['shoe'], face, 'Aris shoe', 0.02)
    cyl(at(0, side, 0.38), 0.068, 0.64, AM['jeans'], 'Aris leg')
box(at(0, 0, 0.7), (0.21, 0.34, 0.12), AM['jeans'], face, 'Aris hips', 0.03)
box(at(0, 0, 0.765), (0.22, 0.35, 0.04), AM['belt'], face, 'Aris belt', 0.01)
box(at(0.112, 0.05, 0.765), (0.01, 0.06, 0.045), AM['buckle'], face, 'Aris buckle')
box(at(0.115, -0.03, 0.83), (0.012, 0.075, 0.15), AM['phone'], face, 'Aris phone', 0.004)       # camera out
cyl(at(0.122, -0.045, 0.885), 0.012, 0.004, AM['belt'], 'phone camera').rotation_euler = (0, math.pi / 2, face)
box(at(0, 0, 0.98), (0.25, 0.43, 0.42), AM['sweat'], face, 'Aris sweatshirt', 0.07)
for side in (-0.245, 0.245):
    sphere(at(-0.01, side, 1.13), 0.07, AM['sweat'], 'Aris shoulder')
    if carried and side < 0:   # right arm: upper arm down to the elbow, forearm forward to the figurine
        cyl(at(-0.02, side * 1.03, 1.02), 0.058, 0.24, AM['sweat'], 'Aris upper arm').rotation_euler = (0, 0, face)
        a_, b_ = at(-0.01, side * 1.03, 0.9), at(HAND_F - 0.04, HAND_S, HAND_H - 0.03)
        fa = cyl((a_ + b_) / 2, 0.052, (b_ - a_).length, AM['sweat'], 'Aris forearm')
        fa.rotation_euler = (b_ - a_).to_track_quat('Z', 'Y').to_euler()
        sphere(at(HAND_F, HAND_S, HAND_H - 0.02), 0.045, M['skin'], 'Aris hand')
        continue
    arm = cyl(at(-0.03, side * 1.03, 0.92), 0.058, 0.44, AM['sweat'], 'Aris arm'); arm.rotation_euler = (0, 0, face)
    sphere(at(-0.04, side * 1.03, 0.69), 0.04, M['skin'], 'Aris hand')
cyl(at(0, 0, 1.21), 0.045, 0.08, M['skin'], 'Aris neck')
sphere(at(0, 0, 1.32), 0.11, M['skin'], 'Aris head')
sphere(at(-0.014, 0, 1.338), 0.112, AM['hair'], 'Aris buzz cut')        # sits back and up: the face shows in front
cone(at(0.11, 0, 1.31), 0.018, 0.0, 0.035, M['skin'], 'Aris nose').rotation_euler = (0, math.pi / 2, face)
cyl(base + Vector((0, 0, 0.005)), 0.3, 0.01, M['path'], 'Aris shadow ring')
if speaker:   # the hairline from the speaking figurine to Aris's head
    a_, b_ = SRC, base + Vector((0, 0, 1.32))
    hl = cyl((a_ + b_) / 2, 0.006, (b_ - a_).length, mat('hairline', VOICE[speaker], 0.55, 0.4, 0, 1.0), 'hairline')
    hl.rotation_euler = (b_ - a_).to_track_quat('Z', 'Y').to_euler()

# ---------- light and camera ----------
world = bpy.data.worlds.new('w'); scene.world = world; world.use_nodes = True
bg = world.node_tree.nodes['Background']; bg.inputs['Color'].default_value = (*lin('eef1f0'), 1); bg.inputs['Strength'].default_value = 0.9
sun = bpy.data.lights.new('sun', 'SUN'); sun.energy = 2.6; sun.angle = math.radians(25)
so = bpy.data.objects.new('sun', sun); scene.collection.objects.link(so); so.rotation_euler = (math.radians(35), math.radians(10), math.radians(-30))
cxm, cym = (max(xs) + min(xs)) / 2, -(max(zs) + min(zs)) / 2
cam = bpy.data.cameras.new('cam'); cam.type = 'ORTHO'
co = bpy.data.objects.new('cam', cam); scene.collection.objects.link(co); scene.camera = co
if VIEW == 'angle':
    cam.ortho_scale = 12.0; az, el = math.radians(-30), math.radians(40)
else:
    cam.ortho_scale = 11.8; az, el = 0.0, math.radians(89.9)
dist = 40
target = Vector((cxm, cym, FLOOR))
co.location = target + Vector((dist * math.cos(el) * math.sin(az), -dist * math.cos(el) * math.cos(az), dist * math.sin(el)))
co.rotation_euler = (target - co.location).to_track_quat('-Z', 'Y').to_euler()
if VIEW == 'top': co.rotation_euler.z += 0  # north up as in the plan
# Close-up of one figurine (for checking the models, or a detail shot): set CLOSE=alexander or CLOSE=guitarist.
import os
if os.environ.get('CLOSE') == 'plate':                 # a close look at the plate and bananas, the room left in
    cam.ortho_scale = 0.7; tgt = B(dx_, dz_, PLATE_TOP); el2 = math.radians(45)
    co.location = tgt + Vector((dist * math.cos(el2) * math.sin(az), -dist * math.cos(el2) * math.cos(az), dist * math.sin(el2)))
    co.rotation_euler = (tgt - co.location).to_track_quat('-Z', 'Y').to_euler()
if os.environ.get('CLOSE') == 'cabinetalex':           # the stretch around Alexander
    X_, Z_ = cabp(-1.2, 0.5); cam.ortho_scale = 1.6; tgt = B(X_, Z_, CT + 0.1); el2 = math.radians(35)
    co.location = tgt + Vector((dist * math.cos(el2) * math.sin(az), -dist * math.cos(el2) * math.cos(az), dist * math.sin(el2)))
    co.rotation_euler = (tgt - co.location).to_track_quat('-Z', 'Y').to_euler()
if os.environ.get('CLOSE') == 'cabinetwest':           # the west end: ball lamp, bouquet, blue bowl
    X_, Z_ = on_cab(west + 0.5); cam.ortho_scale = 1.2; tgt = B(X_, Z_, CT + 0.3); el2 = math.radians(25)
    az2 = az
    co.location = tgt + Vector((dist * math.cos(el2) * math.sin(az2), -dist * math.cos(el2) * math.cos(az2), dist * math.sin(el2)))
    co.rotation_euler = (tgt - co.location).to_track_quat('-Z', 'Y').to_euler()
if os.environ.get('CLOSE') == 'cabinet':               # the decor east of the TV
    X_, Z_ = cabp(tx + 1.5, 0.5); cam.ortho_scale = 1.4; tgt = B(X_, Z_, CT + 0.12); el2 = math.radians(35)
    co.location = tgt + Vector((dist * math.cos(el2) * math.sin(az), -dist * math.cos(el2) * math.cos(az), dist * math.sin(el2)))
    co.rotation_euler = (tgt - co.location).to_track_quat('-Z', 'Y').to_euler()
if os.environ.get('CLOSE') == 'sidetable':             # the Guitarist's corner table
    cam.ortho_scale = 1.3; tgt = B(SIDE[0], SIDE[1], SIDE[2] + 0.15); el2 = math.radians(40)
    az2 = az + math.radians(float(os.environ.get('CLOSE_TURN', '0')))   # CLOSE_TURN=180: from the room, as in the photo
    co.location = tgt + Vector((dist * math.cos(el2) * math.sin(az2), -dist * math.cos(el2) * math.cos(az2), dist * math.sin(el2)))
    co.rotation_euler = (tgt - co.location).to_track_quat('-Z', 'Y').to_euler()
if os.environ.get('CLOSE') in spots:
    x_, z_, h_ = spots[os.environ['CLOSE']]; cam.ortho_scale = 0.9
    tgt = B(x_, z_, h_ + 0.2); el2 = math.radians(20)
    co.location = tgt + Vector((dist * math.cos(el2) * math.sin(az), -dist * math.cos(el2) * math.cos(az), dist * math.sin(el2)))
    co.rotation_euler = (tgt - co.location).to_track_quat('-Z', 'Y').to_euler()
    keep = os.environ['CLOSE'].capitalize()
    for ob in scene.objects:                      # the figurine alone, so nothing in the room hides it
        if ob.type == 'MESH' and not ob.name.startswith(keep): ob.hide_render = True

for engine in ('BLENDER_EEVEE_NEXT', 'BLENDER_EEVEE'):
    try: scene.render.engine = engine; break
    except Exception: pass
try:
    scene.eevee.use_shadows = True; scene.eevee.use_gtao = True
except Exception: pass
scene.render.resolution_x, scene.render.resolution_y = (1600, 1200)
scene.view_settings.view_transform = 'Standard'
scene.render.filepath = out
bpy.ops.render.render(write_still=True)
print('rendered', out, VIEW, 't =', round(now['t'], 1), 'speaking', now['speaking'], now['active'])
