# Paneo scene runtime

A C++17 static library with a [C ABI](include/paneo_scene.h) and a pinned
[QuickJS-ng](vendor/README.md) interpreter. No dependency is downloaded
during configuration or execution. Build from the repository root with
CMake 3.20+ and a recent Apple Clang or Visual Studio 2022 (17.8+,
Desktop development with C++, Windows 10 SDK).

macOS 14+, Universal 2:

```sh
cmake -S Scenes -B .build/scenes -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 '-DCMAKE_OSX_ARCHITECTURES=arm64;x86_64'
cmake --build .build/scenes --parallel
ctest --test-dir .build/scenes --output-on-failure
```

Windows 10 22H2 x64, Developer PowerShell:

```powershell
cmake -S Scenes -B .build/scenes -G "Visual Studio 17 2022" -A x64
cmake --build .build/scenes --config Release --parallel
ctest --test-dir .build/scenes -C Release --output-on-failure
```

The target is `paneo_scene`. Link `libpaneo_scene.a` with libc++ on macOS;
use `Release/paneo_scene.lib` with /MT and /STACK:8388608 on Windows
(/MTd for Debug). Include [the QuickJS license](vendor/quickjs/LICENSE)
in the distribution. If embedding with `add_subdirectory`, link the CMake
target and set `BUILD_TESTING=OFF` for packaging.

## Host contract

Use one instance per playback group. A single serial executor calls
`paneo_scene_create(source, parametersJSON, seed)`, checks
`paneo_scene_error`, and calls `paneo_scene_frame` once per logical frame.
Use monotonic elapsed seconds excluding pauses. First call and gaps over
250 ms produce a zero delta. Convert cursor input into logical scene
coordinates first. Recreate for new source. To preserve simulation state
when changing controls, pass the complete validated settings object to
`paneo_scene_set_parameters`. It returns 1 for success and 0 for terminal
failure. Multiple replacements before a frame coalesce into the last one.
Changing the viewport triggers the resize hook. Recreating for settings or
size changes also works, but resets the simulation. Copy the frame before
the next call, render the same snapshot
on every surface and destroy the instance on shutdown or failure.

Pass UTF-8 JS source (≤512 KiB) and a JSON object (≤64 KiB, defaults
resolved by the host), both without embedded NUL. The result is UTF-8:

```json
{"background":"#101820","commands":[["circle",12,34,10,"#FFFFFF",1],["line",0,1,2,3,1,"#112233",0.5],["rect",0,0,10,20,"#AABBCC",1]]}
```

Coordinates start at the world top left, y down. Circle: center, radius;
line: endpoints, width; rectangle: top-left, width, height. Each ends in
RGB and opacity. Render in array order with source-over blending. Enforce
the same limits again on the receiving side: 4,096 commands and 512 KiB
per frame, finite coordinates of magnitude ≤1,000,000, nonnegative sizes,
opacity in [0,1], colors matching `#[0-9a-fA-F]{6}`.

**Isolation:** the library is not an OS sandbox. Execute untrusted scenes
only in a dedicated low-privilege service, without access to files, network,
system input or app APIs. Enforce an independent process watchdog and
memory cap. JS heap (32 MiB), JS stack (192 KiB) and cooperative time limits
(150 ms setup, 50 ms per frame) are backstops, not hard process limits.
No QuickJS libc bindings, module loader or browser APIs are installed.
Never pass executable code through the parameter object.

## Lifecycle

The original `frame(state)` contract stays available. Alternatively export a
global `render(state)` and optional handlers as shown by [Template](Template).
In order: `init(state)` once, `resize(width,height,state)` initially and as
needed, `onSettingsChanged(params,state)` initially and after a replacement,
zero or more `update(dt,state)` calls, then `render(state)`. The update clock
starts at zero and increments by 1/120 s; in update, state.time reflects
that clock, while render receives the host's elapsed time. state.tick counts
simulation ticks. All substeps use the latest pointer sample. Physics steps
once per update (explicitly or automatically), with read-only access from
render. Optional `dispose()` runs on normal destruction of a healthy,
started scene with a cooperative 15 ms budget; keep the external watchdog
in force until destruction completes. Disposal is not promised on failure
or process termination.

Both modes can call `linearGradient` (two RGB colors, 2–128 bands) and
`pixelImage` (up to 64 × 64 RGB or transparent cells). Both emit the existing
rect primitives. The original size and command limits apply to their output.

## Physics and reproducibility

One world advances in steps of 1/120 s; rendering may sample the same
state more than once. Kick–drift–kick integrates conservative forces. A
pair with separation vector r (from i toward j) contributes acceleration
`G m_j r / (|r|² + ε²)^(3/2)` to i. Positive softening ε is part of the
model, also used in the potential-energy reference. Exact mode applies
equal and opposite forces. Barnes–Hut accepts a cell only if the target
lies outside and cell width / distance to center of mass < θ. It does not
guarantee exact pair symmetry.

Hooke springs use their instantaneous axial displacement and an exponential
axial dashpot. Spring stiffness and connected masses bound the substep
size; the solver refuses cases requiring more than eight substeps. Disk
collisions use continuous time of impact during each linear drift,
normal restitution and Coulomb friction with solid-disk rotational inertia.
Contact events are sequential, not a simultaneous rigid-contact solve.
Initial overlaps are projected apart. Dense stacks, extreme gravitational
accelerations, and singular or near-singular initial states need suitable
author-selected scales. The solver rejects configurations exceeding its
work, coordinate, velocity or contact budgets. Lifetimes are rounded up to
simulation ticks. Cursor forces, external acceleration, damping, fixed
anchors and inelastic contacts exchange energy with the environment.

Run `ctest --test-dir .build/scenes -V` (add `-C Release` on Windows).
The reference suite measures maximum relative energy drift over 100
circular orbits at 600 steps/orbit (≤0.01%), the period of a linear
oscillator against 2π√(m/k) (relative error ≤0.5%), and normalized RMS
acceleration error √(Σ|a−a_ref|² / Σ|a_ref|²) for 1,024 uniform and
clustered bodies at θ=0.25 (≤1%). It also checks unequal-mass impacts,
wall friction/spin, particle expiry, and 30/60/120/144 Hz playback with
identical steady input. These are fixture tolerances, not accuracy
guarantees for arbitrary parameter sets or bitwise parity across CPUs.

## Creating scenes

Copy [Template](Template) into your own directory. The instructions for an
author or coding agent are in [English](Agent.en.md) and [Russian](Agent.ru.md).
See [Orbits](Examples/Orbits) for gravity, [Billiards](Examples/Billiards)
for continuous contact, [Silk](Examples/Silk) for springs, and
[Fireflies](Examples/Fireflies) for finite-life particles.

Python 3.8+ is required for package verification. Native tests and the
author utility are enabled by default for a standalone CMake build.
If previously disabled, configure with
`-DBUILD_TESTING=ON -DPANEO_BUILD_SCENE_RUNNER=ON` and rebuild.

```sh
python3 Scenes/check.py Scenes/Template
python3 Scenes/check.py Scenes/Examples/Orbits --runner .build/scenes/paneo_scene_runner --frames 121 --frame
python3 Scenes/check.py Scenes/Template --runner .build/scenes/paneo_scene_runner --resize 800 600 --change '{"speed":1.5}'
python3 Scenes/check.py Scenes/Template --pack .build/template.paneowallpaper
```

The check without a runner validates the directory, settings and preview
without evaluating JS. Use `--runner` **only on your own source**: the
offline development executable does not provide the app's OS sandbox.
Use `--preview` to replace the thumbnail with the final frame (optional
Pillow 9.1+). `--pack` writes a new archive outside the input directory
and refuses to overwrite an existing file.
