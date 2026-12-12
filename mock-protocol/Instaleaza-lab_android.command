#!/bin/zsh
# Instalează Mesh (lab/flutter_app) pe TOATE telefoanele android conectate prin USB. Upgrade fără ștergerea datelor.
cd "$(dirname "$0")"
./Instaleaza-Mesh.command android
code=$?
echo; [ $code -eq 0 ] && echo "✓ Instalare android terminată." || echo "✗ Instalare android eșuată (cod $code)."
read -k1 "?Apasă o tastă pentru a închide…"
exit $code
