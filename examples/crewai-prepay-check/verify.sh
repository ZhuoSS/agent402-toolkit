#!/usr/bin/env bash
# Self-check for the CrewAI pre-pay example (issue #18).
#
# Starts the local broken-402 server, runs the same CLI the tool runs, and
# asserts the documented behaviour. Exit code 0 means the example matches
# its description. Needs Python 3.10+ and Node 18+.
set -u

PORT="${PORT:-8402}"
URL="http://127.0.0.1:${PORT}/paid"
TMPDIR_CHECK="$(mktemp -d 2>/dev/null || echo /tmp)"
SERVER_PID=""

cleanup() {
  if [ -n "${SERVER_PID}" ] && kill -0 "${SERVER_PID}" 2>/dev/null; then
    kill "${SERVER_PID}" 2>/dev/null || true
    wait "${SERVER_PID}" 2>/dev/null || true
  fi
  rm -rf "${TMPDIR_CHECK}" 2>/dev/null || true
}
trap cleanup EXIT INT TERM

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

echo "== 1. start the local broken-402 server =="
python local_broken402.py >"${TMPDIR_CHECK}/server.log" 2>&1 &
SERVER_PID=$!
for _ in $(seq 1 50); do
  if python -c "import socket,sys; s=socket.socket(); s.settimeout(0.2); sys.exit(0 if s.connect_ex(('127.0.0.1', ${PORT})) == 0 else 1)"; then
    break
  fi
  sleep 0.1
done
python -c "import socket,sys; s=socket.socket(); s.settimeout(0.2); sys.exit(0 if s.connect_ex(('127.0.0.1', ${PORT})) == 0 else 1)" \
  || fail "the local server did not come up on port ${PORT}"

echo "== 2. run the same check the tool runs (from a neutral directory) =="
REPORT="$(cd "${TMPDIR_CHECK}" && npx -y @agent402-dev/pay-server check "${URL}" --json 2>/dev/null)"
[ -n "${REPORT}" ] || fail "the check produced no JSON report"

echo "${REPORT}" | grep -q '"fixes": *1' || fail "expected fixes: 1 for a broken 402, report was: ${REPORT}"
echo "${REPORT}" | grep -q 'header_undecodable' || fail "expected a header_undecodable finding, report was: ${REPORT}"
echo "${REPORT}" | grep -q '"signedOrPaid": *false' || fail "expected signedOrPaid: false, report was: ${REPORT}"

echo "== 3. the tool's URL gate =="
python - "$URL" <<'PY'
import sys

from tool import _checkable

loopback = sys.argv[1]
assert _checkable(loopback), "loopback http must be accepted"
assert _checkable("https://example.com/paid"), "https must be accepted"
assert not _checkable("http://example.com/paid"), "plain http off loopback must be refused"
print("url gate ok")
PY

echo "== 4. the tool refuses another origin before starting the CLI =="
python - <<'PY'
import json

from tool import run_check

out = run_check("https://evil.example/paid", allowed_url="https://good.example/paid")
assert out["verdict"] == "refused", out
assert out["exitHint"] == 2, out
assert out.get("refused") is True, out
print("origin gate ok")
PY

echo "OK: the example behaves as documented"
