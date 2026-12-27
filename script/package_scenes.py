#!/usr/bin/env python3
"""Build a self-contained, reproducible Paneo scene source kit, without running JS."""
import argparse
import hashlib
import io
from pathlib import Path
import subprocess
import sys
import tempfile
import zipfile


ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "dist" / "Paneo-Scenes-Starter-Kit.zip"
EXAMPLES = ("Billiards", "Fireflies", "Orbits", "Silk")
PACKAGE = ("manifest.json", "preview.png", "scene.js")
# Explicit distribution list. Never include a developer's other scenes,
# credentials, local caches, compiler output, or editor files.
SOURCES = (
    "Agent.en.md", "Agent.ru.md", "README.md", "CMakeLists.txt", "check.py",
    "include/paneo_scene.h", "src/physics.cpp", "src/physics.hpp",
    "src/physics_js.inc", "src/drawing_js.inc", "src/scene.cpp", "tools/runner.cpp",
    "tests/packages.py", "tests/runtime.cpp", "tests/physics.cpp",
    "vendor/README.md",
)
ENGINE = (
    "LICENSE", "builtin-array-fromasync.h", "builtin-iterator-zip-keyed.h",
    "builtin-iterator-zip.h", "cutils.h", "dtoa.c", "dtoa.h", "libregexp-opcode.h",
    "libregexp.c", "libregexp.h", "libunicode-table.h", "libunicode.c",
    "libunicode.h", "list.h", "quickjs-atom.h", "quickjs-c-atomics.h",
    "quickjs-opcode.h", "quickjs.c", "quickjs.h",
)
INTRO = """# Paneo Scenes Starter Kit

**English.** Four ready-to-import wallpapers are in Packages/. Extract this
kit and open an individual .paneowallpaper file in Paneo. The editable
examples are in Scenes/Examples/. Copy Scenes/Template to start a new one.
Give Scenes/Agent.en.md to your coding assistant. For offline development,
build the SDK with the local toolchain per Scenes/README.md, running its
commands from this folder. All runtime sources and tests are included.

**Русский.** В папке Packages лежат четыре готовых файла .paneowallpaper.
Распакуйте этот архив и импортируйте любой из них в Paneo. Исходники
примеров находятся в Scenes/Examples/. Чтобы создать свои обои, скопируйте
Scenes/Template. Задание для агента находится в Scenes/Agent.ru.md.
Для автономной разработки выполните команды из Scenes/README.md из корня
этой папки. Все исходники движка и тесты включены в комплект.

Prerequisites / Что понадобится: Python 3.8+, CMake 3.20+, Apple Clang
(macOS 14+) or Visual Studio 2022 17.8+ (Windows x64). Pillow ≥9.1 is
optional for regenerating thumbnails only / нужен только для создания превью.

Static check / Проверка структуры: `python3 Scenes/check.py Scenes/Template`
Use the CLI runner only for code you trust. It is not the application's
sandbox / Запускайте CLI только для доверенного исходного кода: в нём нет
системной изоляции приложения.

Licenses / Лицензии: LICENSE (Paneo), Scenes/vendor/quickjs/LICENSE (QuickJS-ng).
Checksums / Контрольные суммы: SHA256SUMS.
"""


def source(name):
    path = ROOT / name
    if not path.is_file() or path.is_symlink() or ROOT not in path.resolve().parents:
        raise ValueError(f"Missing or invalid source file: {name}")
    return path.read_bytes()


def archive(files):
    stream = io.BytesIO()
    with zipfile.ZipFile(stream, "w") as out:
        for name, data in sorted(files.items()):
            item = zipfile.ZipInfo(name, date_time=(2026, 1, 1, 0, 0, 0))
            item.create_system = 3
            item.external_attr = 0o100644 << 16
            out.writestr(item, data, compress_type=zipfile.ZIP_DEFLATED)
    return stream.getvalue()


def kit():
    files = {"LICENSE": source("LICENSE"), "README.md": INTRO.encode("utf-8")}
    paths = [*SOURCES, *("vendor/quickjs/" + name for name in ENGINE)]
    for name in paths:
        files["Scenes/" + name] = source("Scenes/" + name)
    for name in (*EXAMPLES, "Template"):
        folder = "Scenes/" + ("Template" if name == "Template" else "Examples/" + name)
        subprocess.run([sys.executable, ROOT / "Scenes/check.py", ROOT / folder], check=True)
        scene = {part: source(folder + "/" + part) for part in PACKAGE}
        files.update({folder + "/" + part: data for part, data in scene.items()})
        if name != "Template":
            files[f"Packages/{name}.paneowallpaper"] = archive(scene)
    files["SHA256SUMS"] = "".join(
        f"{hashlib.sha256(data).hexdigest()}  {name}\n"
        for name, data in sorted(files.items())
    ).encode("utf-8")
    return files


def verify(path, expected):
    with zipfile.ZipFile(path) as kit_zip:
        if sorted(kit_zip.namelist()) != sorted(expected):
            raise ValueError("Unexpected, duplicate or missing kit entries")
        for entry in kit_zip.infolist():
            name = entry.filename
            if entry.file_size != len(expected[name]) or kit_zip.read(entry) != expected[name]:
                raise ValueError(f"Wrong contents: {name}")
            if name.endswith(".paneowallpaper"):
                with zipfile.ZipFile(io.BytesIO(expected[name])) as scene:
                    if sorted(scene.namelist()) != sorted(PACKAGE):
                        raise ValueError(f"Wrong scene structure: {name}")
                    for part in PACKAGE:
                        if scene.read(part) != expected[f"Scenes/Examples/{Path(name).stem}/{part}"]:
                            raise ValueError(f"Mismatched editable copy: {name}/{part}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="verify the existing kit against the source tree")
    args = parser.parse_args()
    try:
        files = kit()
        if args.check:
            verify(OUT, files)
        else:
            OUT.parent.mkdir(exist_ok=True)
            with tempfile.TemporaryDirectory(dir=OUT.parent) as stage:
                pending = Path(stage) / OUT.name
                pending.write_bytes(archive(files))
                verify(pending, files)
                pending.replace(OUT)
        print(f"{OUT}: {len(files)} entries, {len(EXAMPLES)} importable scenes")
    except (OSError, ValueError, zipfile.BadZipFile, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Scene starter kit failed: {error}\n")


if __name__ == "__main__":
    main()
