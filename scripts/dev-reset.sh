#!/bin/zsh
# Development helper: re-register a freshly built folderDig.app with Launch Services and
# the Services menu, then restart the launchd agent.
#
# Usage: scripts/dev-reset.sh /path/to/folderDig.app
#
# Build outside Dropbox (for example the default DerivedData); Dropbox adds extended
# attributes that make `codesign --verify --strict` fail.
set -euo pipefail

APP="${1:?usage: scripts/dev-reset.sh /path/to/folderDig.app}"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
AGENT="gui/$(id -u)/com.dmng.folderDig.agent"

[[ -f "$APP/Contents/Library/LaunchAgents/com.dmng.folderDig.agent.plist" ]] \
  || { echo "Not a folderDig build: $APP" >&2; exit 1; }

echo "Registering $APP"
"$LSREGISTER" -f "$APP"
/System/Library/CoreServices/pbs -update

if launchctl print "$AGENT" >/dev/null 2>&1; then
  echo "Restarting agent"
  launchctl kickstart -k "$AGENT"
else
  echo "Agent not registered yet: open the app once to register it."
fi
