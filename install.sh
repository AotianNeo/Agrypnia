#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
APP_NAME="Agrypnia.app"
APP_DST="/Applications/${APP_NAME}"
DAEMON_LABEL="com.aotianneo.agrypnia"
MODE="app"

case "${1:-}" in
  ""|--app)
    MODE="app"
    ;;
  --daemon)
    MODE="daemon"
    ;;
  *)
    echo "Usage: $0 [--app | --daemon]" >&2
    exit 2
    ;;
esac

cd "${SCRIPT_DIR}"
make app

echo "==> Running entitlement & powerd self-check..."
./build/Agrypnia.app/Contents/MacOS/Agrypnia --check

if [[ "${MODE}" == "app" ]]; then
  echo "==> Installing ${APP_DST}..."
  osascript -e 'tell application "Agrypnia" to quit' >/dev/null 2>&1 || true
  sleep 0.4
  ditto build/Agrypnia.app "${APP_DST}"
  codesign --force --deep --sign - --entitlements entitlements.plist "${APP_DST}"
  echo "==> Launching ${APP_DST}..."
  open -a "${APP_DST}" --args --show
  exit 0
fi

if [[ "${EUID}" -ne 0 ]]; then
  echo "Headless LaunchDaemon install requires root:" >&2
  echo "  sudo $0 --daemon" >&2
  echo "Or install the standalone AppKit GUI app without sudo:" >&2
  echo "  $0 --app" >&2
  exit 1
fi

BACKUP_DIR="/var/tmp/agrypnia-legacy-backup-$(date +%Y%m%d%H%M%S)"
for legacy_label in com.local.closed-lid-keep-awake com.local.clamshell-power-policy com.aotianneo.clamshelld; do
  legacy_plist="/Library/LaunchDaemons/${legacy_label}.plist"
  if [[ -f "${legacy_plist}" ]]; then
    echo "==> Retiring legacy LaunchDaemon: ${legacy_label}"
    launchctl bootout "system/${legacy_label}" 2>/dev/null || true
    mkdir -p "${BACKUP_DIR}"
    mv "${legacy_plist}" "${BACKUP_DIR}/"
    echo "    Moved ${legacy_plist} -> ${BACKUP_DIR}/"
  fi
done

ditto build/Agrypnia.app "${APP_DST}"
codesign --force --deep --sign - --entitlements entitlements.plist "${APP_DST}"

PLIST_DST="/Library/LaunchDaemons/${DAEMON_LABEL}.plist"
install -o root -g wheel -m 644 launchd/com.aotianneo.agrypnia.plist "${PLIST_DST}"

pmset -a disablesleep 0

launchctl bootout "system/${DAEMON_LABEL}" 2>/dev/null || true
launchctl bootstrap system "${PLIST_DST}"
launchctl kickstart -k "system/${DAEMON_LABEL}" 2>/dev/null || true

echo "==> Installed Agrypnia.app + LaunchDaemon (system/${DAEMON_LABEL})"
sleep 1
"${APP_DST}/Contents/MacOS/Agrypnia" --status
