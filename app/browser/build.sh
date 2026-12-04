#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
version=$(python3 -c 'import json; print(json.load(open("manifest.json"))["version"])')
out="$(pwd)/../../dist/Kill-Dialog-$version-browser.zip"
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
cp manifest.json browser-prompts.js background.js privacy-notices.js nuisance.js content.js picker.js popup.html popup.js "$build"
{ printf 'const KD_POLICY = '; cat ../shared/policy.json; printf ';\n'; } > "$build/policy.js"
mkdir -p ../../dist
python3 - "$build" "$out" <<'PYZIP'
from pathlib import Path
from tempfile import NamedTemporaryFile
from zipfile import ZipFile, ZipInfo, ZIP_DEFLATED
import os
import sys

source, output = map(Path, sys.argv[1:])
with NamedTemporaryFile(dir=output.parent, delete=False) as temp:
    staging = Path(temp.name)
try:
    with ZipFile(staging, "w") as archive:
        for item in sorted(source.iterdir()):
            entry = ZipInfo(item.name, (1980, 1, 1, 0, 0, 0))
            entry.external_attr = 0o100644 << 16
            archive.writestr(entry, item.read_bytes(), compress_type=ZIP_DEFLATED)
    os.chmod(staging, 0o644)
    os.replace(staging, output)
finally:
    staging.unlink(missing_ok=True)
PYZIP
printf '%s\n' "$out"
