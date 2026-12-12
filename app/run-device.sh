#!/bin/bash
# Builds the app in release mode and runs it on one connected phone.
#   ./run-device.sh       lists the connected phones
#   ./run-device.sh ID    builds and runs on that phone
set -euo pipefail
cd "$(dirname "$0")"
if ! command -v flutter >/dev/null; then
  echo "Flutter lipsește din PATH. Pe Mac: brew install --cask flutter" >&2
  exit 1
fi
if [[ $# != 1 ]]; then
  echo 'Alege ID-ul unui telefon și rulează ./run-device.sh ID'
  exec flutter devices
fi
exec flutter run --release -d "$1"
