#!/usr/bin/bash
set -Eeuo pipefail
[[ $(id -u) -eq 0 ]] || { echo "Run as root: sudo ./uninstall.sh" >&2; exit 1; }

echo "[pi-ai] Removing appliance services and application files"
for unit in pi-ai-irc-bot pi-ai-web pi-ai-llama; do
    systemctl disable --now "${unit}.service" 2>/dev/null || true
    rm -f "/etc/systemd/system/${unit}.service"
done
rm -f /etc/sudoers.d/pi-ai-model-switch
rm -rf -- /opt/pi-ai
rm -rf -- /var/lib/pi-ai/documents.db /var/lib/pi-ai/documents.db-shm /var/lib/pi-ai/documents.db-wal

echo "[pi-ai] Appliance configuration will be backed up, not overwritten."
stamp=$(date -u +%Y%m%dT%H%M%SZ)
for path in /etc/pi-ai /etc/ngircd/ngircd.conf /etc/systemd/journald.conf.d/00-pi-ai.conf /etc/systemd/zram-generator.conf /etc/hosts; do
    if [[ -e "$path" ]]; then cp -a -- "$path" "${path}.pi-ai-uninstall.${stamp}" 2>/dev/null || true; fi
done
rm -rf -- /etc/pi-ai
rm -f /etc/systemd/journald.conf.d/00-pi-ai.conf

restore_latest_backup() {
    local path=$1
    local backup
    backup=$(ls -1d "${path}".pi-ai-backup.* 2>/dev/null | sort | tail -n1)
    [[ -n "$backup" ]] || return 0
    cp -a -- "$backup" "$path"
}
restore_latest_backup /etc/ngircd/ngircd.conf
restore_latest_backup /etc/systemd/zram-generator.conf

if nmcli -t -f NAME con show 2>/dev/null | grep -Fxq "Pi-AI"; then
    nmcli con down "Pi-AI" >/dev/null 2>&1 || true
    nmcli con delete "Pi-AI" >/dev/null
fi
systemctl daemon-reload
systemctl daemon-reload

echo "[pi-ai] Appliance removed. Models and runtime account removed."
echo "[pi-ai] Backups are marked .pi-ai-uninstall.${stamp}"
