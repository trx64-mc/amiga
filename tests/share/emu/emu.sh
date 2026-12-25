#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# T362: one emulated Amiga 1200 of the image share-emu (build.sh), driven by commands (uae_hook.cpp). The Kickstart and the hard disk image are the person's own files: they are read from the work
# folder and are in no repository.
#   emu.sh start NAME WORK [fs-uae options]   the machine; WORK/ctl is SHARE_CTL (share_window.cc), WORK/kick.rom the Kickstart. SHARE_OFF=1, SHARE_DELAY=n, MODEL (A1200) and KICK (kick.rom) are passed on
#   emu.sh do NAME WORK "command" ...         runs the commands and waits for their end (at most 300 s)
#   emu.sh shot NAME WORK FILE                a picture, WORK/FILE.png
#   emu.sh stop NAME WORK                     the emulator ends and its writes to the image are complete; what the Amiga has in its own buffers is lost, as with a real one
set -e
what=$1; name=$2; work=$3; shift 3
case $what in
start)
    rm -f "$work/cmd" "$work/cmd.done"; : > "$work/cmd"
    docker run -d --rm --init --name "$name" --user "$(id -u):$(id -g)" -v "$work:/w" -e HOME=/w/home -e SHARE_CTL=/w/ctl -e SHARE_CMD=/w/cmd ${SHARE_OFF:+-e SHARE_OFF=1} ${SHARE_DELAY:+-e SHARE_DELAY=$SHARE_DELAY} \
        -e MODEL -e KICK -e SDL_AUDIODRIVER=dummy -e DISPLAY=:1 -e XDG_RUNTIME_DIR=/tmp share-emu sh -c 'Xvfb :1 -screen 0 960x720x24 >/dev/null 2>&1 & sleep 1; exec nice -n 10 ./fs-uae --fullscreen=0 --window-width=960 --window-height=720 --amiga_model=${MODEL:-A1200} --kickstart_file=/w/${KICK:-kick.rom} --base_dir=/w/home --floppy_drive_volume=0 --video_sync=0 --stdout "$@" > /w/uae.log 2>&1' sh "$@" ;;
do)
    n=$(cut -d' ' -f1 "$work/cmd.done" 2>/dev/null || echo 0); n=${n:-0}
    for c in "$@"; do echo "$c" >> "$work/cmd"; n=$((n + 1)); done
    i=0; while [ "$(cut -d' ' -f1 "$work/cmd.done" 2>/dev/null || echo 0)" != "$n" ]; do i=$((i + 1)); [ $i -lt 1500 ] || { echo "emu.sh: command $n did not end" >&2; exit 1; }; sleep 0.2; done
    cat "$work/cmd.done" ;;
shot) docker exec "$name" import -display :1 -window root "/w/$1.png" ;;
stop) echo quit >> "$work/cmd"; i=0; while [ $i -lt 100 ] && docker ps --format '{{.Names}}' | grep -qx "$name"; do i=$((i + 1)); sleep 0.2; done; docker kill "$name" > /dev/null 2>&1 || true; while docker ps --format '{{.Names}}' | grep -qx "$name"; do sleep 0.2; done ;;
*) echo "emu.sh: start | do | shot | stop" >&2; exit 2 ;;
esac
