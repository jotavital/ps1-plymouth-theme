**English** · [Português (BR)](README.pt-BR.md)

# ps1-plymouth-theme

A lightweight, high-resolution **PlayStation 1 (PSX) Classic** boot splash theme for **Plymouth**, built with a hybrid engine that combines **native 50 FPS background/opacity fades** with **compact cropped 1080p-native PNG sprites**.

![ps1-plymouth-theme preview](assets/preview.gif)

## Why Hybrid Instead of Raw Video Frames?

A naive conversion of a 15-second 1080p video produces 300+ Full HD PNGs (~30–80 MB in `initramfs` and ~2.4 GB of uncompressed RAM during boot).

Because most of the PS1 boot sequence consists of solid black/white backgrounds and smooth opacity fades, `ps1-plymouth-theme` only extracts the **actual morphing SCE diamond** (18 cropped sprites) plus the static logos and wordmarks:

- **Total theme size:** ~1.1 MB (minimal impact on `initramfs`)
- **Estimated boot RAM:** ~20–25 MB (vs. ~2.4 GB with raw frames)
- **Sharp on any monitor:** `1080p`-native cropped assets scaled uniformly for `720p`, `1080p`, `1440p`, `4K`, `21:9` ultrawide, and `4:3` — with no black/white letterboxing
- **Zero runtime dependencies:** ready-to-use PNGs are bundled in `theme/ps1/` (no `ffmpeg` or `python3` needed to install)

## Features

- **Classic PS1 boot sequence:** Black → White fade, Sony Computer Entertainment diamond morph, `SONY` / `COMPUTER ENTERTAINMENT™`, transition to pure black, 3D PlayStation logo, `PlayStation™` wordmark, and optional SCEA license text — holds cleanly on the final frame (no loop).
- **Shutdown & reboot aware:** Skips the white screen and smoothly fades in the 3D PlayStation logo directly on pure black.
- **LUKS disk encryption ready:** If a passphrase prompt appears (even during the white Sony phase), the theme switches to pure black, displays a compact PlayStation logo above center, and renders crisp white text and dot bullets (`bullet.png`).
- **System updates mode:** Displays the PlayStation logo on black with a progress percentage indicator.
- **Safe, distro-agnostic installer:** Auto-detects distro, `script.so` plugin, `/boot` free space, and `initramfs` tool, backs up your previous theme, and supports `--dry-run` and `--uninstall`.

## Quick Install

```bash
git clone https://github.com/jotavital/ps1-plymouth-theme.git
cd ps1-plymouth-theme
sudo ./install.sh
```

Want to simulate everything safely before using `sudo`?

```bash
./install.sh --dry-run
```

## Customization Options

| Flag | Default | Description |
| --- | --- | --- |
| `--speed classic\|fast` | `classic` | `classic` (~9.5s, console-accurate pacing) or `fast` (~5.5s, SSD/NVMe friendly) |
| `--variant classic\|clean` | `classic` | `classic` shows `PlayStation™` + SCEA license text; `clean` shows logo + `PlayStation™` only |
| `--dry-run` | — | Run read-only checks and print planned actions without modifying the system |
| `--preview [SECONDS]` | `10` | Preview-only mode in a window via `plymouth-x11` (never installs or rebuilds `initramfs`; combines safely with `--speed` and `--variant` temporarily) |
| `--preview-mode boot\|shutdown` | `boot` | Select whether `--preview` displays the `boot` sequence or the `shutdown` splash |
| `--uninstall` | — | Remove `ps1` and restore your previously active Plymouth theme |
| `-h, --help` | — | Show help message |

Examples:

```bash
# Faster pacing for NVMe boots + clean black screen
sudo ./install.sh --speed fast --variant clean

# Preview the installed theme for 12 seconds (preview-only, no reinstall)
sudo ./install.sh --preview 12

# Temporarily preview a different preset without changing your installed config
sudo ./install.sh --speed fast --variant clean --preview 8

# Preview the shutdown splash screen
sudo ./install.sh --preview 5 --preview-mode shutdown

# Restore your previous Plymouth theme
sudo ./install.sh --uninstall
```

## Supported Distributions

| Family | Activation & Initramfs Tool |
| --- | --- |
| Debian / Ubuntu / Zorin OS / Linux Mint / Pop!_OS | `update-alternatives` + `update-initramfs -u` |
| Fedora / RHEL / Nobara / AlmaLinux / Rocky / openSUSE | `plymouth-set-default-theme -R ps1` (fallback: `dracut`) |
| Arch Linux / Manjaro / EndeavourOS / CachyOS / Garuda | `plymouth-set-default-theme ps1` + `mkinitcpio -P` / `dracut` / `booster` |
| Other distros (Void, Solus, generic) | `/etc/plymouth/plymouthd.conf` (backed up) + auto-detected rebuild tool |

> **Arch Linux note:** Make sure the `plymouth` hook is present in `HOOKS=` inside `/etc/mkinitcpio.conf`. `install.sh` checks this automatically and warns you if it is missing.

## Rebuild Assets from Source Video

The repository ships the original reference video in `src/ps1-intro.mp4` and the extraction pipeline in `scripts/extract-assets.py` (uses `gst-launch-1.0` or `ffmpeg` + `Pillow`):

```bash
python3 scripts/extract-assets.py
./scripts/package-release.sh v1.0.0
```

## Install with an AI CLI Agent (Claude Code, Antigravity/AGY, Codex)

See [AGENT_INSTALL.md](AGENT_INSTALL.md) for safe read-only checks and a guided installation workflow.

## Notes & Limitations

- **No boot audio:** Plymouth runs before user-space audio servers (PipeWire/PulseAudio) start, so the iconic PS1 startup chime cannot play during boot.
- **Fast SSD/NVMe boots:** If your system reaches the login screen in 5–7 seconds, try `--speed fast` so both the white Sony screen and black PlayStation screen are clearly visible.

## License

[MIT](LICENSE)
