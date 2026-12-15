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

import QtQuick
import org.kde.plasma.plasma5support as P5Support
import "../../js/core/fileTransfer.js" as Transfer

// Writes and reads one text file through the shell, for the backup and restore in
// General settings. QML cannot write files, and reading them with XMLHttpRequest needs an
// environment variable that plasmashell does not set. The text goes through the
// shell as base64 (see transfer.js), so any character survives and nothing in it
// can be taken for a shell command.
//
// One job at a time; both signals say how it ended.
Item {
    id: io

    visible: false

    // ok, or the reason it failed (a message from the shell, or "size")
    signal writeFinished(bool ok, string error)
    // ok and the text, or the reason it failed ("unreadable", "notText" or a message)
    signal readFinished(bool ok, string text, string error)

    readonly property bool busy: _mode !== ""

    // The most that is read: an export of many years is well below a megabyte
    readonly property int maxReadBytes: 33554432
    // Characters of base64 in one shell command (a command line has a length limit)
    readonly property int chunkChars: 90000

    // "", "write", "verify" or "read"
    property string _mode: ""
    property string _path: ""
    property var _chunks: []
    property int _next: 0
    property int _size: 0

    function write(path, text) {
        if (busy) {
            writeFinished(false, "busy");
            return;
        }
        var encoded = Transfer.encodeForShell(text, chunkChars);
        _chunks = encoded.chunks;
        _size = encoded.size;
        _path = path;
        _next = 0;
        _mode = "write";
        _sendChunk();
    }

    function read(path) {
        if (busy) {
            readFinished(false, "", "busy");
            return;
        }
        _path = path;
        _mode = "read";
        var p = Transfer.shellQuote(path);
        source.connectSource("if [ -f " + p + " ] && [ -r " + p + " ]; then head -c " + maxReadBytes + " -- " + p + " | base64 | tr -d '\\n'; else echo ERR:unreadable; fi");
    }

    function _sendChunk() {
        // The first piece makes the file, the others are added to it
        var redirect = _next === 0 ? ">" : ">>";
        source.connectSource("printf '%s' " + Transfer.shellQuote(_chunks[_next]) + " | base64 -d " + redirect + " " + Transfer.shellQuote(_path));
    }

    function _finishWrite(ok, error) {
        _mode = "";
        _chunks = [];
        writeFinished(ok, error);
    }

    P5Support.DataSource {
        id: source
        engine: "executable"
        connectedSources: []

        onNewData: (sourceName, data) => {
            disconnectSource(sourceName);
            var stdout = String(data["stdout"] || "");
            var stderr = String(data["stderr"] || "").trim();
            var failed = data["exit code"] !== undefined && Number(data["exit code"]) !== 0;

            if (io._mode === "write") {
                if (failed) {
                    io._finishWrite(false, stderr !== "" ? stderr : "write");
                    return;
                }
                io._next++;
                if (io._next < io._chunks.length) {
                    io._sendChunk();
                } else {
                    // The file must be as long as what was sent
                    io._mode = "verify";
                    connectSource("wc -c < " + Transfer.shellQuote(io._path));
                }
            } else if (io._mode === "verify") {
                io._finishWrite(parseInt(stdout.trim(), 10) === io._size, "size");
            } else if (io._mode === "read") {
                io._mode = "";
                var b64 = stdout.trim();
                if (failed || b64.indexOf("ERR:") === 0) {
                    io.readFinished(false, "", stderr !== "" ? stderr : "unreadable");
                    return;
                }
                var text = Transfer.decodeFromShell(b64);
                if (text === null) {
                    io.readFinished(false, "", "notText");
                } else {
                    io.readFinished(true, text, "");
                }
            }
        }
    }
}
