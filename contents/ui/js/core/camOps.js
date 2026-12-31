.pragma library
/*
 * Copyright 2026 rcspam
 * SPDX-License-Identifier: GPL-2.0-or-later
 *
 * The user's own webcams (my-webcams.json) are saved step by step: only
 * what changed goes to contents/scripts/my-webcams-ops.py, since a whole
 * list of thousands of cameras is longer than a command may be (128 KB
 * for one argument on Linux).
 */

/** What the map keeps of a camera (glue-webcams.js userCams), the same
    whatever the order of its fields: a camera read from the file and the
    same one sent back by the map are equal. */
function camKey(c) {
    if (!c || typeof c !== "object")
        return "";
    var at = Array.isArray(c.at) && c.at.length === 2 ? [+c.at[0], +c.at[1]] : null;
    return JSON.stringify([+c.lon, +c.lat, String(c.name || "").slice(0, 80), String(c.url || "").trim(), String(c.page || "").trim(),
        c.script ? 1 : 0, c.controls === 0 ? 0 : 1, c.type || "", c.ct || "", c.co || "", at, [].concat(c.cat || [])]);
}

/** The steps from list a to list b, applied in order: { op: "set", i, url,
    cam }, { op: "del", i, url } and { op: "ins", i, cam }, url being the
    address of the camera replaced or removed: a file changed meanwhile
    elsewhere is then left alone. Only the cameras between the
    same first ones and the same last ones are sent. */
function camOps(a, b) {
    a = Array.isArray(a) ? a : [];
    b = Array.isArray(b) ? b : [];
    var key = camKey;
    var p = 0;
    while (p < a.length && p < b.length && key(a[p]) === key(b[p]))
        p++;
    var s = 0;
    while (s < a.length - p && s < b.length - p && key(a[a.length - 1 - s]) === key(b[b.length - 1 - s]))
        s++;
    var gone = a.length - s - p, come = b.length - s - p;
    var same = Math.min(gone, come), ops = [];
    for (var k = 0; k < same; k++)
        ops.push({ op: "set", i: p + k, url: String(a[p + k].url || ""), cam: b[p + k] });
    for (k = same; k < gone; k++)
        ops.push({ op: "del", i: p + same, url: String(a[p + k].url || "") });
    for (k = same; k < come; k++)
        ops.push({ op: "ins", i: p + k, cam: b[p + k] });
    return ops;
}
