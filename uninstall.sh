#!/bin/zsh
set -euo pipefail

APP_DST="/Applications/Agrypnia.app"
AGENT_PLIST="${HOME}/Library/LaunchAgents/com.aotianneo.agrypnia.app.plist"

osascript -e 'tell application "Agrypnia" to quit' >/dev/null 2>&1 || true
rm -f "${AGENT_PLIST}"

if [[ -d "${APP_DST}" ]]; then
  mv "${APP_DST}" "${HOME}/.Trash/Agrypnia-$(date +%Y%m%d%H%M%S).app"
fi

echo "==> Agrypnia uninstalled cleanly."
