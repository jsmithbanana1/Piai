#!/usr/bin/bash
set -Eeuo pipefail
umask 027
PROJECT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
LOG_FILE="/var/log/pi-ai-install.log"
DRY_RUN=false
for arg in "$@"; do
    case "$arg" in
        --dry-run) DRY_RUN=true ;;
        --help|-h)
            cat <<'EOF'
Usage: sudo ./install.sh [--dry-run]
EOF
            exit 0 ;;
        *) printf 'Unknown argument: %s\n' "$arg" >&2; exit 2 ;;
    esac
done

exec > >(tee -a "$LOG_FILE") 2>&1
trap 'rc=$?; if [[ $rc -ne 0 ]]; then printf "\n[pi-ai][ERROR] Installation stopped (exit %s). See %s\n" "$rc" "$LOG_FILE" >&2; fi' EXIT
[[ $(id -u) -eq 0 ]] || { echo "[pi-ai][ERROR] Run as root: sudo ./install.sh" >&2; exit 1; }

run() {
    if "$DRY_RUN"; then
        printf '[dry-run]'
        printf ' %q' "$@"
        printf '\n'
    else
        "$@"
    fi
}

backup() {
    [[ -e "$1" ]] || return 0
    stamp=$(date -u +%Y%m%dT%H%M%SZ)
    cp -a -- "$1" "${1}.pi-ai-backup.${stamp}"
    echo "[pi-ai] Backed up $1"
}

echo "[pi-ai] Starting installation at $(date -u)"
uname -m | grep -qx 'aarch64' || { echo "[pi-ai][ERROR] This installer requires 64-bit ARM (aarch64)." >&2; exit 1; }
. /etc/os-release
[[ "$ID" == "debian" ]] || { echo "[pi-ai][ERROR] Unsupported OS: $PRETTY_NAME" >&2; exit 1; }
case "${VERSION_CODENAME:-}" in bookworm|trixie) ;; *) echo "[pi-ai][ERROR] Raspberry Pi OS based on Bookworm or Trixie is required; found ${PRETTY_NAME:-unknown}" >&2; exit 1;; esac
model=$(tr -d '\000' </proc/device-tree/model 2>/dev/null || true)
echo "$model" | grep -Eq 'Raspberry Pi 3 Model B( Rev|$)' || { echo "[pi-ai][ERROR] Exact Raspberry Pi 3 Model B hardware is required: $model" >&2; exit 1; }
ram_kb=$(awk '/MemTotal/{print $2}' /proc/meminfo)
disk_kb=$(df -Pk / | awk 'NR==2 {print $4}')
[[ $ram_kb -ge 950000 ]] || echo "[pi-ai][WARN] Less than 1 GB RAM detected"
[[ $disk_kb -ge 6291456 ]] || { echo "[pi-ai][ERROR] At least 6 GB free storage is required." >&2; exit 1; }
ping -c 1 -W 3 1.1.1.1 >/dev/null 2>&1 || curl -fsSIL --retry 2 --connect-timeout 5 https://huggingface.co >/dev/null || { echo "[pi-ai][ERROR] Temporary internet access is required for installation." >&2; exit 1; }

if "$DRY_RUN"; then
    echo "[pi-ai] Dry-run complete. No changes made."
    exit 0
fi

install -d -m 0755 /etc/pi-ai /var/lib/pi-ai /var/lib/pi-ai/models /opt/pi-ai/bin /opt/pi-ai/scripts /opt/pi-ai/services /opt/pi-ai/messaging /opt/pi-ai/web /opt/pi-ai/web/static /var/log/pi-ai
install -m 0640 "$PROJECT_DIR/config/pi-ai.conf" /etc/pi-ai/pi-ai.conf
install -m 0644 "$PROJECT_DIR/models/metadata.json" /opt/pi-ai/models/metadata.json

if [[ -e /etc/pi-ai/ap-password ]]; then
    echo "[pi-ai] Preserving existing hotspot password"
    password=$(cat /etc/pi-ai/ap-password)
else
    password=$(openssl rand -base64 18 | tr -dc 'A-Za-z0-9' | head -c 20)
    install -m 0600 /dev/stdin /etc/pi-ai/ap-password <<<"$password"
fi
chmod 0600 /etc/pi-ai/ap-password
if [[ -t /dev/tty ]]; then
    printf '\n[pi-ai] HOTSPOT_PASSWORD=%s\n\n' "$password" >/dev/tty
else
    printf '\n[pi-ai] HOTSPOT_PASSWORD=%s\n\n' "$password" >&2
fi

run apt-get update
DEBIAN_FRONTEND=noninteractive run apt-get install -y --no-install-recommends \
    build-essential cmake ninja-build git curl ca-certificates openssl \
    python3 python3-venv sqlite3 flock avahi-daemon avahi-utils \
    network-manager ngircd

DEBIAN_FRONTEND=noninteractive run apt-get install -y --no-install-recommends systemd-zram-generator

# Configure volatile journals; preserve any existing configuration.
mkdir -p /etc/systemd/journald.conf.d
backup /etc/systemd/journald.conf.d/00-pi-ai.conf
cat >/etc/systemd/journald.conf.d/00-pi-ai.conf <<'EOF'
[Journal]
Storage=volatile
RuntimeMaxUse=16M
SystemMaxUse=16M
Compress=yes
EOF

# Configure zram only if no zram/zramswap manager is already active.
if swapon --show | awk '$1 ~ /^\\/dev\\/zram/{found=1} END{exit !found}'; then
    echo "[pi-ai] Existing active zram swap detected; leaving it unchanged"
elif systemctl is-active --quiet systemd-zram-setup@zram0.service 2>/dev/null; then
    echo "[pi-ai] Existing zram setup is active; leaving it unchanged"
elif dpkg-query -W -f='${Status}' systemd-zram-generator 2>/dev/null | grep -q 'install ok installed'; then
    backup /etc/systemd/zram-generator.conf
    cat >/etc/systemd/zram-generator.conf <<'EOF'
[zram0]
zram-fraction = 0.25
compression-algorithm = zstd
mount-point = none
EOF
    systemctl daemon-reload
    systemctl restart systemd-zram-setup@zram0.service
    swapon --show | grep -q '^/dev/zram' || { echo "[pi-ai][ERROR] zram was configured but no zram swap became active" >&2; exit 1; }
else
    echo "[pi-ai][ERROR] No safe zram manager is available. Install systemd-zram-generator or configure zram separately." >&2
    exit 1
fi

# Build llama.cpp without GPU assumptions. Use temporary swap only while compiling.
tmp_swap=""
mem_available=$(awk '/MemAvailable/{print $2}' /proc/meminfo)
swap_used=$(swapon --noheadings --bytes | awk '{sum+=$3} END{print sum+0}')
if [[ $mem_available -lt 400000 && $swap_used -lt 268435456 ]]; then
    tmp_swap=/tmp/pi-ai-build.swap
    rm -f "$tmp_swap"
    fallocate -l 512M "$tmp_swap"
    chmod 0600 "$tmp_swap"
    mkswap "$tmp_swap" >/dev/null
    swapon "$tmp_swap"
fi
cleanup_swap() {
    if [[ -n "$tmp_swap" ]]; then
        swapoff "$tmp_swap" 2>/dev/null || true
        rm -f -- "$tmp_swap"
    fi
}
trap 'rc=$?; cleanup_swap; if [[ $rc -ne 0 ]]; then printf "\n[pi-ai][ERROR] Installation stopped (exit %s). See %s\n" "$rc" "$LOG_FILE" >&2; fi' EXIT

build_dir=$(mktemp -d /tmp/pi-ai-llama.XXXXXX)
git clone --depth 1 --branch v1.1.1 https://github.com/ggml-org/llama.cpp.git "$build_dir"
cmake -S "$build_dir" -B "$build_dir/build" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_C_FLAGS="-O2 -march=armv8-a -mtune=cortex-a53" \
    -DCMAKE_CXX_FLAGS="-O2 -march=armv8-a -mtune=cortex-a53" \
    -DLLAMA_CURL=ON \
    -DGGML_NATIVE=OFF
cmake --build "$build_dir/build" --target llama-server -j2
install -m 0755 "$build_dir/build/bin/llama-server" /opt/pi-ai/bin/llama-server
rm -rf -- "$build_dir"
cleanup_swap
tmp_swap=""

# Accounts and application files.
getent group piaiserver >/dev/null || groupadd --system piaiserver
id piaiserver >/dev/null 2>&1 || useradd --system --gid piaiserver --home-dir /var/lib/pi-ai --shell /usr/sbin/nologin piaiserver
install -d -o piaiserver -g piaiserver -m 0750 /var/lib/pi-ai /var/lib/pi-ai/models
cp -a "$PROJECT_DIR/scripts/"*.sh /opt/pi-ai/scripts/
cp -a "$PROJECT_DIR/messaging/"* /opt/pi-ai/messaging/
cp -a "$PROJECT_DIR/web/"server.py /opt/pi-ai/web/
cp -a "$PROJECT_DIR/web/static" /opt/pi-ai/web/
cp -a "$PROJECT_DIR/models/metadata.json" /opt/pi-ai/models/metadata.json
chmod 0755 /opt/pi-ai/scripts/*.sh /opt/pi-ai/messaging/*.py /opt/pi-ai/web/server.py
chown -R root:piaiserver /opt/pi-ai
chmod 0640 /etc/pi-ai/pi-ai.conf
chown root:piaiserver /etc/pi-ai/pi-ai.conf

# Initial model and active selection.
cat >/etc/pi-ai/model.env <<'EOF'
MODEL_ID=qwen25-05b-q4km
MODEL_FILE=qwen2.5-0.5b-instruct-q4_k_m.gguf
MMPROJ_FILE=
EOF
chmod 0640 /etc/pi-ai/model.env
chown root:piaiserver /etc/pi-ai/model.env
"$PROJECT_DIR/scripts/model-download.sh" qwen25-05b-q4km

# ngircd local-only listener.
backup /etc/ngircd/ngircd.conf
install -m 0644 "$PROJECT_DIR/messaging/ngircd.conf" /etc/ngircd/ngircd.conf
install -m 0644 "$PROJECT_DIR/messaging/motd.txt" /opt/pi-ai/messaging/motd.txt

# systemd services.
install -m 0644 "$PROJECT_DIR/services/pi-ai-llama.service" /etc/systemd/system/pi-ai-llama.service
install -m 0644 "$PROJECT_DIR/services/pi-ai-web.service" /etc/systemd/system/pi-ai-web.service
install -m 0644 "$PROJECT_DIR/services/pi-ai-irc-bot.service" /etc/systemd/system/pi-ai-irc-bot.service

# Permit the web account to switch models but not arbitrary root commands.
cat >/etc/sudoers.d/pi-ai-model-switch <<'EOF'
piaiserver ALL=(root) NOPASSWD: /opt/pi-ai/scripts/model-switch.sh *
EOF
chmod 0440 /etc/sudoers.d/pi-ai-model-switch
visudo -c

# Configure Wi-Fi AP and local hostname.
wifi_if=$(nmcli -t -f DEVICE,TYPE,STATE device status | awk -F: '$2=="wifi" && $3!="unmanaged"{print $1; exit}')
[[ -n "$wifi_if" ]] || { echo "[pi-ai][ERROR] No managed Wi-Fi interface was detected." >&2; exit 1; }
gateway=$(awk -F= '/^AP_GATEWAY=/{gsub(/"/,"",$2); print $2}' /etc/pi-ai/pi-ai.conf)
ssid=$(awk -F= '/^AP_SSID=/{gsub(/"/,"",$2); print $2}' /etc/pi-ai/pi-ai.conf)
password=$(cat /etc/pi-ai/ap-password)
if nmcli -t -f NAME con show | grep -Fxq "Pi-AI"; then
    nmcli con mod "Pi-AI" connection.interface-name "$wifi_if" ipv4.addresses "${gateway}/24" ipv4.method shared \
        802-11-wireless.mode ap 802-11-wireless.ssid "$ssid" 802-11-wireless-security.key-mgmt wpa-psk \
        802-11-wireless-security.psk "$password"
else
    nmcli con add type wifi ifname "$wifi_if" con-name "Pi-AI" autoconnect yes ssid "$ssid" \
        802-11-wireless.mode ap 802-11-wireless.band bg 802-11-wireless.channel 6 \
        802-11-wireless-security.key-mgmt wpa-psk 802-11-wireless-security.psk "$password" \
        ipv4.method shared ipv4.addresses "${gateway}/24" ipv6.method disabled
fi
nmcli con down "Pi-AI" >/dev/null 2>&1 || true
nmcli con up "Pi-AI"

# Local name: both hosts entries and mDNS.
backup /etc/hosts
grep -qE '(^|[[:space:]])ai\.local([[:space:]]|$)' /etc/hosts || printf '\n%s ai.local ai\n' "$gateway" >>/etc/hosts
systemctl enable --now avahi-daemon

systemctl daemon-reload
systemctl enable --now pi-ai-llama.service pi-ai-web.service ngircd.service pi-ai-irc-bot.service

sleep 3
"$PROJECT_DIR/scripts/health-check.sh"

echo
echo "[pi-ai] Installation complete"
echo "[pi-ai] URL: http://ai.local:3000 or http://${gateway}:3000"
echo "[pi-ai] Wi-Fi: SSID=$ssid (password was displayed once at the start)"
echo "[pi-ai] IRC: $gateway port 6667, channel #pi-ai"
echo "[pi-ai] Default model: qwen25-05b-q4km"
