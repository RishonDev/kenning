#!/bin/bash
# SPDX-FileCopyrightText: 2026 Rishon Jonathan R
# SPDX-License-Identifier: GPL-2.0-or-later
#
# On the host: feeds a face to a v4l2loopback camera for the sign-in tests in
# in-container.sh (run.sh passes it in with KENNING_CAMERA).
#   sudo modprobe v4l2loopback video_nr=42 card_label="Kenning test" exclusive_caps=1
#   tests/containers/fake-camera.sh start /dev/video42
#   KENNING_CAMERA=/dev/video42 tests/containers/run.sh
#   tests/containers/fake-camera.sh stop
# The face is scikit-image's astronaut (Eileen Collins, a NASA photo in the public
# domain), fetched at a fixed version and checked against its sum.
set -eu
cd "$(dirname "$0")"
mkdir -p logs
face=logs/astronaut.png
face_url=https://raw.githubusercontent.com/scikit-image/scikit-image/v0.24.0/skimage/data/astronaut.png
face_sum=88431cd9653ccd539741b555fb0a46b61558b301d4110412b5bc28b5e3ea6cb5
pidfile=logs/fake-camera.pid

case "${1:-}" in
start)
    device=${2:?usage: $0 start /dev/videoN}
    # Only the camera made for this, never a real or someone's own virtual one.
    grep -qx "Kenning test" "/sys/class/video4linux/${device##*/}/name" 2> /dev/null || {
        echo "$device isn't the \"Kenning test\" v4l2loopback camera; refusing to write to it" >&2
        exit 1
    }
    [[ -f $face ]] || curl -fsSL --retry 3 -o "$face" "$face_url"
    echo "$face_sum  $face" | sha256sum -c --quiet -
    # A still picture as a 640x480 webcam at 15 frames a second, centred with black borders.
    ffmpeg -nostdin -loglevel error -re -loop 1 -i "$face" \
        -vf "scale=-2:400,pad=640:480:(ow-iw)/2:(oh-ih)/2,format=yuyv422" -r 15 -f v4l2 "$device" &
    echo $! > "$pidfile"
    sleep 2
    kill -0 "$(cat "$pidfile")" || { echo "ffmpeg stopped; see above" >&2; exit 1; }
    echo "feeding $device (ffmpeg $(cat "$pidfile"))"
    ;;
stop)
    [[ -f $pidfile ]] && kill "$(cat "$pidfile")" 2> /dev/null
    rm -f "$pidfile"
    ;;
*)
    echo "usage: $0 start /dev/videoN | stop" >&2
    exit 1
    ;;
esac
