/*
 * Copyright 2026  Petar Nedyalkov
 *
 * This program is free software; you can redistribute it and/or
 * modify it under the terms of the GNU General Public License as
 * published by the Free Software Foundation; either version 2 of
 * the License, or (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <http://www.gnu.org/licenses/>.
 */

.pragma library

// What config/backup/FileTransfer.qml needs to write and read a text file through
// the shell (the same helpers as in Advanced Digital Wellbeing).

// Single-quotes a value for the shell.
function shellQuote(s) {
    return "'" + String(s).replace(/'/g, "'\\''") + "'";
}

// The file path of a file:// URL (as a file dialog gives it), or "" when it is
// not a local file
function pathFromUrl(url) {
    var s = String(url || "");
    if (s.indexOf("file://") !== 0)
        return s.charAt(0) === "/" ? s : "";
    s = s.substring(7);
    try {
        return decodeURIComponent(s);
    } catch (e) {
        return s;
    }
}

// Text encoding ------------------------------------------------------------------
//
// The file is written and read through the shell (QML cannot write files), as
// base64, so the text has to be turned into bytes and back by hand.

var _B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

// String -> UTF-8 bytes (a list of numbers).
function utf8Encode(text) {
    var s = String(text)
    var out = []
    for (var i = 0; i < s.length; i++) {
        var c = s.charCodeAt(i)
        if (c >= 0xD800 && c <= 0xDBFF && i + 1 < s.length) {
            var d = s.charCodeAt(i + 1)
            if (d >= 0xDC00 && d <= 0xDFFF) {
                c = 0x10000 + ((c - 0xD800) << 10) + (d - 0xDC00)
                i++
            }
        }
        if (c >= 0xD800 && c <= 0xDFFF) {
            c = 0xFFFD
        }
        if (c < 0x80) {
            out.push(c)
        } else if (c < 0x800) {
            out.push(0xC0 | (c >> 6), 0x80 | (c & 63))
        } else if (c < 0x10000) {
            out.push(0xE0 | (c >> 12), 0x80 | ((c >> 6) & 63), 0x80 | (c & 63))
        } else {
            out.push(0xF0 | (c >> 18), 0x80 | ((c >> 12) & 63), 0x80 | ((c >> 6) & 63), 0x80 | (c & 63))
        }
    }
    return out
}

// UTF-8 bytes -> string. Bytes that are not valid UTF-8 become U+FFFD.
function utf8Decode(bytes) {
    var parts = []
    var chunk = []
    var i = 0
    var n = bytes.length
    var push = function (cp) {
        if (cp >= 0x10000) {
            cp -= 0x10000
            chunk.push(0xD800 + (cp >> 10), 0xDC00 + (cp & 1023))
        } else {
            chunk.push(cp)
        }
        if (chunk.length >= 8192) {
            parts.push(String.fromCharCode.apply(null, chunk))
            chunk = []
        }
    }
    while (i < n) {
        var b = bytes[i]
        var need = 0
        var cp = 0
        var min = 0
        if (b < 0x80) {
            push(b)
            i++
            continue
        } else if (b >= 0xC2 && b <= 0xDF) {
            need = 1
            cp = b & 0x1F
            min = 0x80
        } else if (b >= 0xE0 && b <= 0xEF) {
            need = 2
            cp = b & 0x0F
            min = 0x800
        } else if (b >= 0xF0 && b <= 0xF4) {
            need = 3
            cp = b & 0x07
            min = 0x10000
        } else {
            push(0xFFFD)
            i++
            continue
        }
        // enough bytes left, and each one a continuation byte
        var ok = i + need <= n - 1
        for (var k = 1; ok && k <= need; k++) {
            if ((bytes[i + k] & 0xC0) !== 0x80) {
                ok = false
            } else {
                cp = (cp << 6) | (bytes[i + k] & 63)
            }
        }
        if (!ok || cp < min || cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF)) {
            push(0xFFFD)
            i++
        } else {
            push(cp)
            i += need + 1
        }
    }
    if (chunk.length > 0) {
        parts.push(String.fromCharCode.apply(null, chunk))
    }
    return parts.join("")
}

// Bytes -> base64 text (no line breaks).
function base64Encode(bytes) {
    var parts = []
    var n = bytes.length
    var i = 0
    var line = ""
    for (; i + 2 < n; i += 3) {
        var v = (bytes[i] << 16) | (bytes[i + 1] << 8) | bytes[i + 2]
        line += _B64.charAt(v >> 18) + _B64.charAt((v >> 12) & 63) + _B64.charAt((v >> 6) & 63) + _B64.charAt(v & 63)
        if (line.length >= 4096) {
            parts.push(line)
            line = ""
        }
    }
    if (n - i === 1) {
        var a = bytes[i] << 16
        line += _B64.charAt(a >> 18) + _B64.charAt((a >> 12) & 63) + "=="
    } else if (n - i === 2) {
        var b = (bytes[i] << 16) | (bytes[i + 1] << 8)
        line += _B64.charAt(b >> 18) + _B64.charAt((b >> 12) & 63) + _B64.charAt((b >> 6) & 63) + "="
    }
    parts.push(line)
    return parts.join("")
}

// Base64 text -> bytes, or null when it is not base64. Line breaks are ignored.
function base64Decode(text) {
    var s = String(text).replace(/[\r\n\s]+/g, "")
    if (s.length % 4 !== 0 || !/^[A-Za-z0-9+/]*={0,2}$/.test(s)) {
        return null
    }
    var out = []
    for (var i = 0; i < s.length; i += 4) {
        var c0 = _B64.indexOf(s.charAt(i))
        var c1 = _B64.indexOf(s.charAt(i + 1))
        var c2 = s.charAt(i + 2) === "=" ? 0 : _B64.indexOf(s.charAt(i + 2))
        var c3 = s.charAt(i + 3) === "=" ? 0 : _B64.indexOf(s.charAt(i + 3))
        var v = (c0 << 18) | (c1 << 12) | (c2 << 6) | c3
        out.push((v >> 16) & 255)
        if (s.charAt(i + 2) !== "=") {
            out.push((v >> 8) & 255)
        }
        if (s.charAt(i + 3) !== "=") {
            out.push(v & 255)
        }
    }
    return out
}

// Text -> { chunks, size }: its UTF-8 bytes as base64 pieces of at most
// `chunkChars` characters (a multiple of 4, so each piece decodes on its own), and
// the number of bytes. A shell command line has a length limit, so the file is
// written piece by piece.
function encodeForShell(text, chunkChars) {
    var step = Math.max(4, Math.floor((chunkChars || 90000) / 4) * 4)
    var bytes = utf8Encode(text)
    var b64 = base64Encode(bytes)
    var chunks = []
    for (var i = 0; i < b64.length; i += step) {
        chunks.push(b64.slice(i, i + step))
    }
    if (chunks.length === 0) {
        chunks.push("")
    }
    return { chunks: chunks, size: bytes.length }
}

// Base64 text read back from a file -> text, or null when it is not valid base64.
function decodeFromShell(b64) {
    var bytes = base64Decode(b64)
    return bytes === null ? null : utf8Decode(bytes)
}
