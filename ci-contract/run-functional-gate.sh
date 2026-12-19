#!/usr/bin/env bash
# Immutable functional gate entrypoint of the Zidos autopilot CI contract.
#
# This script is ALWAYS mounted from base_sha by ci.Controller; a candidate
# branch can never supply or modify the version used to evaluate itself.
#
# Usage:
#   run-functional-gate.sh --repo <tree-dir> --profile <V1..V4> --suite <name> \
#       [--manifest <path>] [--timeout <seconds>]
#
# Contract:
#   * --repo      checked-out integration tree (mounted read-only in CI sandbox)
#   * --profile   V1 | V2 | V3 | V4
#   * --suite     one mandatory suite name of the profile
#   * --manifest  simple declarative manifest (default: $CONTRACT_DIR/suites.conf)
#                 lines: suite|profiles|command
#                 profiles is a comma list (V1,V2,...) or "*"; command "SKIP"
#                 marks an explicit skip. Lines starting with # are ignored.
#   * env overrides:
#       ZIDOS_GATE_SUITE_CMD_<SUITE> / ZIDOS_GATE_SUITE_CMD   (upper, [^A-Z0-9] -> _)
#       ZIDOS_GATE_MANIFEST, ZIDOS_GATE_TIMEOUT_SEC (default 120)
#       ZIDOS_GATE_CONTRACT_DIR (default directory of this script)
#   * exit codes / statuses:
#       0 PASS | 1 FAIL | 3 MISSING | 4 SKIPPED | 124 TIMED_OUT | 2 usage error
#   * the command runs with cwd=$REPO and env REPO, PROFILE, SUITE, CONTRACT_DIR,
#     ZIDOS_REPO, ZIDOS_PROFILE, ZIDOS_SUITE, ZIDOS_CONTRACT_DIR, TMPDIR.
#   * no network dependencies are used by this script itself.
set -u

usage() {
    echo "usage: $0 --repo <dir> --profile <V1..V4> --suite <name> [--manifest <path>] [--timeout <sec>]" >&2
}

REPO=""
PROFILE=""
SUITE=""
MANIFEST=""
TIMEOUT_SEC=""

while [ $# -gt 0 ]; do
    case "$1" in
        --repo)
            [ $# -ge 2 ] || { usage; exit 2; }
            REPO="$2"; shift 2 ;;
        --profile)
            [ $# -ge 2 ] || { usage; exit 2; }
            PROFILE="$2"; shift 2 ;;
        --suite)
            [ $# -ge 2 ] || { usage; exit 2; }
            SUITE="$2"; shift 2 ;;
        --manifest)
            [ $# -ge 2 ] || { usage; exit 2; }
            MANIFEST="$2"; shift 2 ;;
        --timeout)
            [ $# -ge 2 ] || { usage; exit 2; }
            TIMEOUT_SEC="$2"; shift 2 ;;
        -h|--help)
            usage; exit 0 ;;
        *)
            echo "[ci-gate] unknown argument: $1" >&2
            usage
            exit 2 ;;
    esac
done

if [ -z "$REPO" ] || [ -z "$PROFILE" ] || [ -z "$SUITE" ]; then
    usage
    exit 2
fi
case "$PROFILE" in
    V1|V2|V3|V4) ;;
    *) echo "[ci-gate] invalid profile: $PROFILE" >&2; exit 2 ;;
esac
if [ ! -d "$REPO" ]; then
    echo "[ci-gate] repo directory not found: $REPO" >&2
    exit 2
fi

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
CONTRACT_DIR="${ZIDOS_GATE_CONTRACT_DIR:-$SCRIPT_DIR}"
if [ -d "$CONTRACT_DIR" ]; then
    CONTRACT_DIR=$(CDPATH= cd -- "$CONTRACT_DIR" && pwd)
fi
if [ -z "$MANIFEST" ]; then
    MANIFEST="${ZIDOS_GATE_MANIFEST:-$CONTRACT_DIR/suites.conf}"
fi
if [ -z "$TIMEOUT_SEC" ]; then
    TIMEOUT_SEC="${ZIDOS_GATE_TIMEOUT_SEC:-120}"
fi
case "$TIMEOUT_SEC" in
    ''|*[!0-9]*) echo "[ci-gate] invalid timeout: $TIMEOUT_SEC" >&2; exit 2 ;;
esac

REPO=$(CDPATH= cd -- "$REPO" && pwd)
TMPDIR="${TMPDIR:-/tmp}"
export REPO PROFILE SUITE CONTRACT_DIR TMPDIR
export ZIDOS_REPO="$REPO" ZIDOS_PROFILE="$PROFILE" ZIDOS_SUITE="$SUITE" ZIDOS_CONTRACT_DIR="$CONTRACT_DIR"

echo "[ci-gate] contract_dir=$CONTRACT_DIR repo=$REPO profile=$PROFILE suite=$SUITE manifest=$MANIFEST timeout=${TIMEOUT_SEC}s"

suites_result() {
    # suites_result <STATUS> <EXIT>
    echo "SUITE_RESULT suite=$SUITE profile=$PROFILE status=$1 exit=$2"
}

SUITE_UPPER=$(printf '%s' "$SUITE" | tr '[:lower:]-' '[:upper:]_')
ENV_CMD=""
eval "ENV_CMD=\${ZIDOS_GATE_SUITE_CMD_${SUITE_UPPER}:-}"

CMD=""
FOUND=0
PROFILE_MISMATCH=0

if [ -n "${ENV_CMD:-}" ]; then
    CMD="$ENV_CMD"
    FOUND=1
elif [ -n "${ZIDOS_GATE_SUITE_CMD:-}" ]; then
    CMD="$ZIDOS_GATE_SUITE_CMD"
    FOUND=1
elif [ -r "$MANIFEST" ]; then
    while IFS='|' read -r m_suite m_profiles m_cmd || [ -n "${m_suite:-}" ]; do
        case "$m_suite" in
            ''|'#'*) continue ;;
        esac
        if [ "$m_suite" = "$SUITE" ]; then
            FOUND=1
            if [ "$m_profiles" = "*" ]; then
                PROFILE_MISMATCH=0
            else
                case ",$m_profiles," in
                    *",$PROFILE,"*) PROFILE_MISMATCH=0 ;;
                    *) PROFILE_MISMATCH=1 ;;
                esac
            fi
            CMD="$m_cmd"
            if [ "$PROFILE_MISMATCH" -eq 0 ]; then
                break
            fi
        fi
    done < "$MANIFEST"
fi

if [ "$FOUND" -ne 1 ]; then
    echo "[ci-gate] suite '$SUITE' is not declared for profile $PROFILE (manifest=$MANIFEST)" >&2
    suites_result MISSING 3
    exit 3
fi
if [ "$PROFILE_MISMATCH" -ne 0 ] || [ -z "$CMD" ]; then
    echo "[ci-gate] suite '$SUITE' is not declared for profile $PROFILE" >&2
    suites_result MISSING 3
    exit 3
fi
if [ "$CMD" = "SKIP" ] || [ "$CMD" = "SKIPPED" ]; then
    echo "[ci-gate] suite '$SUITE' explicitly skipped by manifest" >&2
    suites_result SKIPPED 4
    exit 4
fi

echo "[ci-gate] running suite command: $CMD"
cd "$REPO" || { suites_result FAIL 1; exit 1; }

if command -v timeout >/dev/null 2>&1; then
    timeout -s KILL "$TIMEOUT_SEC" sh -c "$CMD"
    rc=$?
else
    ( sh -c "$CMD" ) &
    child=$!
    (
        sleep "$TIMEOUT_SEC" 2>/dev/null
        kill -KILL "$child" 2>/dev/null
    ) &
    watchdog=$!
    wait "$child"
    rc=$?
    kill -KILL "$watchdog" 2>/dev/null
fi

if [ "$rc" -eq 0 ]; then
    echo "[ci-gate] suite '$SUITE' PASSED"
    suites_result PASS 0
    exit 0
elif [ "$rc" -eq 124 ]; then
    echo "[ci-gate] suite '$SUITE' TIMED_OUT after ${TIMEOUT_SEC}s" >&2
    suites_result TIMED_OUT 124
    exit 124
elif [ "$rc" -eq 137 ]; then
    echo "[ci-gate] suite '$SUITE' TIMED_OUT (killed) after ${TIMEOUT_SEC}s" >&2
    suites_result TIMED_OUT 124
    exit 124
else
    echo "[ci-gate] suite '$SUITE' FAILED with exit code $rc" >&2
    suites_result FAIL "$rc"
    exit 1
fi
