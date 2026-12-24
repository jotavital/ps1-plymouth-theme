# AI CLI Agent Installation Guide

This file guides AI CLI agents (Claude Code, Antigravity/AGY, Codex, or similar) through installing **ps1-plymouth-theme** safely on a user's machine.

## Safety Rules

- **Never** run `sudo` or modify `/usr/share/plymouth/` or `/etc/plymouth/` without explicit user approval.
- **Never** edit bootloader configs (`/etc/default/grub`, `/boot/grub/grub.cfg`, systemd-boot entries) automatically.
- Always run `./install.sh --dry-run` first and share the detected OS, plugin status, and options with the user before asking them to run `sudo`.

## Step 1 — Run Read-Only Dry-Run

```bash
./install.sh --dry-run
```

Confirm:
1. The target distro and initramfs method are detected correctly (`debian`, `redhat-suse`, `arch`, or `generic`).
2. `script.so` is found. If missing, share the exact package install command printed by the script (e.g., `sudo dnf install plymouth-plugin-script`).
3. Free space on `/boot` (or `/`) is >= `100 MB`.
4. Note whether the kernel parameter `splash` is present.

## Step 2 — Choose Options with the User

Ask if they want defaults or custom flags:
- `--speed classic` (default, ~9.5s) or `--speed fast` (~5.5s, recommended for fast NVMe boots)
- `--variant classic` (default, includes SCEA license text) or `--variant clean` (logo + `PlayStation™` only)

## Step 3 — Install (After User Approval)

```bash
sudo ./install.sh --speed <classic|fast> --variant <classic|clean>
```

## Step 4 — Verify & Rollback

- Confirm the active theme points to `ps1` (`update-alternatives --query default.plymouth` or `plymouth-set-default-theme`).
- Optionally preview in a window (preview-only, never rebuilds `initramfs`) if `plymouth-x11` is installed:
  - Boot sequence: `sudo ./install.sh --preview 12` (supports `--speed`/`--variant` temporarily without persisting)
  - Shutdown splash: `sudo ./install.sh --preview 5 --preview-mode shutdown`
- Share the clean rollback command:

```bash
sudo ./install.sh --uninstall
```
