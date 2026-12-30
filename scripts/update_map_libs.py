#!/usr/bin/env python3
"""Put another MapLibre GL JS version into the widget (the radar map's library).

    python3 scripts/update_map_libs.py --check     # bundled and latest version
    python3 scripts/update_map_libs.py 6.13.0      # or: latest

Downloads the package from the npm registry, checks it against the registry's
checksum and replaces contents/ui/map/web/vendor/maplibre-gl/. The page needs
no edit. Try the radar map in Plasma afterwards.
"""
import base64
import hashlib
import io
import json
import re
import sys
import tarfile
import urllib.request
from pathlib import Path

DEST = Path(__file__).resolve().parent.parent / "contents/ui/map/web/vendor/maplibre-gl"
REGISTRY = "https://registry.npmjs.org/maplibre-gl/"
ENTRY = ["maplibre-gl.mjs", "maplibre-gl-worker.mjs"]
RELATIVE_IMPORT = re.compile(r"""(?:\bfrom|\bimport)\s*\(?\s*[`'"]\./([\w.-]+\.mjs)[`'"]""")


def fetch(url):
    with urllib.request.urlopen(url, timeout=60) as reply:
        return reply.read()


def main(argv):
    if len(argv) != 1:
        sys.exit(__doc__)
    bundled = (DEST / "VERSION").read_text().strip()
    if argv[0] == "--check":
        latest = json.loads(fetch(REGISTRY + "latest"))["version"]
        print(f"bundled {bundled}, latest {latest}")
        return
    info = json.loads(fetch(REGISTRY + argv[0]))
    algorithm, digest = info["dist"]["integrity"].split("-", 1)
    data = fetch(info["dist"]["tarball"])
    if base64.b64encode(hashlib.new(algorithm, data).digest()).decode() != digest:
        sys.exit("checksum mismatch, nothing changed")

    with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as package:
        def read(name):
            try:
                return package.extractfile("package/" + name).read()
            except KeyError:
                sys.exit(f"{info['version']} has no {name}: its layout changed, nothing changed")

        files = {name: read("dist/" + name) for name in ENTRY + ["maplibre-gl.css"]}
        files["LICENSE.txt"] = read("LICENSE.txt")
        # Code the two entry files share, in versions that split it off.
        todo = list(ENTRY)
        while todo:
            for name in RELATIVE_IMPORT.findall(files[todo.pop()].decode("utf-8")):
                if name not in files:
                    files[name] = read("dist/" + name)
                    todo.append(name)

    for old in DEST.iterdir():
        old.unlink()
    for name, content in files.items():
        (DEST / name).write_bytes(content)
    (DEST / "VERSION").write_text(info["version"] + "\n")
    size = sum(len(c) for c in files.values())
    print(f"MapLibre GL JS {bundled} -> {info['version']} ({size / 1e6:.1f} MB, {len(files)} files)")


if __name__ == "__main__":
    main(sys.argv[1:])
