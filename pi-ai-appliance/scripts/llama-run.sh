#!/usr/bin/bash
set -Eeuo pipefail
source /etc/pi-ai/pi-ai.conf
source /etc/pi-ai/model.env

exec /opt/pi-ai/bin/llama-server \
    --model "$MODEL_DIR/$MODEL_FILE" \
    --host "$LLAMA_HOST" \
    --port "$LLAMA_PORT" \
    --ctx-size "$CONTEXT_SIZE" \
    --threads "$THREADS" \
    --batch-size "$BATCH_SIZE" \
    --ubatch-size "$UBATCH_SIZE" \
    ${MMPROJ_FILE:+--mmproj "$MODEL_DIR/$MMPROJ_FILE"}
