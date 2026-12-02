#!/bin/zsh
set -eu
exec /usr/bin/python3 -EBs "${0:A:h}/build-mac-app.py" "$@"
