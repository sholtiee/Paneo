#!/bin/bash
set -euo pipefail
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
build="$PROJECT_TEMP_DIR/OfflineScenes"
contents="$SCRIPT_OUTPUT_FILE_0/Contents"
resources="$SCRIPT_OUTPUT_FILE_1"
mkdir -p "$build" "$contents/MacOS" "$resources"
# Use the same architecture list as the containing app, including Universal 2.
cmake -S Scenes -B "$build" -G 'Unix Makefiles' -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 "-DCMAKE_OSX_ARCHITECTURES=${ARCHS// /;}" \
    -DBUILD_TESTING=OFF -DPANEO_BUILD_SCENE_RUNNER=OFF
cmake --build "$build" --parallel 4 --target paneo_scene
flags=()
for arch in $ARCHS; do flags+=(-arch "$arch"); done
xcrun clang++ "${flags[@]}" -isysroot "$SDKROOT" -mmacosx-version-min=14.0 \
    -std=c++17 -fobjc-arc -O2 -IScenes/include SceneService/main.mm \
    "$build/libpaneo_scene.a" -framework Foundation -o "$contents/MacOS/PaneoScene"
cp SceneService/Info.plist "$contents/Info.plist"
sign=()
if [[ "${ENABLE_HARDENED_RUNTIME:-NO}" == YES ]]; then sign+=(--options runtime); fi
if [[ "${EXPANDED_CODE_SIGN_IDENTITY:--}" != "-" ]]; then sign+=(--timestamp); fi
codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" ${sign[@]+"${sign[@]}"} \
    --entitlements SceneService/Scene.entitlements "$SCRIPT_OUTPUT_FILE_0"
ditto Scenes/Examples "$resources/Examples"
ditto Scenes/Template "$resources/Template"
cp Scenes/Agent.*.md "$resources/"
cp Scenes/vendor/quickjs/LICENSE "$resources/QuickJS-LICENSE.txt"
