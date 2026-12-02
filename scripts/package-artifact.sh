#!/bin/bash
set -eu
profile=${1:?profile required}
cd ".build/apple/$profile"
# Only package the artifact named by the immediately preceding verified build.
product=$(python3 - <<'PY'
import json
from pathlib import Path
data = json.loads(Path("signing-status.json").read_text())
if data["signing"] not in ("apple-verified", "local-explicit", "local-credentials-unavailable"):
    raise SystemExit("verified signing status required")
print(Path(data["artifact"]).name)
PY
)
ditto -c -k --sequesterRsrc --keepParent "$product" "WireGuard-$profile.zip"
shasum -a 256 "WireGuard-$profile.zip" > SHA256SUMS
cp ../../../COPYING .
