#!/usr/bin/env python3
# Copyright 2026 rcspam
# SPDX-License-Identifier: GPL-2.0-or-later
"""Applies changes to the user's own webcams (my-webcams.json), as
contents/ui/js/core/camOps.js gives them: a JSON list of { "op": "set", "i",
"url", "cam" }, { "op": "del", "i", "url" }, { "op": "ins", "i", "cam" }
and { "op": "add", "cam" } (at the end) or { "op": "new", "cam" } (the same,
unless a camera of the file has its address already), in order; nothing is
written when one does not fit the file. Only the changes go through the
command line: a whole list of thousands of cameras is longer than one
argument may be.

    python3 -I my-webcams-ops.py my-webcams.json OPS
"""
import json
import os
import sys


def apply(cams, ops):
    for o in ops:
        if not isinstance(o, dict):
            raise ValueError("bad step")
        op, i = o.get("op"), o.get("i")
        if op == "new" and isinstance(o.get("cam"), dict):
            url = str(o["cam"].get("url", "")).strip()
            if not any(isinstance(c, dict) and str(c.get("url", "")).strip() == url for c in cams):
                cams.append(o["cam"])
            continue
        if op == "add" and isinstance(o.get("cam"), dict):
            cams.append(o["cam"])
            continue
        if not isinstance(i, int) or isinstance(i, bool):
            raise ValueError("bad index")
        # The camera replaced or removed is the one meant (the file may
        # have changed meanwhile, from the settings or the map).
        if op in ("del", "set") and "url" in o and 0 <= i < len(cams) and (
                not isinstance(cams[i], dict) or str(cams[i].get("url", "")).strip() != str(o["url"]).strip()):
            raise ValueError("not the camera meant")
        if op == "del" and 0 <= i < len(cams):
            del cams[i]
        elif op == "set" and 0 <= i < len(cams) and isinstance(o.get("cam"), dict):
            cams[i] = o["cam"]
        elif op == "ins" and 0 <= i <= len(cams) and isinstance(o.get("cam"), dict):
            cams.insert(i, o["cam"])
        else:
            raise ValueError("step does not fit the list")
    return cams


def main():
    path, ops = sys.argv[1], json.loads(sys.argv[2])
    try:
        with open(path, encoding="utf-8") as fh:
            cams = json.load(fh)
    except FileNotFoundError:
        cams = []
    if not isinstance(cams, list) or not isinstance(ops, list):
        sys.exit(1)
    cams = apply(cams, ops)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path + ".new", "w", encoding="utf-8") as fh:
        json.dump(cams, fh, indent=1, ensure_ascii=False)
        fh.write("\n")
    os.replace(path + ".new", path)


if __name__ == "__main__":
    try:
        main()
    except (ValueError, IndexError):
        sys.exit(1)
