#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
python3 -m venv .venv
.venv/bin/python -m pip install --retries 1 --timeout 15 -r requirements.txt
printf '\nLocSim is ready. Open launch.command to start.\n'
