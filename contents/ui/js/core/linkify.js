/*
 * Copyright 2026 Petar Nedyalkov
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
 * along with this program.  If not, see <https://gnu.org>.
 */

/**
 * linkify.js - plain text from a weather provider as rich text, with the web
 * addresses (http://, https://, www.) as links.
 */
.pragma library

// Escapes what would be read as markup; entities already in the text stay as they are
function _escape(s) {
    return s.replace(/&(?!(?:[a-z]+|#\d+|#x[0-9a-f]+);)/gi, "&amp;")
            .replace(/</g, "&lt;").replace(/>/g, "&gt;");
}

// Drops the punctuation of the sentence around an address, and a closing
// bracket only if the address has no opening one for it
function _trimUrl(url) {
    var pairs = { ")": "(", "]": "[", "}": "{" };
    while (url.length > 0) {
        var c = url.charAt(url.length - 1);
        if (".,;:!?".indexOf(c) >= 0
                || (pairs[c] && url.split(pairs[c]).length < url.split(c).length))
            url = url.slice(0, -1);
        else
            break;
    }
    return url;
}

function linkify(text) {
    var s = String(text || "");
    var re = /\b(?:https?:\/\/|www\.)[^\s<>"'«»“”‘’]+/gi;
    var out = "";
    var last = 0;
    var m;
    while ((m = re.exec(s)) !== null) {
        var url = _trimUrl(m[0]);
        // a bare "www." or "https://" is not an address
        if (!/^(?:https?:\/\/[^\/]+|www\.[^.\/]+\.[^.])/i.test(url))
            continue;
        var raw = url.replace(/&amp;/g, "&").replace(/&/g, "&amp;");
        var href = /^www\./i.test(raw) ? "https://" + raw : raw;
        out += _escape(s.slice(last, m.index)) + "<a href=\"" + href + "\">" + raw + "</a>";
        last = m.index + url.length;
        re.lastIndex = last;
    }
    return out + _escape(s.slice(last));
}
