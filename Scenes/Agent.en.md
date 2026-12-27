# Create an original wallpaper for Paneo

Build my idea as an editable, offline **Paneo scene v1**. Give me the package,
a short explanation of its controls and the checks you ran. If the repository
is available, copy `Scenes/Template` into a new folder, change the ID, and
use `Scenes/Examples` as working API references. Keep the existing application
and the original template intact. Do not fetch code, fonts, media or scripts.

Deliver exactly three regular files at the root of a folder or flat ZIP
with the extension `.paneowallpaper`. No symlinks or extra metadata files:

- `manifest.json`: UTF-8 ≤64 KiB, unique ID `[a-z][a-z0-9._-]{0,63}`.
- `scene.js`: UTF-8 ≤512 KiB, no NUL bytes, imports or build step.
- `preview.png`: a real, representative frame, RGB/RGBA 8-bit, static,
  non-interlaced, ≤2048×2048 and ≤2 MiB. Prefer 960×540.

Use up to 32 meaningful controls. Parameter IDs must be unique, begin with a
letter and use ≤32 ASCII letters, digits or underscores. Avoid `constructor`
and `prototype`. Keep names and labels ≤80 characters, descriptions ≤512.
Defaults must be valid; numeric controls require positive steps and finite
values in ±1,000,000. Include English and Russian labels when possible.

```json
{"schemaVersion":1,"id":"my.studio.pulse","name":"Pulse","nameRu":"Пульс",
 "entry":"scene.js","preview":"preview.png",
 "parameters":[
   {"id":"speed","type":"number","label":"Speed","labelRu":"Скорость","min":0.1,"max":3,"step":0.1,"default":1},
   {"id":"follow","type":"boolean","label":"Follow pointer","labelRu":"За курсором","default":true},
   {"id":"tint","type":"color","label":"Tint","labelRu":"Цвет","default":"#64E2CD"}]}
```

For a simple scene define one synchronous global function. Keep state in top-level variables.
The host supplies controls and calls the function once per **group** of
displays. Use the full logical viewport, top-left origin, y down, time and
dt in seconds. A new scene starts with dt=0. Large pause gaps also yield
dt=0. A setting change can recreate the scene. Math.random() is seeded.

```js
function frame({width,height,time,dt,params,cursor,seed}) {
    background('#10182D');
    const follow = params.follow && cursor.active;
    const x = follow ? cursor.x : width / 2;
    const y = follow ? cursor.y : height / 2;
    const r = Math.min(width,height) * (0.12 + 0.02 * Math.sin(time * params.speed));
    circle(x,y,r,params.tint,0.9);
}
```

Draw in order: `background(rgb)`, `circle(x,y,r,rgb,opacity)`,
`rect(x,y,w,h,rgb,opacity)`, `line(x1,y1,x2,y2,width,rgb,opacity)`.
Use #RRGGBB and optional opacity 0…1. Coordinates ≤1,000,000 in magnitude,
nonnegative sizes. Return nothing. No DOM, Canvas, timers, async, eval,
files, network, OS access or external libraries. Keep state bounded:
32 MiB JS heap, 150 ms setup, 50 ms maximum per frame, 4,096 drawing
commands and 512 KiB serialized per frame. Aim well below these caps.

Two drawing helpers produce ordinary rectangles within the same budgets:

- `linearGradient(x,y,w,h,start,end,vertical=true,bands=48,opacity=1)`
  interpolates #RRGGBB endpoints across 2–128 strips; pass false for horizontal.
- `pixelImage(x,y,scale,rows,opacity=1)` draws an embedded rectangular grid of
  up to 64 × 64 cells using positive scale, #RRGGBB strings or null. Adjacent
  matching cells in a row share a command. Example:
  `pixelImage(8,8,4,[[null,'#FFCC80'],['#55ABFF',null]])`. Do not add media files.

For a simulation, follow **Scenes/Template** and omit frame(). Define
`render(state)` and the optional lifecycle hooks below instead. If both
entry points exist, the legacy frame() takes precedence.

1. `init(state)` runs once before the first image.
2. `resize(width,height,state)` runs initially and on each size change.
3. `onSettingsChanged(params,state)` receives resolved controls initially
   and after replacements. A host may also recreate the entire scene.
4. `update(dt,state)` runs at 1/120 s, zero or more times per image.
   state.tick is the current step, state.time the fixed simulation time.
   Physics advances once automatically after each update. An explicit
   physics.advance() during update replaces that automatic step.
5. `render(state)` draws once per image, even before the first update.
   Read physics here, but do not modify it. Use update for simulation.
6. `dispose()` is optional, best-effort cleanup at normal shutdown.
   Do not rely on it for persistence. All hooks are synchronous and return nothing.

Optional 2D physics (inside frame or lifecycle callbacks as described above):

- `physics.configure({gravity:0, softening:1, theta:0, drag:0, restitution:1, friction:0, walls:false, collisions:false, cursorStrength:0, cursorRadius:100, ax:0, ay:0})`.
  Unspecified options reset to these defaults. Gravity uses softened inverse
  square attraction; theta=0 is exact (≤256 bodies), theta=0.25 selects
  Barnes–Hut (≤1,024). Positive cursor strength attracts, negative repels.
  Radius and softening must be ≥0.001. Restitution 0…1; drag/friction ≥0.
- Add bodies once: `const id=physics.add(x,y,0,0,1,1,false,0)`
  (defaults after x,y are vx,vy,mass,radius,fixed,life; mass ≥0.0001, radius ≥0.001). Zero life is permanent.
  Fixed bodies must have zero velocity and life. Up to 128 colliding disks.
- `physics.spring(idA,idB,restLength,stiffness,damping=0)` joins two permanent
  bodies, up to 2,048 springs. Specify consistent world units. Avoid excessive
  stiffness and close gravitational encounters.
- In frame mode call `physics.advance()` once per frame, then `physics.read(id)` for
  `{x,y,vx,vy,mass,radius,spin,life}` or null if expired. Drop dead IDs before
  spawning replacements; slots are reused. `physics.clear()` resets the world.

Verify your own source using the repository CLI (Python 3.8+, CMake build
in Scenes/README.md). From the repository root, replace MyScene with the
working folder. Use `.build/scenes/Release/paneo_scene_runner.exe` on Windows.

```sh
python3 Scenes/check.py MyScene --runner .build/scenes/paneo_scene_runner --preview
python3 Scenes/check.py MyScene --runner .build/scenes/paneo_scene_runner --size 4800 1440 --cursor 900 600
python3 Scenes/check.py MyScene --runner .build/scenes/paneo_scene_runner --size 480 960 --pack MyScene.paneowallpaper
```

Exercise resizing and control changes halfway through a run by adding
`--resize 800 600 --change '{"speed":1.5}'` (use a parameter from your manifest).
Only `--preview` needs Pillow ≥9.1. Without `--runner`, checking is structural
only. Try the lowest and highest control values. Confirm that the scene
looks good in Paneo's preview before applying it. Report any missing checks.
