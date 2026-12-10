#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ ! -x .venv/bin/python ]]; then
  echo "Run setup.command first to install LocSim's dependencies."
  exit 1
fi
PYTHON="$PWD/.venv/bin/python"
if ! "$PYTHON" -c 'import flask, webview, rumps, pymobiledevice3' 2>/dev/null; then
  echo "Dependencies are incomplete. Run setup.command with internet access, then try again."
  exit 1
fi
TUNNEL_PID=""
TUNNEL_LOG="$(mktemp -t locsim-tunnel)"
cleanup() {
  if [[ -n "$TUNNEL_PID" ]]; then
    sudo kill "$TUNNEL_PID" 2>/dev/null || true
    wait "${TUNNEL_JOB:-}" 2>/dev/null || true
  fi
  rm -f "$TUNNEL_LOG" "$TUNNEL_LOG.pid"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
if ! "$PYTHON" -c 'import urllib.request; urllib.request.urlopen("http://127.0.0.1:49151/", timeout=1)' 2>/dev/null; then
  sudo -v
  # exec preserves this shell PID, so cleanup targets only our daemon.
  sudo /bin/bash -c 'echo $$ > "$1"; exec "$2" -m pymobiledevice3 remote tunneld' -- "$TUNNEL_LOG.pid" "$PYTHON" > "$TUNNEL_LOG" 2>&1 &
  TUNNEL_JOB=$!
  for attempt in {1..40}; do
    if [[ -s "$TUNNEL_LOG.pid" ]]; then TUNNEL_PID="$(cat "$TUNNEL_LOG.pid")"; fi
    if "$PYTHON" -c 'import urllib.request; urllib.request.urlopen("http://127.0.0.1:49151/", timeout=1)' 2>/dev/null; then break; fi
    if ! kill -0 "$TUNNEL_JOB" 2>/dev/null; then cat "$TUNNEL_LOG"; exit 1; fi
    sleep 0.5
  done
  rm -f "$TUNNEL_LOG.pid"
  if ! "$PYTHON" -c 'import urllib.request; urllib.request.urlopen("http://127.0.0.1:49151/", timeout=1)' 2>/dev/null; then
    echo "Tunnel did not become ready. Check your iPhone connection."
    cat "$TUNNEL_LOG"
    exit 1
  fi
fi
"$PYTHON" menubar.py
