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
config="${DITTO_ENV_FILE:-../../demoapp-chat/.env}"
if [[ ! -f "$config" ]]; then
  echo 'Setează DITTO_ENV_FILE la calea fișierului .env Ditto.' >&2
  exit 1
fi
for key in DITTO_DATABASE_ID DITTO_DEVELOPMENT_TOKEN DITTO_SERVER_URL; do
  grep -Eq "^${key}=[^[:space:]]+" "$config" || { echo "Lipsește $key" >&2; exit 1; }
done
grep -q '^DITTO_SERVER_URL=https://' "$config" || exit 1
[[ -n "${LEADER_TEST_ID:-}" ]] || { echo 'Setează LEADER_TEST_ID la același ID pe toate telefoanele.' >&2; exit 1; }
leader_flags=("--dart-define=LEADER_TEST_ID=$LEADER_TEST_ID"
  "--dart-define=LEADER_TEST_LABEL=${LEADER_TEST_LABEL:-$1}")
exec flutter run --release -d "$1" --dart-define-from-file="$config" "${leader_flags[@]}"
