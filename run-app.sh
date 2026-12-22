#!/bin/bash
# Builds the app with scripts/build-app.sh and starts it as a real .app, so that the Dock and Finder show its
# own name and icon ("swift run" starts a bare program, shown with the black "exec" tile). Ctrl-C stops it.
set -euo pipefail
cd "$(dirname "$0")"
scripts/build-app.sh --native
exec dist/renamer.app/Contents/MacOS/Renamer "$@"
