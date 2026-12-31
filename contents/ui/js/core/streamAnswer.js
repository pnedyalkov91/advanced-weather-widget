/*
 * Copyright 2026 rcspam
 * SPDX-License-Identifier: GPL-2.0-or-later
 *
 * What stream-from-script.sh prints of the user's stream script, read:
 * { url, group, time, error }. url: the stream (empty: none); group: the
 * process group serving it, to stop with the camera (0: none); time: the
 * camera's local time, "HH:MM[:SS]"; error: the script's own message.
 */
.pragma library

function read(out) {
    var url = /^(https?:\/\/\S+)(?:[ \t]+(\d+))?[ \t]*$/m.exec(out);
    var time = /^TIME=(\d{1,2}:\d{2}(?::\d{2})?)\s*$/m.exec(out);
    var error = /^ERROR=(.+)$/m.exec(out);
    if (error)
        url = null;
    return {
        url: url ? url[1] : "",
        group: url && url[2] ? Number(url[2]) : 0,
        time: time ? time[1] : "",
        error: error ? error[1].trim() : ""
    };
}
