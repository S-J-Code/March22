"""Build a test-only PCK with an opt-in FX warmup bypass."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess

from run import ROOT, fingerprint


def main():
    p=argparse.ArgumentParser()
    p.add_argument("--manifest",type=Path,required=True)
    p.add_argument("--out",type=Path,required=True)
    p.add_argument("--console",required=True)
    a=p.parse_args()
    a.out.mkdir(parents=True,exist_ok=True)
    source=(ROOT/"scripts/main.gd").read_bytes().decode("utf8")
    newline="\r\n" if "\r\n" in source else "\n"
    entry="func _load_mine_level(level_num: int) -> void:"+newline
    calls="\t\tGoreFX.warmup(world_manager, cam)"+newline+"\t\tExplosionFX.warmup(world_manager, cam)"+newline
    assert source.count(entry)==1 and source.count(calls)==1
    trace='\tprint("MINE_FX_TRACE ", JSON.stringify({"event": "entry", "us": Time.get_ticks_usec()}))'+newline
    source=source.replace(entry,entry+trace)
    replacement=[
        '\t\tvar _test_fx_skip: bool = OS.get_cmdline_user_args().has("--mine-skip-fx-warmup")',
        '\t\tvar _test_fx_start: int = Time.get_ticks_usec()',
        '\t\tif not _test_fx_skip:',
        '\t\t\tGoreFX.warmup(world_manager, cam)',
        '\t\tprint("MINE_FX_TRACE ", JSON.stringify({"event": "gore", "skipped": _test_fx_skip, "start_us": _test_fx_start, "end_us": Time.get_ticks_usec()}))',
        '\t\t_test_fx_start = Time.get_ticks_usec()',
        '\t\tif not _test_fx_skip:',
        '\t\t\tExplosionFX.warmup(world_manager, cam)',
        '\t\tprint("MINE_FX_TRACE ", JSON.stringify({"event": "explosion", "skipped": _test_fx_skip, "start_us": _test_fx_start, "end_us": Time.get_ticks_usec()}))',
    ]
    source=source.replace(calls,newline.join(replacement)+newline)
    override=a.out/"main-test.gd"
    override.write_bytes(source.encode("utf8"))
    rows=json.loads(a.manifest.read_text(encoding="utf-8-sig"))
    matches=[r for r in rows if r["res"]=="res://scripts/main.gd"]
    assert len(matches)==1
    matches[0]["path"]=str(override.resolve())
    manifest=a.out/"pack-files.json"
    manifest.write_text(json.dumps(rows),encoding="utf8")
    pack=a.out/"March22-warmup-test.pck"
    subprocess.run([a.console,"--headless","--path",str(ROOT),"--script",
        "res://tests/mine_lan_method/pack.gd","--",str(manifest.resolve()),str(pack.resolve())],check=True)
    (a.out/"build.json").write_text(json.dumps({"source_fingerprint":fingerprint(),
        "override_sha256":hashlib.sha256(override.read_bytes()).hexdigest(),
        "pck_sha256":hashlib.sha256(pack.read_bytes()).hexdigest()},indent=2),encoding="utf8")


if __name__=="__main__":
    main()
