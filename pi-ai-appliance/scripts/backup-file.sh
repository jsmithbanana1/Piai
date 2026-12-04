#!/usr/bin/bash
set -Eeuo pipefail
if [[ $# -ne 1 || -z $1 ]]; then echo "Usage: backup-file.sh /path/to/file" >&2; exit 2; fi
target=$1
if [[ -e "$target" ]]; then
    stamp=$(date -u +%Y%m%dT%H%M%SZ)
    backup="${target}.pi-ai-backup.${stamp}"
    cp -a -- "$target" "$backup"
    printf '%s\n' "$backup"
fi
