#!/usr/bin/bash
set -Eeuo pipefail
cd "$(dirname "$0")/.."
python3 -m unittest discover -s tests -v
for script in install.sh uninstall.sh scripts/*.sh; do
    bash -n "$script"
done
python3 -m py_compile web/server.py messaging/ai-bot.py
