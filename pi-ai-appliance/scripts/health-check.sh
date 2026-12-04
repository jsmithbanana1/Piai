#!/usr/bin/bash
set -u
fail=0
check() {
    local name=$1
    shift
    if "$@" >/dev/null 2>&1; then
        printf '[PASS] %s\n' "$name"
    else
        printf '[FAIL] %s\n' "$name" >&2
        fail=1
    fi
}
check "llama-server executable" test -x /opt/pi-ai/bin/llama-server
check "default model exists" test -s /var/lib/pi-ai/models/qwen2.5-0.5b-instruct-q4_k_m.gguf
check "model environment" test -r /etc/pi-ai/model.env
check "llama systemd service" systemctl is-active --quiet pi-ai-llama.service
check "web systemd service" systemctl is-active --quiet pi-ai-web.service
check "web HTTP" curl -fsS --max-time 5 http://127.0.0.1:3000/api/status
check "llama HTTP" curl -fsS --max-time 5 http://127.0.0.1:8080/health
check "ngircd systemd service" systemctl is-active --quiet ngircd.service
check "IRC port" timeout 3 bash -c 'exec 3<>/dev/tcp/127.0.0.1/6667'
check "Wi-Fi AP profile" sh -c 'nmcli -t -f NAME con show 2>/dev/null | grep -Fxq "Pi-AI"'
check "active AP" sh -c 'nmcli -t -f GENERAL.STATE con show "Pi-AI" 2>/dev/null | grep -Eq "activated|activated \(externally\)"'
if [[ $fail -ne 0 ]]; then exit 1; fi
