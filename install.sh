#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
APP_NAME="Agrypnia.app"
APP_DST="/Applications/${APP_NAME}"

cd "${SCRIPT_DIR}"
make app

echo "==> Running self-check..."
./build/Agrypnia.app/Contents/MacOS/Agrypnia --check

echo "==> Installing ${APP_DST}..."
osascript -e 'tell application "Agrypnia" to quit' >/dev/null 2>&1 || true
sleep 0.4
ditto build/Agrypnia.app "${APP_DST}"
codesign --force --deep --sign - --entitlements entitlements.plist "${APP_DST}"

echo "==> Launching ${APP_DST}..."
open -a "${APP_DST}" --args --show
