#!/usr/bin/bash
set -Eeuo pipefail
umask 027

export LC_ALL=C
CONFIG_FILE="${CONFIG_FILE:-/etc/pi-ai/pi-ai.conf}"
if [[ -r "$CONFIG_FILE" ]]; then
    # shellcheck disable=SC1090
    source "$CONFIG_FILE"
elif [[ -r "$(dirname "$0")/../config/pi-ai.conf" ]]; then
    source "$(dirname "$0")/../config/pi-ai.conf"
elif [[ -r "/workspaces/Piai/pi-ai-appliance/config/pi-ai.conf" ]]; then
    source "/workspaces/Piai/pi-ai-appliance/config/pi-ai.conf"
fi

log() { printf '[pi-ai] %s\n' "$*"; }
warn() { printf '[pi-ai][WARN] %s\n' "$*" >&2; }
die() { printf '[pi-ai][ERROR] %s\n' "$*" >&2; exit 1; }
require_root() { [[ $(id -u) -eq 0 ]] || die "Run this command as root (sudo ./install.sh)."; }
require_cmd() { command -v "$1" >/dev/null 2>&1 || die "Required command is unavailable: $1"; }

