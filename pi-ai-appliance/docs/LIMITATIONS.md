# Hardware limitations

This project targets Raspberry Pi 3 Model B hardware only. The 1 GB RAM and
Cortex-A53 CPU cannot provide desktop-class performance. Responses are
generally slow; 512-token context is intentionally conservative. The optional
SmolVLM vision model is experimental and may be too slow or memory-heavy for
reliable use.

The Qwen3 alternative is larger and less predictable in memory use than the
default model. Switching or adding models does not guarantee that a model fits
memory. `/opt/pi-ai/scripts/model-download.sh` and `model-switch.sh` enforce
file existence and SHA-256 verification, but never download or load more than
one model at a time. The installer does not claim physical hardware validation.
