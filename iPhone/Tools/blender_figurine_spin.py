# Turntables of the two figurines for the website's head panel: each figurine from actors.glb (the models in
# blender_room_scene.py, made from Aris's close-ups), turning once in N frames on a transparent background.
#
# Run:  Blender -b -P blender_figurine_spin.py -- actors.glb <out folder> [frames] [size] [names, default Alexander,Guitarist]
# [start degrees, default -30: a three-quarter view]. Aris for the transcript, facing the camera: ... 1 640 Aris 0
# Writes <out>/<name>_000.png ... ; make_figurine_strips (below the render, in Python) packs them into one strip.
import bpy, sys, os, math
from mathutils import Vector

args = sys.argv[sys.argv.index("--") + 1:]
glb, out = args[0], args[1]
N = int(args[2]) if len(args) > 2 else 32
SIZE = int(args[3]) if len(args) > 3 else 192
NAMES = args[4].split(',') if len(args) > 4 else ['Alexander', 'Guitarist']
START = math.radians(float(args[5])) if len(args) > 5 else math.radians(-30)
os.makedirs(out, exist_ok=True)

bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=glb)
scene = bpy.context.scene
scene.render.engine = 'BLENDER_EEVEE_NEXT' if 'BLENDER_EEVEE_NEXT' in [e.identifier for e in bpy.types.RenderSettings.bl_rna.properties['engine'].enum_items] else 'BLENDER_EEVEE'
scene.render.film_transparent = True
scene.render.resolution_x = scene.render.resolution_y = SIZE
scene.render.image_settings.file_format = 'PNG'; scene.render.image_settings.color_mode = 'RGBA'
scene.view_settings.view_transform = 'Standard'
world = bpy.data.worlds.new('w'); scene.world = world; world.use_nodes = True
bg = world.node_tree.nodes['Background']; bg.inputs[0].default_value = (1, 1, 1, 1); bg.inputs[1].default_value = 0.55

def light(name, kind, loc, energy, size=1.0):
    d = bpy.data.lights.new(name, kind); d.energy = energy
    if kind == 'AREA': d.size = size
    o = bpy.data.objects.new(name, d); scene.collection.objects.link(o); o.location = loc
    o.rotation_euler = (Vector((0, 0, 0.12)) - Vector(loc)).to_track_quat('-Z', 'Y').to_euler()
    return o
light('key', 'AREA', (1.2, -0.9, 1.1), 40, 1.0)
light('fill', 'AREA', (1.0, 1.2, 0.5), 14, 1.5)
light('rim', 'AREA', (-1.2, 0.2, 1.0), 40, 0.8)

cam_d = bpy.data.cameras.new('cam'); cam_d.type = 'ORTHO'
cam = bpy.data.objects.new('cam', cam_d); scene.collection.objects.link(cam); scene.camera = cam

for name in NAMES:
    root = bpy.data.objects.get(name)
    others = [o for o in bpy.data.objects if o.type in ('MESH', 'EMPTY') and o.name not in ('cam',)]
    for o in others:      # show only this figurine's tree
        top = o
        while top.parent: top = top.parent
        o.hide_render = top.name != name
    meshes = [o for o in root.children_recursive if o.type == 'MESH']
    pts = [o.matrix_world @ Vector(c) for o in meshes for c in o.bound_box]
    zmin = min(p.z for p in pts); zmax = max(p.z for p in pts); h = zmax - zmin
    rmax = max(math.hypot(p.x - root.location.x, p.y - root.location.y) for p in pts)
    el = math.radians(14)
    target = Vector((root.location.x, root.location.y, zmin + h * 0.5))
    cam.location = target + Vector((math.cos(el), 0, math.sin(el))) * 3
    cam.rotation_euler = (target - cam.location).to_track_quat('-Z', 'Y').to_euler()
    cam_d.ortho_scale = max(h * math.cos(el) + 2 * rmax * math.sin(el), 2 * rmax) * 1.12
    for k in range(N):
        root.rotation_mode = 'XYZ'
        root.rotation_euler = (0, 0, START + 2 * math.pi * k / N)
        scene.render.filepath = os.path.join(out, f'{name.lower()}_{k:03d}.png')
        bpy.ops.render.render(write_still=True)
    root.rotation_euler = (0, 0, 0)
print('done', flush=True)
