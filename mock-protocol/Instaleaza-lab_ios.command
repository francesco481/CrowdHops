#!/bin/zsh
# Instalează Mesh (lab/flutter_app) pe TOATE telefoanele ios conectate prin USB. Upgrade fără ștergerea datelor.
cd "$(dirname "$0")"
./Instaleaza-Mesh.command ios
code=$?
echo; [ $code -eq 0 ] && echo "✓ Instalare ios terminată." || echo "✗ Instalare ios eșuată (cod $code)."
read -k1 "?Apasă o tastă pentru a închide…"
exit $code
