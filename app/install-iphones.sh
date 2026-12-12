#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
# Installs the app on up to five connected iPhones (three signed by the first
# Apple team, two by an optional second one).
#   TEAM_ID=ABCDE12345 ./install-iphones.sh
#   TEAM_ID=ABCDE12345 SECOND_TEAM_ID=FGHIJ67890 ./install-iphones.sh
team="${TEAM_ID:-}"
first="$team"
[[ "$first" =~ ^[A-Z0-9]{10}$ ]] || { echo "Setează TEAM_ID la ID-ul echipei Apple (10 caractere)."; exit 1; }
second="${SECOND_TEAM_ID:-}"
known=$(python3 - "$first" <<'PROFILES'
import pathlib, plistlib, re, sys, datetime
root = pathlib.Path.home() / "Library/Developer/Xcode/UserData/Provisioning Profiles"
for path in root.glob("*.mobileprovision"):
    match = re.search(rb"<\?xml.*?</plist>", path.read_bytes(), re.S)
    if not match: continue
    profile = plistlib.loads(match[0])
    if sys.argv[1] in profile.get("TeamIdentifier", []) and profile["ExpirationDate"] > datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None):
        for device in profile.get("ProvisionedDevices", []):
            print(device.upper().replace("-", ""))
PROFILES
)
[[ -n "$known" ]] || { echo "Nu găsesc un profil de semnare activ pentru echipa $first."; exit 1; }
n1=0
n2=0
if ! command -v flutter >/dev/null; then brew install --cask flutter; fi
if ! command -v pod >/dev/null; then brew install cocoapods; fi
flutter precache --ios
flutter pub get
flutter build ios --release --no-codesign
install_one() {
  local id="$1"
  local out="$PWD/build/ios/iphoneos"
  xcodebuild -workspace ios/Runner.xcworkspace -scheme Runner -configuration Release -destination "id=$id" -allowProvisioningUpdates -allowProvisioningDeviceRegistration -quiet DEVELOPMENT_TEAM="$team" CODE_SIGN_STYLE=Automatic "CONFIGURATION_BUILD_DIR=$out" "CROWDHOPS_BUNDLE=$bundle" build || return 1
  xcrun devicectl device install app --device "$id" "$out/Runner.app" || return 1
  xcrun devicectl device process launch --device "$id" "$bundle" || echo "Deschide manual CrowdHops și verifică Trust."
}
done_ids=" "
count=0
while (( count < 5 )); do
  echo "Echipa 1: $n1/3 · Echipa 2: $n2/2"
  read -r -p "Conectează iPhone-urile dorite. Enter pentru scanare, q pentru ieșire: " answer || break
  [[ "$answer" != q ]] || break
devices=$(flutter devices --machine --device-timeout 15 | python3 -c '
import sys,json
for d in json.load(sys.stdin):
 if d.get("targetPlatform")=="ios" and not d.get("emulator") and d.get("isSupported",True):
  print(d["id"],d["name"])
')
  [[ -n "$devices" ]] || { echo "Niciun iPhone disponibil. Verifică USB și Trust."; continue; }
  while IFS= read -r phone; do
    id="${phone%% *}"
    [[ "$done_ids" != *" $id "* ]] || continue
    normalized=$(printf '%s' "$id" | tr -d '-' | tr '[:lower:]' '[:upper:]')
    if grep -Fqx "$normalized" <<< "$known"; then
      (( n1 < 3 )) || continue
      team="$first"
      batch=1
    else
      (( n2 < 2 )) || continue
      if [[ -z "$second" ]]; then
        read -r -p "Team ID al celei de-a doua echipe (10 caractere, Enter pentru omitere): " second <&3 || exit 1
      fi
      if [[ ! "$second" =~ ^[A-Z0-9]{10}$ || "$second" == "$first" ]]; then
        second=""
        continue
      fi
      team="$second"
      batch=2
    fi
    bundle="ro.crowdhops.app.$team"
    read -r -p "Instalez pe $phone cu echipa $batch ($team)? [d/N] " choice <&3 || exit 1
    [[ "$choice" == d ]] || continue
    if install_one "$id"; then
      done_ids="$done_ids$id "
      count=$((count+1))
      if [[ "$batch" == 1 ]]; then n1=$((n1+1)); else n2=$((n2+1)); fi
      echo "Instalat pe $phone"
    else
      echo "Instalare eșuată pe $phone. Verifică profilul de semnare."
    fi
    if (( count == 5 )); then break; fi
  done 3<&0 <<< "$devices"
done
echo "$count instalări reușite în această sesiune."
