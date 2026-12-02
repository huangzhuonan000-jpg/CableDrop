#!/bin/zsh
set -eu
root=${0:A:h:h}
"$root/scripts/build-cli.sh"
if [[ -z "${CABLEDROP_DEVICE:-}" && -f "$root/.local/device" ]]; then
    export CABLEDROP_DEVICE="$(<"$root/.local/device")"
fi
cli="${CABLEDROP_BUILD_DIR:-$root/mac/.build}/release/cabledrop"
"$cli" devices
for lanes in 1 2 4; do
    "$cli" bench --size 2GB --runs 5 --streams "$lanes"
done
