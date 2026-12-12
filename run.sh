#!/bin/sh
# Start droneSim on its start screen, with Betaflight SITL chosen as the
# flight controller. Pick the map, time of day and wind there.
#
# Anything given here is passed on, for example to skip the start screen:
#   ./run.sh --map=res://maps/citadel_race.tscn --time=golden --wind=20,270
exec godot --path "$(dirname "$0")/godot" -- --fc=betaflight-sitl "$@"
