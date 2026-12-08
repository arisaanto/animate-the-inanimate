# Frames of a take for a video: builds the room once with blender_room_scene.py's own code, then for each frame
# redraws only what moves (Aris, the path, the figurines, the voice rings) and renders it.
#
# Run:  Blender -b -P blender_room_animation.py -- scene.json <frames folder> <start s> <end s> <seconds per frame>
#           [angle|top] [width height]
# Frames are written as 00000.png, 00001.png, ...; join them with ffmpeg. Frames already on disk are skipped, so
# an interrupted run can be resumed. Every frame shows the take as logged (device-measured position and head
# direction), drawn in the room scan (simulated look: the room is modelled by hand from photos).
import bpy, os, sys

here = os.path.dirname(os.path.abspath(__file__))
args = sys.argv[sys.argv.index("--") + 1:]
scene_json, folder = args[0], args[1]
t0, t1, step = float(args[2]), float(args[3]), float(args[4])
view = args[5] if len(args) > 5 else 'angle'
W, H = (int(args[6]), int(args[7])) if len(args) > 7 else (960, 720)
os.makedirs(folder, exist_ok=True)

src = open(os.path.join(here, 'blender_room_scene.py')).read()
i_dyn = src.index('# ---------- the figurines')
i_cam = src.index('# ---------- light and camera ----------')
i_eng = src.index("for engine in ('BLENDER_EEVEE_NEXT'")
static, dynamic, camera, engine = src[:i_dyn], src[i_dyn:i_cam], src[i_cam:i_eng], src[i_eng:]
engine = engine.replace('bpy.ops.render.render(write_still=True)', 'pass').split("\nprint('rendered'")[0]

sys.argv = [sys.argv[0], '--', scene_json, os.path.join(folder, 'x.png'), str(t0), view]
g = {'__name__': '__room__'}
exec(compile(static, 'blender_room_scene.py (room)', 'exec'), g)
scene = g['scene']
fixed = set(o.name for o in scene.objects)
for m in bpy.data.materials: m.use_fake_user = True    # the room's materials survive the purge of old frames
first = True
n = 0
t = t0
while t <= t1 + 1e-6:
    out = os.path.join(folder, '%05d.png' % n)
    if not os.path.exists(out):
        g['T_SHOW'] = t
        exec(compile(dynamic, 'blender_room_scene.py (moving parts)', 'exec'), g)
        if first:
            exec(compile(camera + engine, 'blender_room_scene.py (camera)', 'exec'), g)
            fixed |= {'sun', 'cam'}
            scene.render.resolution_x, scene.render.resolution_y = W, H
            first = False
        scene.render.filepath = out
        bpy.ops.render.render(write_still=True)
        for o in [o for o in scene.objects if o.name not in fixed]:
            bpy.data.objects.remove(o, do_unlink=True)
        if n % 25 == 0:
            bpy.data.orphans_purge(do_recursive=True)
        print('frame', n, 't = %.2f' % t, flush=True)
    n += 1
    t = t0 + n * step
