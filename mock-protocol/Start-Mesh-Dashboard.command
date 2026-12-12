#!/bin/bash
set -euo pipefail
umask 077
caller="$PWD"
cd -- "$(dirname -- "$0")/telemetry"
export PYTHONDONTWRITEBYTECODE=1
state="$PWD/.local"
if ! command -v python3 >/dev/null; then
    echo "Instalează Python 3 înainte de a porni dashboard-ul."
    exit 1
fi

case "${1:-}" in
    --collect)
        if [[ $# -ne 1 ]]; then exit 2; fi
        mkdir -p "$state/ble" "$state/swift-cache"
        swiftc -module-cache-path "$state/swift-cache" Transfer.swift Collector.swift \
            -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist \
            -Xlinker "$PWD/Collector-Info.plist" -o "$state/collector"
        exec "$state/collector" --collect "$state/ble"
        ;;
    --import)
        if [[ $# -ne 3 ]]; then
            echo "Utilizare: $0 --import synthetic|simulation|physical CALE_JSONL"
            exit 2
        fi
        file="$3"
        if [[ "$file" != "-" && "$file" != /* ]]; then file="$caller/$file"; fi
        exec python3 telemetry.py import --kind "$2" "$file"
        ;;
    --demo)
        if [[ $# -ne 1 ]]; then exit 2; fi
        python3 telemetry.py import --kind synthetic synthetic.jsonl
        ;;
    ""|--live|--no-browser)
        if [[ $# -gt 1 ]]; then exit 2; fi
        ;;
    *)
        echo "Utilizare: $0 [--demo | --live | --no-browser | --collect | --import TIP FIȘIER]"
        exit 2
        ;;
esac

if [[ "${1:-}" == "--no-browser" ]]; then
    exec python3 telemetry.py serve
fi
serve_args=(serve)
if [[ "${1:-}" == "--live" ]]; then
    serve_args+=(--live)
fi
python3 telemetry.py "${serve_args[@]}" &
server_pid=$!
trap 'kill "$server_pid" 2>/dev/null || true' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
for ((attempt=0; attempt<30; attempt++)); do
    if ! kill -0 "$server_pid" 2>/dev/null; then
        wait "$server_pid"
        exit 1
    fi
    if curl --noproxy '*' -fsS http://127.0.0.1:8765/api/data >/dev/null 2>&1; then
        open http://127.0.0.1:8765/ || true
        wait "$server_pid"
        exit 0
    fi
    sleep 0.1
done
echo "Serverul local nu a pornit la timp."
exit 1
