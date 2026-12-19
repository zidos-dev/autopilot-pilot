#!/usr/bin/env bash
# External functional smoke probe for the pilot staging stand.
# Baseline subset SMOKE_EXPECT_JSON must match; the version-specific functional
# invariant is verified for the deployed response:
#   version == v1 -> baseline only
#   version == v2 -> baseline AND feature == "diagnostics-v2"
set -euo pipefail
URL="${SMOKE_URL:?SMOKE_URL is required}"
EXPECT_JSON="${SMOKE_EXPECT_JSON:-}"
if [ -z "$EXPECT_JSON" ]; then EXPECT_JSON='{"status":"ok"}'; fi
TIMEOUT="${SMOKE_TIMEOUT:-5}"
BODY="$(curl -fsS --max-time "$TIMEOUT" "$URL")" || { echo "smoke: HTTP fetch failed: $URL" >&2; exit 1; }
SMOKE_URL="$URL" python3 - "$EXPECT_JSON" "$BODY" <<'PY'
import json, os, sys
expect = json.loads(sys.argv[1])
try:
    body = json.loads(sys.argv[2])
except Exception as e:
    print(f"smoke: response is not valid JSON: {e}")
    sys.exit(1)
def subset(exp, got):
    if isinstance(exp, dict):
        return isinstance(got, dict) and all(k in got and subset(v, got[k]) for k, v in exp.items())
    return exp == got
if not subset(expect, body):
    print(f"smoke: baseline expectation {expect!r} not satisfied by {body!r}")
    sys.exit(1)
version = body.get("version")
if version == "v1":
    pass
elif version == "v2":
    if body.get("feature") != "diagnostics-v2":
        print(f"smoke: v2 functional invariant missing: {body!r}")
        sys.exit(1)
else:
    print(f"smoke: unknown version {version!r}")
    sys.exit(1)
print(f"smoke: PASS url={os.environ.get('SMOKE_URL')} version={version} body={json.dumps(body, separators=(',', ':'))}")
PY
