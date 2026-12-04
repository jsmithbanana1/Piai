# Pi-AI: Fully Offline Raspberry Pi AI Appliance

This project turns an exact Raspberry Pi 3 Model B (BCM2837, 1 GB RAM) running
Raspberry Pi OS Lite 64-bit into a local AI appliance with no cloud dependency.

## Included
- Native `llama.cpp`/`llama-server`, OpenAI-compatible API on loopback.
- Default Qwen2.5 0.5B Instruct Q4_K_M model (Apache-2.0).
- Optional Qwen3 0.6B model and experimental SmolVLM 256M vision model.
- Lightweight mobile-friendly web chat, local history and 512 KB text indexing.
- NetworkManager hotspot `Pi-AI`, WPA2, gateway `10.42.0.1`.
- Offline ngIRCd server and optional `!ai` Python bot.
- zram with Zstandard, volatile journald logs and conservative compilation.
- Idempotent installer, uninstall script, health checks and backups.

The AI is slow on Cortex-A53. Small prompts, 512 context tokens and short
responses are recommended. The Pi 3 has no usable GPU acceleration.

## Hardware and OS
- Raspberry Pi 3 Model B, not 3B+.
- 16 GB or larger microSD card with at least 6 GB free.
- Raspberry Pi OS Lite 64-bit based on Debian 12 Bookworm or Debian 13 Trixie.
- Temporary internet access during installation.

## Flash and initial setup
1. Flash Raspberry Pi OS Lite (64-bit) with Raspberry Pi Imager.
2. Enable SSH or attach a keyboard.
3. Complete first boot and obtain an IP address.
4. Run `sudo apt update && sudo apt full-upgrade -y && sudo reboot`.
5. Reconnect and verify `uname -m` prints `aarch64`.

## Transfer and install
Place the project directory on the Pi, for example in `~/pi-ai-appliance`:

```bash
cd ~
scp -r pi-ai-appliance pi@PI-IP:
ssh pi@PI-IP
cd ~/pi-ai-appliance
sudo ./install.sh
```

The installer may take substantial time on the Pi. It does not repartition or
format storage. `sudo ./install.sh --dry-run` checks prerequisites only.
Installation errors are written to `/var/log/pi-ai-install.log`.

The hotspot password is generated once and stored in `/etc/pi-ai/ap-password`.
It is printed once at installation; preserve it in a password manager.

## Access
After installation:
- Web UI: `http://ai.local:3000` or `http://10.42.0.1:3000`
- Wi-Fi SSID: `Pi-AI`
- WPA2 password: generated during installation
- IRC: `10.42.0.1`, port `6667`, channel `#pi-ai`

No internet connection sharing is required. The default gateway can remain
local-only. The llama API is bound to `127.0.0.1:8080` and is not exposed to
the hotspot. The web UI is exposed on the LAN/hotspot; do not bridge or route
it to an untrusted network.

IRC clients (e.g. HexChat) set server `10.42.0.1:6667` and join `#pi-ai`.
Send `!ai your question` to ask the bot.

## Chat
Open the web UI, enter a prompt and send it. Conversation history is stored only
in browser local storage. Clearing it also requires pressing **Clear conversation**.

Chat history is not sent elsewhere. Uploaded text is limited to 512 KB and is
indexed locally in SQLite FTS5. PDF, executable, image and binary files are not
executed or indexed. The interface deliberately has no external assets.

## Models
List metadata:

```bash
cat /opt/pi-ai/models/metadata.json
```

Download a model:

```bash
sudo /opt/pi-ai/scripts/model-download.sh qwen25-05b-q4km
sudo /opt/pi-ai/scripts/model-download.sh qwen3-06b-q4
sudo /opt/pi-ai/scripts/model-download.sh smolvlm-256m-q8
```

Switch models from SSH:

```bash
sudo /opt/pi-ai/scripts/model-switch.sh qwen25-05b-q4km
sudo /opt/pi-ai/scripts/model-switch.sh qwen3-06b-q4
sudo /opt/pi-ai/scripts/model-switch.sh smolvlm-256m-q8
```

The web UI model selector invokes the same switch script through a narrowly
scoped sudoers rule. Model downloads verify upstream Hugging Face LFS SHA-256
values. Vision support is experimental and may require reduced image/context
settings.

## Maintenance

```bash
sudo /opt/pi-ai/scripts/health-check.sh
sudo systemctl status pi-ai-llama.service pi-ai-web.service ngircd.service pi-ai-irc-bot.service
sudo journalctl --since today -u pi-ai-llama.service -u pi-ai-web.service
swapon --show
df -h /
free -h
```

To update components while temporarily online:

```bash
sudo apt update
sudo apt upgrade
cd /path/to/pi-ai-appliance
sudo git pull
sudo ./install.sh
```

Re-run the installer to install missing components safely. Existing hotspot
credentials and configuration are preserved. Component and model updates do not
require cloud services after transfer/download.

To change hotspot settings, edit `/etc/pi-ai/pi-ai.conf` before reinstalling,
or use NetworkManager:

```bash
nmcli con show "Pi-AI"
nmcli con mod "Pi-AI" 802-11-wireless.ssid NEW-NAME
sudo nmcli con mod "Pi-AI" 802-11-wireless-security.psk 'NEW-PASSWORD'
sudo nmcli con down "Pi-AI"
sudo nmcli con up "Pi-AI"
```

## Offline operation
After installation, disconnect Ethernet and Wi-Fi uplinks. The local hotspot
must remain enabled. Devices connect to `Pi-AI`, open `http://ai.local:3000`,
and can chat and IRC without internet.

## Troubleshooting
- Web UI unavailable: `sudo systemctl restart pi-ai-web.service`
- AI unavailable: `sudo systemctl restart pi-ai-llama.service`
- Logs absent: journald is intentionally volatile; run `sudo dmesg`.
- Hotspot unavailable: `nmcli device status; nmcli con show "Pi-AI"`
- zram: `swapon --show; cat /proc/swaps`
- IRC unavailable: `sudo systemctl restart ngircd.service pi-ai-irc-bot.service`
- Memory pressure: keep context at 512, use the default model and reboot.
- Hostname: use `http://10.42.0.1:3000` if `ai.local` does not resolve.

## Backup and restore
Back up the entire SD card while it is unmounted from a second computer:

```bash
sudo umount /dev/sdX1 /dev/sdX2 2>/dev/null || true
sudo dd if=/dev/sdX of=pi-ai-card.img bs=4M conv=fsync status=progress
sync
```

Restore only to a dedicated card:

```bash
sudo dd if=pi-ai-card.img of=/dev/sdX bs=4M conv=fsync status=progress
sync
```

Application data also exists at `/var/lib/pi-ai`; copy it to an external
computer before major changes:

```bash
sudo tar -C /var/lib/pi-ai -czf ~/pi-ai-data.tar.gz .
```

## Uninstall

```bash
cd ~/pi-ai-appliance
sudo ./uninstall.sh
```

The uninstall removes only Pi-AI services and application files. Existing
configuration and unrelated packages are preserved. Configuration backups use
`.pi-ai-uninstall.TIMESTAMP` suffixes. Model files are removed with
`/var/lib/pi-ai`; document data is removed as part of this appliance data.
