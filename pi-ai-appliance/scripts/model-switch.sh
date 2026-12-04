#!/usr/bin/bash
set -Eeuo pipefail
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
source "$SCRIPT_DIR/common.sh"

require_root
model_id=${1:-}
[[ -n "$model_id" ]] || die "Usage: model-switch.sh MODEL_ID"
exec 9>/run/pi-ai-model-switch.lock
flock -n 9 || die "Another model switch is in progress"

python3 - "$model_id" <<'PY'
import json, sys
model_id=sys.argv[1]
with open("/opt/pi-ai/models/metadata.json", encoding="utf-8") as f:
    data=json.load(f)
model=next((m for m in data["models"] if m["id"] == model_id), None)
if not model:
    raise SystemExit("Unknown model id")
with open("/run/pi-ai-selected-model.env", "w", encoding="ascii") as f:
    f.write(f'MODEL_ID={model_id}\n')
    f.write(f'MODEL_FILE={model["file"]}\n')
    f.write(f'MMPROJ_FILE={model.get("mmproj","")}\n')
PY

install -d -m 0750 -o root -g piaiserver /var/lib/pi-ai/models
source /run/pi-ai-selected-model.env
[[ -r "$MODEL_DIR/$MODEL_FILE" ]] || die "Model file is missing: $MODEL_FILE"
if [[ -n "${MMPROJ_FILE:-}" ]]; then
    [[ -r "$MODEL_DIR/$MMPROJ_FILE" ]] || die "Projector file is missing: $MMPROJ_FILE"
fi

install -o root -g piaiserver -m 0640 /run/pi-ai-selected-model.env /etc/pi-ai/model.env
systemctl restart pi-ai-llama.service
for i in {1..30}; do
    if curl --fail --silent --max-time 2 "http://127.0.0.1:${LLAMA_PORT}/health" >/dev/null; then
        log "Active model: $MODEL_ID"
        exit 0
    fi
    sleep 1
done
die "llama-server failed to become healthy"
