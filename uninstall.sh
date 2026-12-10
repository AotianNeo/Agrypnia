#!/bin/zsh
set -euo pipefail

APP_DST="/Applications/Agrypnia.app"
DAEMON_LABEL="com.aotianneo.agrypnia"
AGENT_PLIST="${HOME}/Library/LaunchAgents/com.aotianneo.agrypnia.app.plist"

osascript -e 'tell application "Agrypnia" to quit' >/dev/null 2>&1 || true
rm -f "${AGENT_PLIST}"

if [[ -f "/Library/LaunchDaemons/${DAEMON_LABEL}.plist" ]]; then
  if [[ "${EUID}" -ne 0 ]]; then
    echo "System LaunchDaemon detected; re-run with sudo to remove it: sudo $0" >&2
    exit 1
  fi
  launchctl bootout "system/${DAEMON_LABEL}" 2>/dev/null || true
  rm -f "/Library/LaunchDaemons/${DAEMON_LABEL}.plist"
  pmset -a disablesleep 0 >/dev/null 2>&1 || true
fi

if [[ -d "${APP_DST}" ]]; then
  mv "${APP_DST}" "${HOME}/.Trash/Agrypnia-$(date +%Y%m%d%H%M%S).app" 2>/dev/null || rm -rf "${APP_DST}"
fi

echo "==> Agrypnia uninstalled cleanly."
