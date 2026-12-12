#!/bin/bash
# Builds the jury presentation and puts the PDF in the repository root.
# Screenshots found in presentation/imagini/ replace their placeholders.
# Needs xelatex (TeX Live with fontspec and TikZ).
set -euo pipefail
cd "$(dirname "$0")"
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
xelatex -interaction=nonstopmode -halt-on-error -output-directory="$out" prezentare.tex >"$out/build.log" 2>&1 \
  || { tail -n 30 "$out/build.log" >&2; exit 1; }
cp "$out/prezentare.pdf" ../CrowdHops-Prezentare.pdf
echo "Scris: CrowdHops-Prezentare.pdf"
