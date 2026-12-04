#!/usr/bin/bash
set -Eeuo pipefail
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
source "$SCRIPT_DIR/common.sh"

model_id=${1:-${DEFAULT_MODEL:-qwen25-05b-q4km}}
require_cmd curl
require_cmd python3
require_cmd sha256sum

mkdir -p "${MODEL_DIR:-/var/lib/pi-ai/models}"
mapfile -t info < <(python3 - "$model_id" <<'PY'
import json, sys
with open("/opt/pi-ai/models/metadata.json", "r", encoding="utf-8") as f:
    data=json.load(f)
found=next((m for m in data["models"] if m["id"] == sys.argv[1]), None)
if not found:
    raise SystemExit("Unknown model id")
print(found["repository"])
print(found["file"])
print(found.get("mmproj", ""))
PY
)
[[ ${#info[@]} -eq 3 ]] || die "Could not read model metadata"
repo=${info[0]}
file=${info[1]}
mmproj=${info[2]}

download_one() {
    local name=$1
    local url="https://huggingface.co/${repo}/resolve/main/${name}?download=true"
    local dest="${MODEL_DIR}/${name}"
    if [[ -f "$dest" ]]; then
        log "Already downloaded: $name"
    else
        tmp=$(mktemp "${MODEL_DIR}/.${name}.XXXXXX")
        trap 'rm -f -- "$tmp"' RETURN
        log "Downloading $name"
        curl --fail --location --retry 3 --retry-delay 3 -- "$url" -o "$tmp"
        mv -- "$tmp" "$dest"
    fi
    local api="https://huggingface.co/api/models/${repo}"
    local expected
    expected=$(curl --fail --silent --show-error -- "$api" |
        python3 -c 'import json,sys; d=json.load(sys.stdin); n=sys.argv[1]; print(next((x["lfs"]["sha256"] for x in d["siblings"] if x["rfilename"] == n and "lfs" in x), ""))' "$name")
    [[ -n "$expected" ]] || die "Could not obtain upstream SHA-256 for $name"
    actual=$(sha256sum "$dest" | awk '{print $1}')
    [[ "$actual" == "$expected" ]] || die "SHA-256 mismatch for $name"
    chmod 0640 "$dest"
    log "Verified $name ($actual)"
}

download_one "$file"
[[ -n "$mmproj" ]] && download_one "$mmproj"
