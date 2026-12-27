"""Exercise authored examples, parameter endpoints and package rejection."""
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import zipfile

root = Path(__file__).resolve().parents[1]
runner = Path(sys.argv[1])


def cli(folder, *options, valid=True):
    result = subprocess.run([sys.executable, root / "check.py", folder, *options],
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=30)
    if (result.returncode == 0) != valid:
        raise RuntimeError(f"{folder.name}: {result.stderr.decode(errors='replace')}")
    return result.stdout


with tempfile.TemporaryDirectory() as tmp:
    for folder in [root / "Template", *sorted((root / "Examples").iterdir())]:
        if not folder.is_dir():
            continue
        target = Path(tmp) / folder.name
        shutil.copytree(folder, target)
        archive = target.with_suffix(".paneowallpaper")
        frame = cli(target, "--runner", runner, "--frame", "--pack", archive,
                    "--frames", "381" if folder.name == "Fireflies" else "61", "--fps", "30")
        if not json.loads(frame)["commands"]:
            raise RuntimeError("Empty example")
        with zipfile.ZipFile(archive) as check:
            if set(check.namelist()) != {"manifest.json", "scene.js", "preview.png"}:
                raise RuntimeError("Non-flat archive")
        if folder.name == "Template":
            updated = cli(target, "--runner", runner, "--frame", "--resize", "700", "450",
                          "--change", '{"color":"#DECAFB","speed":1.5}', "--frames", "10")
            if b"#DECAFB" not in updated or json.loads(updated)["commands"][-1][1:3] != [350, 225]:
                raise RuntimeError("resize or settings callback failed")
            for bad in ['{"color":"blue"}', '{"speed":4}', '{"cursor":1}', '{"unknown":true}']:
                cli(target, "--runner", runner, "--change", bad, valid=False)
        metadata = target / "manifest.json"
        m = json.loads(metadata.read_text(encoding="utf-8"))
        for bound, dimensions in [("min", (480, 960)), ("max", (4800, 1440))]:
            for p in m["parameters"]:
                if p["type"] == "number":
                    p["default"] = p[bound]
                elif p["type"] == "boolean":
                    p["default"] = bound == "max"
            metadata.write_text(json.dumps(m), encoding="utf-8")
            cli(target, "--runner", runner, "--size", *map(str, dimensions), "--cursor", "210", "220",
                "--frames", "31")
        m["parameters"].append(m["parameters"][0])
        metadata.write_text(json.dumps(m), encoding="utf-8")
        cli(target, valid=False)
        shutil.copyfile(folder / "manifest.json", metadata)
        (target / "preview.png").write_bytes(b"not a PNG")
        cli(target, valid=False)
        print(f"{folder.name}: defaults, portrait, panorama, archive, invalid inputs OK")
