#!/bin/zsh
# Builds Relay and installs it in Applications so it opens from Launchpad, Spotlight or the Dock.
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/build-app.sh

DEST=/Applications
[[ -w $DEST ]] || DEST="$HOME/Applications"
mkdir -p "$DEST"

osascript -e 'tell application id "edu.cse518.relay" to quit' 2>/dev/null || true
ditto build/Relay.app "$DEST/Relay.app.new"
rm -rf "$DEST/Relay.app"
mv "$DEST/Relay.app.new" "$DEST/Relay.app"
echo "Installed $DEST/Relay.app"
