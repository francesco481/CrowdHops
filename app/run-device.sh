#!/bin/bash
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
# Which transport the build uses; every phone in a test must run the same one.
#   ./run-device.sh ID                        the team's own protocol (mesh v1), no settings needed
#   MESH_TRANSPORT=ditto ./run-device.sh ID   Ditto, with the settings file below
#   MESH_TRANSPORT=native ./run-device.sh ID  the app's first radio transport
transport="${MESH_TRANSPORT:-meshv1}"
case "$transport" in
  meshv1|native) exec flutter run --release -d "$1" --dart-define=MESH_TRANSPORT="$transport" ;;
  ditto) ;;
  *) echo "MESH_TRANSPORT trebuie să fie meshv1, ditto sau native." >&2; exit 1 ;;
esac
# The Ditto settings: DITTO_ENV_FILE, else app/.env, else the DittoChat demo's.
if [[ -n "${DITTO_ENV_FILE:-}" ]]; then
  config="$DITTO_ENV_FILE"
elif [[ -f .env ]]; then
  config=".env"
else
  config="../../demoapp-chat/.env"
fi
if [[ ! -f "$config" ]]; then
  echo 'Setează DITTO_ENV_FILE la calea fișierului .env Ditto.' >&2
  exit 1
fi
for key in DITTO_DATABASE_ID DITTO_DEVELOPMENT_TOKEN DITTO_SERVER_URL; do
  grep -Eq "^${key}=[^[:space:]]+" "$config" || { echo "Lipsește $key" >&2; exit 1; }
done
grep -q '^DITTO_SERVER_URL=https://' "$config" || exit 1
exec flutter run --release -d "$1" --dart-define-from-file="$config" --dart-define=MESH_TRANSPORT=ditto
