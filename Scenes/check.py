#!/usr/bin/env python3
"""Check a Paneo authoring directory. No code executes without --runner."""
import argparse
import io
import json
import math
from pathlib import Path
import re
import struct
import subprocess
import sys
import zipfile
import zlib

FILES = {"manifest.json": 65536, "scene.js": 524288, "preview.png": 2097152}


def require(ok, message):
    if not ok:
        raise ValueError(message)


def unique(pairs):
    obj = {}
    for key, value in pairs:
        require(key not in obj, f"Duplicate JSON key: {key}")
        obj[key] = value
    return obj


def text(value, limit=80):
    return (isinstance(value, str) and value.strip() and len(value) <= limit
            and "\x00" not in value and value.encode("utf-8"))


def numeric(value):
    return type(value) in (float, int) and abs(value) <= 1e6 and math.isfinite(value)


def settings(manifest):
    require(type(manifest) is dict and type(manifest.get("schemaVersion")) is int
            and manifest["schemaVersion"] == 1, "Expected schemaVersion 1")
    require(re.fullmatch(r"[a-z][a-z0-9._-]{0,63}", manifest.get("id", "")), "Invalid scene id")
    require(manifest.get("entry") == "scene.js" and manifest.get("preview") == "preview.png",
            "Use entry=scene.js and preview=preview.png")
    require(text(manifest.get("name")), "Invalid name")
    for key in ("nameRu", "description", "descriptionRu"):
        if key in manifest:
            require(text(manifest[key], 80 if key == "nameRu" else 512), f"Invalid {key}")
    params = manifest.get("parameters")
    require(type(params) is list and len(params) <= 32, "Expected up to 32 parameters")
    result = {}
    for p in params:
        require(type(p) is dict, "Parameter must be an object")
        key = p.get("id", "")
        require(re.fullmatch(r"[A-Za-z][A-Za-z0-9_]{0,31}", key)
                and key not in {"constructor", "prototype", "__proto__"} and key not in result,
                f"Invalid or duplicate parameter: {key}")
        require(text(p.get("label")) and ("labelRu" not in p or text(p["labelRu"])),
                f"Invalid label: {key}")
        kind, value = p.get("type"), p.get("default")
        if kind == "number":
            lo, hi, step = p.get("min"), p.get("max"), p.get("step")
            require(all(map(numeric, (lo, hi, step, value))) and lo <= value <= hi
                    and lo < hi and step > 0, f"Invalid number parameter: {key}")
        elif kind == "boolean":
            require(type(value) is bool, f"Expected boolean: {key}")
        elif kind == "color":
            require(isinstance(value, str) and re.fullmatch(r"#[a-fA-F0-9]{6}", value),
                    f"Expected #RRGGBB: {key}")
        else:
            raise ValueError(f"Unknown parameter type: {kind}")
        result[key] = value
    return result


def check_png(data):
    require(data.startswith(b"\x89PNG\r\n\x1a\n"), "Missing PNG signature")
    offset, compressed, header = 8, bytearray(), None
    while offset + 12 <= len(data):
        size, tag = struct.unpack_from(">I4s", data, offset)
        start = offset + 8
        end = start + size
        require(end + 4 <= len(data) and zlib.crc32(data[offset + 4:end])
                == struct.unpack_from(">I", data, end)[0], "Invalid PNG chunk")
        if header is None:
            require(tag == b"IHDR" and size == 13, "Missing IHDR")
            header = struct.unpack_from(">IIBBBBB", data, start)
            w, h, depth, mode, compression, filtering, interlace = header
            require(0 < w <= 2048 and 0 < h <= 2048, "Maximum PNG dimensions: 2048x2048")
            require(depth == 8 and mode in (2, 6) and compression == filtering == interlace == 0,
                    "Use a non-interlaced RGB or RGBA 8-bit PNG")
        elif tag == b"IDAT":
            compressed.extend(data[start:end])
        elif tag == b"IEND":
            require(not size and end + 4 == len(data), "Invalid end of PNG")
            row = 1 + w * (3 if mode == 2 else 4)
            decoder = zlib.decompressobj()
            raw = decoder.decompress(compressed, h * row + 1)
            require(decoder.eof and not decoder.unused_data and len(raw) == h * row
                    and all(code <= 4 for code in raw[::row]), "Invalid PNG pixels")
            return
        elif tag in (b"IHDR", b"acTL"):
            raise ValueError("Use a single static PNG")
        offset = end + 4
    raise ValueError("Incomplete PNG")


def preview(snapshot, w, h):
    # Pillow is optional; the normal checker and all native tests need no pip packages.
    from PIL import Image, ImageDraw
    scale = 2
    image = Image.new("RGB", (scale * w, scale * h), snapshot["background"])
    draw = ImageDraw.Draw(image, "RGBA")
    for kind, *coords, rgb, opacity in snapshot["commands"]:
        color = (*bytes.fromhex(rgb[1:]), round(255 * opacity))
        values = [round(scale * v) for v in coords]
        if kind == "circle":
            x, y, radius = values
            draw.ellipse((x - radius, y - radius, x + radius, y + radius), fill=color)
        elif kind == "rect":
            x, y, width, height = values
            draw.rectangle((x, y, x + width, y + height), fill=color)
        elif kind == "line":
            draw.line(values[:4], fill=color, width=max(1, values[4]))
    result = io.BytesIO()
    image.resize((w, h), Image.Resampling.LANCZOS).save(result, format="PNG")
    return result.getvalue()


def check(args):
    folder = args.folder
    names = {p.name for p in folder.iterdir()}
    require(names == set(FILES) or (args.preview and names == set(FILES) - {"preview.png"}),
            "Expected only manifest.json, scene.js and preview.png")
    files = {}
    for name in sorted(names):
        path = folder / name
        require(not path.is_symlink() and path.is_file() and path.stat().st_size <= FILES[name],
                f"Invalid file or size: {name}")
        files[name] = path.read_bytes()
    source = files["scene.js"].decode("utf-8")
    require(source.strip() and "\x00" not in source, "Empty scene or NUL in source")
    manifest = json.loads(files["manifest.json"].decode("utf-8"), object_pairs_hook=unique)
    defaults = settings(manifest)
    if args.runner:
        w, h = args.size
        require(0 < w <= 1000000 and 0 < h <= 1000000 and 1 <= args.frames <= 3600
                and 1 <= args.fps <= 240, "Invalid dimensions, frame count or FPS")
        x, y = args.cursor or (0, 0)
        config = [w, h, args.fps, args.frames, x, y, int(args.cursor is not None)]
        data = json.dumps(defaults).encode() + b"\n"
        if args.resize or args.change is not None:
            require(args.frames >= 2, "Scene changes need at least two frames")
            w, h = args.resize or args.size
            require(0 < w <= 1000000 and 0 < h <= 1000000, "Invalid resized dimensions")
            config.extend([w, h])
            if args.change is not None:
                overrides = json.loads(args.change, object_pairs_hook=unique)
                require(type(overrides) is dict and overrides.keys() <= defaults.keys(),
                        "Expected an object with known parameter IDs")
                modified = [dict(p, default=overrides.get(p["id"], p["default"]))
                            for p in manifest["parameters"]]
                data += json.dumps(settings(dict(manifest, parameters=modified))).encode()
            data += b"\n"
        result = subprocess.run([str(args.runner.resolve()), *map(str, config)],
                                input=data + files["scene.js"],
                                stdout=subprocess.PIPE, timeout=30, check=True)
        snapshot = json.loads(result.stdout)
        if args.preview:
            require(w <= 2048 and h <= 2048, "Use a preview size up to 2048x2048")
            png = preview(snapshot, w, h)
            require(len(png) <= FILES["preview.png"], "Preview exceeds 2 MiB; reduce --size")
            check_png(png)
            (folder / "preview.png").write_bytes(png)
            files["preview.png"] = png
        if args.frame:
            print(result.stdout.decode("utf-8").strip())
    check_png(files["preview.png"])
    if args.pack:
        require(args.pack.resolve().parent != folder.resolve(), "Write the archive outside the scene")
        with zipfile.ZipFile(args.pack, "x", compression=zipfile.ZIP_DEFLATED) as archive:
            for name in FILES:
                archive.writestr(name, files[name])
    print(f"{manifest['id']}: valid package, {len(defaults)} controls" +
          (f", {args.frames} frames at {args.fps} fps" if args.runner else " (JS not executed)"),
          file=sys.stderr)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    parser.add_argument("--runner", type=Path, help="execute your own JS with the built paneo_scene_runner")
    parser.add_argument("--size", type=int, nargs=2, default=(960, 540), metavar=("WIDTH", "HEIGHT"))
    parser.add_argument("--frames", type=int, default=121)
    parser.add_argument("--fps", type=int, default=60)
    parser.add_argument("--cursor", type=int, nargs=2, metavar=("X", "Y"))
    parser.add_argument("--resize", type=int, nargs=2, metavar=("WIDTH", "HEIGHT"),
                        help="change the viewport halfway through the run")
    parser.add_argument("--change", metavar="JSON", help="override settings halfway through the run")
    parser.add_argument("--frame", action="store_true", help="print final command JSON")
    parser.add_argument("--preview", action="store_true", help="replace preview.png (requires Pillow 9.1+)")
    parser.add_argument("--pack", type=Path, help="write a new flat ZIP .paneowallpaper")
    args = parser.parse_args()
    if (args.frame or args.preview or args.resize or args.change is not None) and not args.runner:
        parser.error("--frame, --preview, --resize and --change require --runner")
    try:
        check(args)
    except (ValueError, TypeError, RecursionError, OSError, ImportError,
            subprocess.SubprocessError, zlib.error, struct.error) as error:
        parser.exit(1, f"Invalid scene: {error}\n")


if __name__ == "__main__":
    main()
