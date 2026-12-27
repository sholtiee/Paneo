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
coordinates first. Recreate for a new scene, settings or changed world
geometry. Copy the frame before the next call, render the same snapshot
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
