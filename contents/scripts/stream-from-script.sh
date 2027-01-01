#!/bin/sh
# Copyright 2026 rcspam
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Runs the user's stream script with the address of a webcam's page and
# prints what it answers, for the widget's own player:
#   URL [GROUP]          the stream; GROUP: the process group still serving
#                        it, for the widget to stop when the camera is closed
#   TIME=HH:MM[:SS]      the camera's local time, when the script gives it
# or, alone, when the script says it failed:
#   ERROR=MESSAGE        for the widget to show
#
# The script prints the address, TIME= (before it, or within a second after)
# and ERROR= on its standard output; HEURE= and ERREUR= do as well. One still
# running then serves the stream itself (a relay, ffmpeg say) and is left
# running. A script that starts mpv works too: an mpv of ours comes first in
# PATH, which notes the address it is given and shows nothing.
# With "cors" third, the stream comes through cors-relay.py, for the map's
# page, which may read none whose server does not allow it.
# Usage: stream-from-script.sh "SCRIPT [OPTIONS]" PAGE [cors] (the options
# before the page; a path with spaces is not split)
script=$1
page=$2
cors=$3
dir=$(mktemp -d) || exit 1
trap 'rm -rf "$dir"' EXIT
cat > "$dir/mpv" <<'SHIM'
#!/bin/sh
for a; do case $a in *://*) u=$a ;; esac; done
[ -n "$u" ] && printf '%s\n' "$u" > "$AWW_STREAM_OUT"
# Held like a player would be: a script may stop its relay once mpv is
# done. Stopped with the script's group.
exec sleep 2147483647
SHIM
chmod +x "$dir/mpv"
first=${script%% *}
if [ -f "$script" ]; then
    if [ -x "$script" ]; then set -- "$script"; else set -- sh "$script"; fi
else
    set -f
    # shellcheck disable=SC2086
    if [ -x "$first" ]; then set -- $script; else set -- sh $script; fi
fi
AWW_STREAM_OUT=$dir/out PATH=$dir:$PATH setsid "$@" "$page" > "$dir/std" 2>/dev/null < /dev/null &
pid=$!
running() { kill -0 "$pid" 2>/dev/null; }
stop() { kill -- "-$pid" 2>/dev/null; }
local_time() { sed -nE 's/^(TIME|HEURE)=([0-9]{1,2}:[0-9]{2}(:[0-9]{2})?).*/TIME=\2/p' "$dir/std" | head -n 1; }
failed() { sed -nE 's/^(ERROR|ERREUR)=(.+)/ERROR=\2/p' "$dir/std" | head -n 1; }
# An error may name an address: not the stream.
found() { grep -vE '^(ERROR|ERREUR)=' "$dir/std" | grep -m 1 -oE '(https?|rtsp)://[^[:space:]"'\'']+'; }
i=0
while [ $i -lt 300 ] && [ ! -s "$dir/out" ] && [ -z "$(found)" ] && [ -z "$(failed)" ] && running; do
    sleep 0.1
    i=$((i + 1))
done
sleep 0.2
if [ ! -s "$dir/out" ] && [ -n "$(failed)" ]; then
    stop
    failed | cut -c 1-300
    exit 0
fi
# The time may come just after the address: 1 s more for it.
i=0
while [ $i -lt 10 ] && [ -z "$(local_time)" ] && running; do
    sleep 0.1
    i=$((i + 1))
done
group=
# A script still running that printed an address serves it, mpv called
# after or not.
if running && [ -n "$(found)" ]; then
    url=$(found)
    group=$pid
else
    stop
    if [ -s "$dir/out" ]; then url=$(head -n 1 "$dir/out"); else url=$(found); fi
fi
case $cors:$url in
    cors:http://* | cors:https://*)
        # Its own session: left running, gone with the script; without one,
        # its group is the one to stop.
        # shellcheck disable=SC2086
        setsid python3 -I "$(dirname "$0")/cors-relay.py" "$url" $group > "$dir/relay" 2>/dev/null < /dev/null &
        relay=$!
        i=0
        while [ $i -lt 50 ] && [ ! -s "$dir/relay" ] && kill -0 $relay 2>/dev/null; do
            sleep 0.1
            i=$((i + 1))
        done
        through=$(head -n 1 "$dir/relay")
        if [ -n "$through" ]; then
            url=$through
            group=${group:-$relay}
        fi
        ;;
esac
if [ -n "$url" ]; then
    echo "$url${group:+ $group}"
    local_time
fi
