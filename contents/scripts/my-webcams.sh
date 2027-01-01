#!/bin/sh
# Copyright 2026 rcspam
# SPDX-License-Identifier: GPL-2.0-or-later
#
# The user's own webcams ("My webcams"), kept in a file of theirs that they
# may edit, save or share: a JSON list of the cameras, one a line.
# Each camera gets its continent and country (place-cams.py), as the
# webcam lists have them.
# Usage: my-webcams.sh read        prints FILE then the file, else NONE
#        my-webcams.sh ops JSON    applies changes (my-webcams-ops.py), then
#                                  prints the file as read does
# A third argument is another file of cameras to take instead: a list added
# to My webcams (read then has '' as its second one).
f=${3:-${XDG_DATA_HOME:-$HOME/.local/share}/advanced-weather-widget/my-webcams.json}
place() {
    python3 -I "$(dirname "$0")/place-cams.py" "$1" 2>/dev/null
}
case $1 in
    read)
        if [ -f "$f" ]; then place "$f"; echo FILE; cat "$f"; else echo NONE; fi
        ;;
    ops)
        python3 -I "$(dirname "$0")/my-webcams-ops.py" "$f" "$2" && place "$f" && echo FILE && cat "$f"
        ;;
    *)
        exit 2
        ;;
esac
