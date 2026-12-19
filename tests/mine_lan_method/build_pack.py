"""Build one raw-resource PCK with the current imported project resources."""
import argparse
import json
from pathlib import Path
import subprocess
from run import ROOT


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--godot", required=True)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    files = [ROOT / name for name in ("project.godot", "icon.svg", "icon.svg.import")]
    dirs = ["scripts", "scenes", "data", "assets", "shaders", "animations", "addons",
            "tests/mine_lan_method", ".godot/imported"]
    dirs.extend(p.name for p in ROOT.glob("project_*") if p.is_dir())
    for name in dirs:
        files.extend(p for p in (ROOT / name).rglob("*") if p.is_file()
                     and "__pycache__" not in p.parts and p.suffix != ".pyc")
    for name in ("global_script_class_cache.cfg", "uid_cache.bin", "scene_groups_cache.cfg"):
        p = ROOT / ".godot" / name
        if p.exists():
            files.append(p)
    rows = [{"res": "res://" + p.relative_to(ROOT).as_posix(), "path": str(p)}
            for p in sorted(set(files))]
    manifest = out / "pack-files.json"
    manifest.write_text(json.dumps(rows), encoding="utf8")
    subprocess.run([args.godot, "--headless", "--path", str(ROOT), "--script",
                    "res://tests/mine_lan_method/pack.gd", "--", str(manifest),
                    str(out / "March22-S4.pck")], check=True)


if __name__ == "__main__":
    main()
