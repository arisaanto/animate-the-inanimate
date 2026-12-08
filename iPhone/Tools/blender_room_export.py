# Exports the room for the website's interactive 3D replay: the room as one glTF file, and the moving parts
# (Aris and the two figurines) as a second file with one node each, centred on their base and facing +x.
# It reuses blender_room_scene.py's own code, so the web room is the rendered room.
#
# Run:  Blender -b -P blender_room_export.py -- scene.json <out folder>
# Writes <out>/room.glb and <out>/actors.glb. glTF is y up: a scene point in ARKit coordinates (x, y, z) keeps
# those coordinates (the floor is at y = -1.075), so the take's poses can be used as they are.
import bpy, os, sys, math
from mathutils import Vector, Matrix

here = os.path.dirname(os.path.abspath(__file__))
args = sys.argv[sys.argv.index("--") + 1:]
scene_json, folder = args[0], args[1]
os.makedirs(folder, exist_ok=True)

src = open(os.path.join(here, 'blender_room_scene.py')).read()
i_dyn = src.index('# ---------- the figurines')
i_cam = src.index('# ---------- light and camera ----------')
static, dynamic = src[:i_dyn], src[i_dyn:i_cam]

sys.argv = [sys.argv[0], '--', scene_json, os.path.join(folder, 'x.png'), '20.0', 'angle']
g = {'__name__': '__room__'}
exec(compile(static, 'blender_room_scene.py (room)', 'exec'), g)
scene = g['scene']
room = set(o.name for o in scene.objects)


def export(names, path):
    bpy.ops.object.select_all(action='DESELECT')
    for o in scene.objects:
        o.select_set(o.name in names)
    bpy.ops.export_scene.gltf(filepath=path, use_selection=True, export_format='GLB', export_apply=True,
                              export_yup=True, export_image_format='JPEG', export_jpeg_quality=82,
                              export_cameras=False, export_lights=False)
    print('->', path, os.path.getsize(path) // 1024, 'KB', flush=True)


export(room, os.path.join(folder, 'room.glb'))

# The moving parts at a moment when nobody is carried and someone speaks; the markers, rings and path are dropped.
g['T_SHOW'] = 40.0
exec(compile(dynamic, 'blender_room_scene.py (moving parts)', 'exec'), g)
B, now, ROT, spots, CAM_FACE = g['B'], g['now'], g['ROT'], g['spots'], g['CAM_FACE']
h = math.radians(now['head']) + ROT
aris_face = math.atan2(math.cos(h), math.sin(h))          # same as the scene: atan2(-fz, fx) with fz = -cos h
bases = {'Aris': (B(now['x'], now['z']), aris_face)}
for who in ('alexander', 'guitarist'):
    x, z, h0 = spots[who]
    bases[who.capitalize()] = (B(x, z, h0), CAM_FACE)
keep = []
for o in list(scene.objects):
    if o.name in room:
        continue
    group = next((k for k in bases if o.name.startswith(k) or (k == 'Aris' and o.name.startswith('phone camera'))), None)
    if group is None or ' pin' in o.name or ' halo' in o.name or 'shadow ring' in o.name:
        bpy.data.objects.remove(o, do_unlink=True)
        continue
    keep.append((o, group))
empties = {}
for k, (p, face) in bases.items():
    e = bpy.data.objects.new(k, None); scene.collection.objects.link(e)
    e.location = p; e.rotation_euler = (0, 0, face); empties[k] = e
bpy.context.view_layer.update()
for o, k in keep:
    mw = o.matrix_world.copy(); o.parent = empties[k]; o.matrix_world = mw
bpy.context.view_layer.update()
for e in empties.values():
    e.location = (0, 0, 0); e.rotation_euler = (0, 0, 0)
bpy.context.view_layer.update()
export(set(empties) | {o.name for o, _ in keep}, os.path.join(folder, 'actors.glb'))
# Where the scene puts things, for the web player: the figurines' starting spots and the moved spots.
import json
out = {'start': {k: [round(v, 4) for v in spots[k]] for k in spots}, 'landing': {}}
for mv in g['data'].get('moves', []):
    out['landing'][mv['who']] = [round(v, 4) for v in g['landing'](mv)]
    out.setdefault('drops', []).append({'who': mv['who'], 't': mv['t'], 'pick': g['pickup_time'](spots[mv['who']][:2], mv['t'])})
out['floor'] = g['FLOOR']; out['rot'] = ROT
json.dump(out, open(os.path.join(folder, 'spots.json'), 'w'), indent=1)
print('spots', out, flush=True)
