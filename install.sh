#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
THEME_NAME="ps1"
THEME_SRC_DIR="${SCRIPT_DIR}/theme/${THEME_NAME}"
THEME_DEST_DIR="/usr/share/plymouth/themes/${THEME_NAME}"
BACKUP_DIR="/var/backups/ps1-plymouth"
PREV_THEME_FILE="${BACKUP_DIR}/previous-theme"
PLYMOUTH_CONF="/etc/plymouth/plymouthd.conf"
MIN_BOOT_FREE_MB=100

SPEED_MODE="classic"
VARIANT="classic"
EXPLICIT_SPEED="false"
EXPLICIT_VARIANT="false"
DRY_RUN="false"
UNINSTALL="false"
PREVIEW_SECONDS=""
PREVIEW_MODE="boot"

# Setup ANSI colors (respect TTY and NO_COLOR)
if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
    BOLD=$'\033[1m'
    DIM=$'\033[2m'
    RESET=$'\033[0m'
    CYAN=$'\033[36m'
    MAGENTA=$'\033[35m'
    GREEN=$'\033[32m'
    YELLOW=$'\033[33m'
    RED=$'\033[31m'
else
    BOLD=""
    DIM=""
    RESET=""
    CYAN=""
    MAGENTA=""
    GREEN=""
    YELLOW=""
    RED=""
fi

print_banner() {
    printf "\n"
    printf "  ${CYAN}╭─────────────────────────────────────────────╮${RESET}\n"
    printf "  ${CYAN}│${RESET}  ${BOLD}ps1-plymouth-theme${RESET}                         ${CYAN}│${RESET}\n"
    printf "  ${CYAN}│${RESET}  ${DIM}PlayStation 1 Classic boot splash installer${RESET} ${CYAN}│${RESET}\n"
    printf "  ${CYAN}╰─────────────────────────────────────────────╯${RESET}\n"
    printf "\n"
}

step() {
    printf "\n  ${CYAN}▸${RESET} ${BOLD}[%s] %s${RESET}\n" "$1" "$2"
}

ok() {
    printf "    ${GREEN}✓${RESET} %s\n" "$1"
}

info() {
    printf "    ${DIM}·${RESET} %s\n" "$1"
}

warn() {
    printf "    ${YELLOW}!${RESET} %s\n" "$1" >&2
}

err() {
    printf "\n  ${RED}✗ %s${RESET}\n\n" "$1" >&2
}

kv() {
    printf "    ${DIM}%-16s${RESET} %s\n" "$1" "$2"
}

usage() {
    print_banner
    cat <<EOF
  ${BOLD}Usage:${RESET}
    sudo ./install.sh [options]

  ${BOLD}Options:${RESET}
    ${CYAN}--speed MODE${RESET}          Animation pacing: classic, fast ${DIM}(default: classic)${RESET}
    ${CYAN}--variant MODE${RESET}        Black screen text: classic, clean ${DIM}(default: classic)${RESET}
    ${CYAN}--dry-run${RESET}             Simulate checks and actions without modifying the system
    ${CYAN}--preview [SEC]${RESET}       Show live preview via plymouth-x11 ${DIM}(default: 10s)${RESET}
    ${CYAN}--preview-mode MODE${RESET}   Preview mode: boot, shutdown ${DIM}(default: boot)${RESET}
    ${CYAN}--uninstall${RESET}           Remove ps1 theme and restore previous Plymouth theme
    ${CYAN}-h, --help${RESET}            Show this help message

  ${BOLD}Examples:${RESET}
    ./install.sh --dry-run
    sudo ./install.sh
    sudo ./install.sh --speed fast --variant clean
    sudo ./install.sh --preview 12
    sudo ./install.sh --speed fast --variant clean --preview 8
    sudo ./install.sh --preview 5 --preview-mode shutdown
    sudo ./install.sh --uninstall

EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --speed)
            if [[ $# -lt 2 ]]; then
                err "Missing value for --speed"
                exit 1
            fi
            SPEED_MODE="$2"
            EXPLICIT_SPEED="true"
            shift 2
            ;;
        --variant)
            if [[ $# -lt 2 ]]; then
                err "Missing value for --variant"
                exit 1
            fi
            VARIANT="$2"
            EXPLICIT_VARIANT="true"
            shift 2
            ;;
        --dry-run)
            DRY_RUN="true"
            shift
            ;;
        --preview)
            if [[ $# -ge 2 && "$2" =~ ^[0-9]+$ ]]; then
                PREVIEW_SECONDS="$2"
                shift 2
            else
                PREVIEW_SECONDS="10"
                shift
            fi
            ;;
        --preview-mode)
            if [[ $# -lt 2 ]]; then
                err "Missing value for --preview-mode"
                exit 1
            fi
            PREVIEW_MODE="$2"
            shift 2
            ;;
        --uninstall)
            UNINSTALL="true"
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            err "Unknown option: $1"
            usage
            exit 1
            ;;
    esac
done

if [[ "${SPEED_MODE}" != "classic" && "${SPEED_MODE}" != "fast" ]]; then
    err "Invalid --speed value '${SPEED_MODE}'. Use 'classic' or 'fast'."
    exit 1
fi

if [[ "${VARIANT}" != "classic" && "${VARIANT}" != "clean" ]]; then
    err "Invalid --variant value '${VARIANT}'. Use 'classic' or 'clean'."
    exit 1
fi

if [[ "${PREVIEW_MODE}" != "boot" && "${PREVIEW_MODE}" != "shutdown" ]]; then
    err "Invalid --preview-mode value '${PREVIEW_MODE}'. Use 'boot' or 'shutdown'."
    exit 1
fi

if [[ "${UNINSTALL}" == "true" && -n "${PREVIEW_SECONDS}" ]]; then
    err "Cannot combine --uninstall and --preview."
    exit 1
fi

if [[ "${VARIANT}" == "classic" ]]; then
    SHOW_LICENSE="1"
else
    SHOW_LICENSE="0"
fi

detect_os() {
    OS_ID="unknown"
    OS_ID_LIKE=""
    OS_NAME="Linux"

    if [[ -r /etc/os-release ]]; then
        # shellcheck disable=SC1091
        . /etc/os-release
        OS_ID="${ID:-unknown}"
        OS_ID_LIKE="${ID_LIKE:-}"
        OS_NAME="${PRETTY_NAME:-${NAME:-Linux}}"
    fi
}

find_script_plugin() {
    local candidate=""

    if command -v plymouth >/dev/null 2>&1; then
        local plugin_dir=""
        plugin_dir="$(plymouth --get-splash-plugin-path 2>/dev/null || true)"
        plugin_dir="${plugin_dir%/}"

        if [[ -n "${plugin_dir}" && -f "${plugin_dir}/script.so" ]]; then
            printf "%s" "${plugin_dir}/script.so"
            return 0
        fi
    fi

    for candidate in \
        /usr/lib/x86_64-linux-gnu/plymouth/script.so \
        /usr/lib/aarch64-linux-gnu/plymouth/script.so \
        /usr/lib64/plymouth/script.so \
        /usr/lib/plymouth/script.so \
        /lib/x86_64-linux-gnu/plymouth/script.so \
        /lib64/plymouth/script.so \
        /lib/plymouth/script.so; do
        if [[ -f "${candidate}" ]]; then
            printf "%s" "${candidate}"
            return 0
        fi
    done

    return 1
}

suggest_script_plugin_cmd() {
    local id_all=" ${OS_ID} ${OS_ID_LIKE} "

    if [[ "${id_all}" == *" fedora "* || "${id_all}" == *" rhel "* || "${id_all}" == *" centos "* || "${id_all}" == *" nobara "* ]]; then
        printf "sudo dnf install plymouth-plugin-script"
    elif [[ "${id_all}" == *" suse "* || "${id_all}" == *" opensuse "* ]]; then
        printf "sudo zypper install plymouth-plugin-script"
    elif [[ "${id_all}" == *" debian "* || "${id_all}" == *" ubuntu "* || "${id_all}" == *" zorin "* || "${id_all}" == *" mint "* ]]; then
        printf "sudo apt install plymouth"
    elif [[ "${id_all}" == *" arch "* || "${id_all}" == *" manjaro "* || "${id_all}" == *" endeavouros "* ]]; then
        printf "sudo pacman -S plymouth"
    else
        printf "Install the 'plymouth-plugin-script' (or 'plymouth') package for your distro."
    fi
}

detect_method() {
    local id_all=" ${OS_ID} ${OS_ID_LIKE} "

    if [[ "${id_all}" == *" debian "* || "${id_all}" == *" ubuntu "* || "${id_all}" == *" zorin "* || "${id_all}" == *" mint "* || "${id_all}" == *" pop "* || "${id_all}" == *" elementary "* ]]; then
        if command -v update-alternatives >/dev/null 2>&1 && command -v update-initramfs >/dev/null 2>&1; then
            printf "debian"
            return 0
        fi
    fi

    if command -v plymouth-set-default-theme >/dev/null 2>&1; then
        if [[ "${id_all}" == *" arch "* || "${id_all}" == *" manjaro "* || "${id_all}" == *" endeavouros "* || "${id_all}" == *" cachyos "* || "${id_all}" == *" garuda "* ]]; then
            printf "arch"
            return 0
        fi

        if [[ "${id_all}" == *" fedora "* || "${id_all}" == *" rhel "* || "${id_all}" == *" centos "* || "${id_all}" == *" rocky "* || "${id_all}" == *" alma "* || "${id_all}" == *" suse "* || "${id_all}" == *" opensuse "* || "${id_all}" == *" nobara "* ]]; then
            printf "redhat-suse"
            return 0
        fi

        if command -v mkinitcpio >/dev/null 2>&1; then
            printf "arch"
            return 0
        fi

        if command -v dracut >/dev/null 2>&1; then
            printf "redhat-suse"
            return 0
        fi
    fi

    if command -v update-alternatives >/dev/null 2>&1 && command -v update-initramfs >/dev/null 2>&1; then
        printf "debian"
        return 0
    fi

    printf "generic"
}

get_current_theme() {
    local current=""

    if command -v update-alternatives >/dev/null 2>&1; then
        current="$(update-alternatives --query default.plymouth 2>/dev/null | sed -n 's/^Value: //p' || true)"

        if [[ -n "${current}" ]]; then
            printf "%s" "${current}"
            return 0
        fi
    fi

    if command -v plymouth-set-default-theme >/dev/null 2>&1; then
        current="$(plymouth-set-default-theme 2>/dev/null || true)"

        if [[ -n "${current}" ]]; then
            printf "%s" "${current}"
            return 0
        fi
    fi

    if [[ -r "${PLYMOUTH_CONF}" ]]; then
        current="$(sed -n 's/^[[:space:]]*Theme[[:space:]]*=[[:space:]]*//p' "${PLYMOUTH_CONF}" | head -n 1 || true)"

        if [[ -n "${current}" ]]; then
            printf "%s" "${current}"
            return 0
        fi
    fi

    printf "unknown"
}

get_boot_free_mb() {
    local target="/boot"
    local avail=""

    if [[ ! -d "${target}" ]]; then
        target="/"
    fi

    avail="$(df -B1M --output=avail "${target}" 2>/dev/null | tail -n 1 | tr -d '[:space:]' || true)"

    if [[ ! "${avail}" =~ ^[0-9]+$ ]]; then
        avail="$(df -Pk "${target}" 2>/dev/null | awk 'NR==2 {print int($(NF-2)/1024)}' || true)"
    fi

    if [[ "${avail}" =~ ^[0-9]+$ ]]; then
        printf "%s" "${avail}"
    else
        printf "unknown"
    fi
}

check_splash_param() {
    local has_splash="false"

    if [[ -r /proc/cmdline ]] && grep -qw "splash" /proc/cmdline; then
        has_splash="true"
    elif [[ -r /etc/default/grub ]] && grep -E '^GRUB_CMDLINE_LINUX' /etc/default/grub | grep -qw "splash"; then
        has_splash="true"
    fi

    if [[ "${has_splash}" == "true" ]]; then
        ok "Kernel parameter 'splash' detected."
    else
        warn "Kernel parameter 'splash' was not detected in /proc/cmdline or /etc/default/grub."
        info "Plymouth only shows during boot when 'splash' is enabled in your bootloader."
        info "We did NOT modify your bootloader automatically."
    fi
}

check_arch_mkinitcpio_hook() {
    if [[ -r /etc/mkinitcpio.conf ]]; then
        if grep -E '^HOOKS=' /etc/mkinitcpio.conf | grep -qw "plymouth"; then
            ok "'plymouth' hook found in /etc/mkinitcpio.conf."
        else
            warn "'plymouth' hook is missing from HOOKS= in /etc/mkinitcpio.conf."
            info "Add 'plymouth' after 'udev' (or 'systemd') in /etc/mkinitcpio.conf, then run: sudo mkinitcpio -P"
        fi
    fi
}

rebuild_initramfs_generic() {
    if command -v update-initramfs >/dev/null 2>&1; then
        update-initramfs -u
    elif command -v dracut >/dev/null 2>&1; then
        dracut --regenerate-all --force
    elif command -v mkinitcpio >/dev/null 2>&1; then
        check_arch_mkinitcpio_hook
        mkinitcpio -P
    elif command -v booster >/dev/null 2>&1; then
        booster build
    elif command -v xbps-reconfigure >/dev/null 2>&1; then
        xbps-reconfigure -fa
    elif command -v clr-boot-manager >/dev/null 2>&1; then
        clr-boot-manager update
    else
        warn "Could not auto-detect an initramfs generator."
        info "Please rebuild your initramfs manually so the new Plymouth theme is included."
    fi
}

update_plymouth_conf() {
    local target_theme="$1"
    mkdir -p "$(dirname "${PLYMOUTH_CONF}")"

    if [[ -f "${PLYMOUTH_CONF}" && ! -f "${BACKUP_DIR}/plymouthd.conf.bak" ]]; then
        mkdir -p "${BACKUP_DIR}"
        cp "${PLYMOUTH_CONF}" "${BACKUP_DIR}/plymouthd.conf.bak"
    fi

    if [[ -f "${PLYMOUTH_CONF}" ]]; then
        if grep -qE '^[[:space:]]*Theme[[:space:]]*=' "${PLYMOUTH_CONF}"; then
            sed -i -E "s|^[[:space:]]*Theme[[:space:]]*=.*|Theme=${target_theme}|" "${PLYMOUTH_CONF}"
        elif grep -q '^\[Daemon\]' "${PLYMOUTH_CONF}"; then
            sed -i "/^\[Daemon\]/a Theme=${target_theme}" "${PLYMOUTH_CONF}"
        else
            printf "\n[Daemon]\nTheme=%s\n" "${target_theme}" >> "${PLYMOUTH_CONF}"
        fi
    else
        printf "[Daemon]\nTheme=%s\n" "${target_theme}" > "${PLYMOUTH_CONF}"
    fi
}

ensure_x11_display() {
    if [[ -n "${DISPLAY:-}" && -n "${XAUTHORITY:-}" ]]; then
        return 0
    fi

    if [[ -z "${SUDO_USER:-}" || "${SUDO_USER}" == "root" ]]; then
        return 0
    fi

    local sudo_uid=""
    sudo_uid="$(id -u "${SUDO_USER}" 2>/dev/null || true)"

    if [[ -n "${sudo_uid}" && -d "/run/user/${sudo_uid}" ]]; then
        local user_env=""
        user_env="$(su -s /bin/sh "${SUDO_USER}" -c "XDG_RUNTIME_DIR=/run/user/${sudo_uid} systemctl --user show-environment" 2>/dev/null || true)"

        if [[ -z "${DISPLAY:-}" && -n "${user_env}" ]]; then
            local found_display=""
            found_display="$(printf "%s\n" "${user_env}" | sed -n 's/^DISPLAY=//p' | head -n 1)"

            if [[ -n "${found_display}" ]]; then
                export DISPLAY="${found_display}"
            fi
        fi

        if [[ -z "${XAUTHORITY:-}" && -n "${user_env}" ]]; then
            local found_xauth=""
            found_xauth="$(printf "%s\n" "${user_env}" | sed -n 's/^XAUTHORITY=//p' | head -n 1)"

            if [[ -n "${found_xauth}" && -r "${found_xauth}" ]]; then
                export XAUTHORITY="${found_xauth}"
            fi
        fi

        if [[ -z "${XAUTHORITY:-}" ]]; then
            local candidate_auth=""
            candidate_auth="$(find "/run/user/${sudo_uid}" -maxdepth 1 \( -name ".mutter-Xwaylandauth.*" -o -name "xauth_*" \) -type f 2>/dev/null | head -n 1 || true)"

            if [[ -n "${candidate_auth}" ]]; then
                export XAUTHORITY="${candidate_auth}"
            fi
        fi
    fi

    if [[ -z "${XAUTHORITY:-}" ]]; then
        local sudo_home=""
        sudo_home="$(getent passwd "${SUDO_USER}" 2>/dev/null | cut -d: -f6 || true)"

        if [[ -n "${sudo_home}" && -r "${sudo_home}/.Xauthority" ]]; then
            export XAUTHORITY="${sudo_home}/.Xauthority"
        fi
    fi

    if [[ -z "${DISPLAY:-}" ]]; then
        if [[ -S /tmp/.X11-unix/X0 ]]; then
            export DISPLAY=":0"
        elif [[ -S /tmp/.X11-unix/X1 ]]; then
            export DISPLAY=":1"
        fi
    fi
}

find_x11_renderer() {
    local plugin_dir=""

    if command -v plymouth >/dev/null 2>&1; then
        plugin_dir="$(plymouth --get-splash-plugin-path 2>/dev/null || true)"
        plugin_dir="${plugin_dir%/}"

        if [[ -n "${plugin_dir}" && -f "${plugin_dir}/renderers/x11.so" ]]; then
            printf "%s" "${plugin_dir}/renderers/x11.so"
            return 0
        fi
    fi

    if command -v dpkg >/dev/null 2>&1 && dpkg -s plymouth-x11 >/dev/null 2>&1; then
        printf "plymouth-x11"
        return 0
    fi

    local found=""
    found="$(find /usr/lib* /lib* -name "x11.so" -path "*plymouth*" 2>/dev/null | head -n 1 || true)"

    if [[ -n "${found}" ]]; then
        printf "%s" "${found}"
        return 0
    fi

    return 1
}

run_preview() {
    local seconds="$1"
    local debug_log=""
    local script_file="${THEME_DEST_DIR}/${THEME_NAME}.script"
    local script_backup=""

    cleanup_preview() {
        plymouth --quit >/dev/null 2>&1 || true

        if [[ -n "${script_backup}" && -f "${script_backup}" ]]; then
            cp -f "${script_backup}" "${script_file}"
            rm -f "${script_backup}"
            script_backup=""
        fi

        if [[ -n "${debug_log}" && -f "${debug_log}" ]]; then
            rm -f "${debug_log}"
            debug_log=""
        fi
    }

    step "Preview" "Running Plymouth splash preview (${seconds}s, mode=${PREVIEW_MODE})"

    if [[ "${DRY_RUN}" == "true" ]]; then
        if [[ "${EXPLICIT_SPEED}" == "true" ]]; then
            info "[dry-run] Would temporarily apply SPEED_MODE=\"${SPEED_MODE}\" to ${script_file} and restore afterwards"
        fi

        if [[ "${EXPLICIT_VARIANT}" == "true" ]]; then
            info "[dry-run] Would temporarily apply SHOW_LICENSE=${SHOW_LICENSE} to ${script_file} and restore afterwards"
        fi

        info "[dry-run] Would run plymouthd --mode=${PREVIEW_MODE} --no-boot-log and plymouth --show-splash for ${seconds}s"
        return 0
    fi

    if ! find_x11_renderer >/dev/null 2>&1; then
        warn "plymouth-x11 renderer not found; graphical window preview may not display."
        info "Install 'plymouth-x11' (Debian/Ubuntu/Zorin) or 'plymouth-x11-renderer' (Arch/Fedora) to preview in a window."
        return 1
    fi

    ensure_x11_display

    if [[ -z "${DISPLAY:-}" ]]; then
        warn "Could not detect DISPLAY for X11/XWayland preview."
        info "Try running: sudo DISPLAY=\$DISPLAY XAUTHORITY=\$XAUTHORITY ./install.sh --preview ${seconds}"
        return 1
    fi

    info "Using DISPLAY=${DISPLAY}${XAUTHORITY:+ (XAUTHORITY=${XAUTHORITY})}"

    plymouth --quit >/dev/null 2>&1 || true
    debug_log="$(mktemp /tmp/ps1-plymouth-preview.XXXXXX.log)"
    trap 'cleanup_preview' EXIT INT TERM

    if [[ "${EXPLICIT_SPEED}" == "true" || "${EXPLICIT_VARIANT}" == "true" ]]; then
        script_backup="$(mktemp)"
        cp -f "${script_file}" "${script_backup}"

        if [[ "${EXPLICIT_SPEED}" == "true" ]]; then
            sed -i -E "s|^SPEED_MODE[[:space:]]*=.*|SPEED_MODE = \"${SPEED_MODE}\";|" "${script_file}"
        fi

        if [[ "${EXPLICIT_VARIANT}" == "true" ]]; then
            sed -i -E "s|^SHOW_LICENSE[[:space:]]*=.*|SHOW_LICENSE = ${SHOW_LICENSE};|" "${script_file}"
        fi

        info "Temporarily applying preview overrides (will restore automatically after preview)."
    fi

    if ! plymouthd --mode="${PREVIEW_MODE}" --no-boot-log --debug --debug-file="${debug_log}"; then
        err "Failed to start plymouthd."

        if [[ -s "${debug_log}" ]]; then
            tail -n 20 "${debug_log}" >&2
        fi

        cleanup_preview
        trap - EXIT INT TERM
        return 1
    fi

    local ready="false"
    local attempt=0

    while [[ ${attempt} -lt 20 ]]; do
        if plymouth --ping >/dev/null 2>&1; then
            ready="true"
            break
        fi
        sleep 0.1
        attempt=$((attempt + 1))
    done

    if [[ "${ready}" != "true" ]]; then
        err "plymouthd did not stay running or accept connections."

        if [[ -s "${debug_log}" ]]; then
            tail -n 20 "${debug_log}" >&2
        fi

        cleanup_preview
        trap - EXIT INT TERM
        return 1
    fi

    if ! plymouth --show-splash; then
        err "plymouth --show-splash failed."

        if [[ -s "${debug_log}" ]]; then
            tail -n 20 "${debug_log}" >&2
        fi

        cleanup_preview
        trap - EXIT INT TERM
        return 1
    fi

    local i=0

    while [[ ${i} -lt ${seconds} ]]; do
        sleep 1

        if [[ "${PREVIEW_MODE}" == "boot" ]]; then
            plymouth --update="preview-${i}" >/dev/null 2>&1 || true
        fi

        i=$((i + 1))
    done

    cleanup_preview
    trap - EXIT INT TERM
    ok "Preview finished."

    if [[ "${EXPLICIT_SPEED}" == "true" || "${EXPLICIT_VARIANT}" == "true" ]]; then
        local apply_cmd="sudo ./install.sh"

        if [[ "${EXPLICIT_SPEED}" == "true" ]]; then
            apply_cmd="${apply_cmd} --speed ${SPEED_MODE}"
        fi

        if [[ "${EXPLICIT_VARIANT}" == "true" ]]; then
            apply_cmd="${apply_cmd} --variant ${VARIANT}"
        fi

        info "Preview only — no permanent changes were made. To apply permanently, run:"
        info "${apply_cmd}"
    fi
}

do_uninstall() {
    step "1/3" "Removing installed theme files"

    if [[ -d "${THEME_DEST_DIR}" ]]; then
        if [[ "${DRY_RUN}" == "true" ]]; then
            info "[dry-run] Would remove ${THEME_DEST_DIR}"
        else
            rm -rf "${THEME_DEST_DIR}"
            ok "Removed ${THEME_DEST_DIR}"
        fi
    else
        info "${THEME_DEST_DIR} is not installed."
    fi

    step "2/3" "Restoring previous Plymouth theme"
    local prev_theme=""

    if [[ -r "${PREV_THEME_FILE}" ]]; then
        prev_theme="$(tr -d '[:space:]' < "${PREV_THEME_FILE}")"
    fi

    if [[ "${METHOD}" == "debian" ]]; then
        if [[ "${DRY_RUN}" == "true" ]]; then
            info "[dry-run] Would remove ps1 from update-alternatives"
            if [[ -n "${prev_theme}" && "${prev_theme}" == /* ]]; then
                info "[dry-run] Would restore: update-alternatives --set default.plymouth ${prev_theme}"
            else
                info "[dry-run] Would run: update-alternatives --auto default.plymouth"
            fi
        else
            update-alternatives --remove default.plymouth "${THEME_DEST_DIR}/${THEME_NAME}.plymouth" >/dev/null 2>&1 || true

            if [[ -n "${prev_theme}" && -f "${prev_theme}" ]]; then
                update-alternatives --set default.plymouth "${prev_theme}"
                ok "Restored previous theme: ${prev_theme}"
            else
                update-alternatives --auto default.plymouth >/dev/null 2>&1 || true
                ok "Restored automatic default Plymouth theme."
            fi

            step "3/3" "Rebuilding initramfs"
            update-initramfs -u
            ok "initramfs updated."
        fi
    elif [[ "${METHOD}" == "redhat-suse" ]]; then
        if [[ "${DRY_RUN}" == "true" ]]; then
            info "[dry-run] Would restore previous theme via plymouth-set-default-theme and rebuild initramfs"
        else
            if [[ -n "${prev_theme}" ]]; then
                plymouth-set-default-theme -R "${prev_theme}" || {
                    plymouth-set-default-theme "${prev_theme}"
                    dracut --regenerate-all --force
                }
                ok "Restored previous theme: ${prev_theme}"
            else
                plymouth-set-default-theme -R details || true
                ok "Restored fallback theme 'details'."
            fi

            step "3/3" "Finished"
            ok "initramfs updated."
        fi
    elif [[ "${METHOD}" == "arch" ]]; then
        if [[ "${DRY_RUN}" == "true" ]]; then
            info "[dry-run] Would restore previous theme via plymouth-set-default-theme and rebuild initramfs"
        else
            if [[ -n "${prev_theme}" ]]; then
                plymouth-set-default-theme "${prev_theme}"
                ok "Restored previous theme: ${prev_theme}"
            else
                plymouth-set-default-theme spinner || true
                ok "Restored fallback theme 'spinner'."
            fi

            step "3/3" "Rebuilding initramfs"
            rebuild_initramfs_generic
            ok "initramfs updated."
        fi
    else
        if [[ "${DRY_RUN}" == "true" ]]; then
            info "[dry-run] Would restore ${PLYMOUTH_CONF} and rebuild initramfs"
        else
            if [[ -f "${BACKUP_DIR}/plymouthd.conf.bak" ]]; then
                cp "${BACKUP_DIR}/plymouthd.conf.bak" "${PLYMOUTH_CONF}"
                ok "Restored ${PLYMOUTH_CONF}"
            elif [[ -n "${prev_theme}" ]]; then
                update_plymouth_conf "${prev_theme}"
                ok "Set Theme=${prev_theme} in ${PLYMOUTH_CONF}"
            fi

            step "3/3" "Rebuilding initramfs"
            rebuild_initramfs_generic
            ok "initramfs updated."
        fi
    fi

    if [[ "${DRY_RUN}" == "true" ]]; then
        printf "\n  ${CYAN}Dry run complete. No system files were modified.${RESET}\n\n"
    else
        printf "\n  ${GREEN}✓ Uninstall complete.${RESET}\n\n"
    fi
}

main() {
    print_banner
    detect_os
    METHOD="$(detect_method)"
    CURRENT_THEME="$(get_current_theme)"

    if [[ "${DRY_RUN}" != "true" && "${EUID}" -ne 0 ]]; then
        err "Root privileges required. Run with: sudo ./install.sh"
        exit 1
    fi

    if [[ "${UNINSTALL}" == "true" ]]; then
        kv "OS" "${OS_NAME}"
        kv "Method" "${METHOD}"
        kv "Active theme" "${CURRENT_THEME}"
        do_uninstall
        exit 0
    fi

    if [[ -n "${PREVIEW_SECONDS}" ]]; then
        kv "OS" "${OS_NAME}"
        kv "Active theme" "${CURRENT_THEME}"

        if [[ "${EXPLICIT_SPEED}" == "true" ]]; then
            kv "Preview speed" "${SPEED_MODE}"
        fi

        if [[ "${EXPLICIT_VARIANT}" == "true" ]]; then
            kv "Preview variant" "${VARIANT}"
        fi

        if [[ "${DRY_RUN}" != "true" ]]; then
            if [[ ! -f "${THEME_DEST_DIR}/${THEME_NAME}.plymouth" || ( "${CURRENT_THEME}" != *"/${THEME_NAME}.plymouth" && "${CURRENT_THEME}" != "${THEME_NAME}" ) ]]; then
                err "Theme '${THEME_NAME}' is not currently installed/active. Install it first with: sudo ./install.sh"
                exit 1
            fi
        fi

        run_preview "${PREVIEW_SECONDS}"

        if [[ "${DRY_RUN}" == "true" ]]; then
            printf "\n  ${CYAN}Dry run complete. No system files were modified.${RESET}\n\n"
        fi

        exit 0
    fi

    step "1/4" "Preflight checks"
    kv "OS" "${OS_NAME}"
    kv "Method" "${METHOD}"
    kv "Speed preset" "${SPEED_MODE}"
    kv "Text variant" "${VARIANT}"
    kv "Active theme" "${CURRENT_THEME}"

    if [[ ! -d "${THEME_SRC_DIR}" || ! -f "${THEME_SRC_DIR}/${THEME_NAME}.plymouth" || ! -f "${THEME_SRC_DIR}/${THEME_NAME}.script" ]]; then
        err "Theme files missing in ${THEME_SRC_DIR}."
        exit 1
    fi

    if ! command -v plymouth >/dev/null 2>&1; then
        err "Plymouth is not installed on this system."
        info "Install Plymouth first, then re-run this script."
        exit 1
    fi

    SCRIPT_PLUGIN="$(find_script_plugin || true)"

    if [[ -n "${SCRIPT_PLUGIN}" ]]; then
        ok "Found Plymouth script plugin: ${SCRIPT_PLUGIN}"
    else
        err "Plymouth 'script.so' plugin not found."
        info "Install it with: $(suggest_script_plugin_cmd)"
        exit 1
    fi

    BOOT_FREE_MB="$(get_boot_free_mb)"

    if [[ "${BOOT_FREE_MB}" =~ ^[0-9]+$ ]]; then
        if [[ "${BOOT_FREE_MB}" -lt "${MIN_BOOT_FREE_MB}" ]]; then
            err "Insufficient free space in /boot (${BOOT_FREE_MB} MB available, need >= ${MIN_BOOT_FREE_MB} MB)."
            exit 1
        fi
        ok "Free space check passed (${BOOT_FREE_MB} MB available)."
    else
        warn "Could not determine free space on /boot; continuing."
    fi
    check_splash_param

    step "2/4" "Installing theme files"

    if [[ "${DRY_RUN}" == "true" ]]; then
        info "[dry-run] Would back up active theme (${CURRENT_THEME}) to ${PREV_THEME_FILE}"
        info "[dry-run] Would copy ${THEME_SRC_DIR}/ -> ${THEME_DEST_DIR}/"
        info "[dry-run] Would set SPEED_MODE = \"${SPEED_MODE}\" and SHOW_LICENSE = ${SHOW_LICENSE}"
    else
        mkdir -p "${BACKUP_DIR}"

        if [[ "${CURRENT_THEME}" != "unknown" && "${CURRENT_THEME}" != *"/${THEME_NAME}.plymouth" && "${CURRENT_THEME}" != "${THEME_NAME}" ]]; then
            printf "%s\n" "${CURRENT_THEME}" > "${PREV_THEME_FILE}"
            ok "Saved previous theme backup: ${CURRENT_THEME}"
        else
            info "Keeping existing backup (active theme is already ${THEME_NAME} or unknown)."
        fi

        rm -rf "${THEME_DEST_DIR}"
        mkdir -p "${THEME_DEST_DIR}"
        cp -a "${THEME_SRC_DIR}/." "${THEME_DEST_DIR}/"
        chmod -R a+rX "${THEME_DEST_DIR}"

        sed -i -E "s|^SPEED_MODE[[:space:]]*=.*|SPEED_MODE = \"${SPEED_MODE}\";|" "${THEME_DEST_DIR}/${THEME_NAME}.script"
        sed -i -E "s|^SHOW_LICENSE[[:space:]]*=.*|SHOW_LICENSE = ${SHOW_LICENSE};|" "${THEME_DEST_DIR}/${THEME_NAME}.script"

        ok "Installed to ${THEME_DEST_DIR} (speed=${SPEED_MODE}, variant=${VARIANT})"
    fi

    step "3/4" "Activating theme and rebuilding initramfs"

    if [[ "${METHOD}" == "debian" ]]; then
        if [[ "${DRY_RUN}" == "true" ]]; then
            info "[dry-run] Would run: update-alternatives --install /usr/share/plymouth/themes/default.plymouth default.plymouth ${THEME_DEST_DIR}/${THEME_NAME}.plymouth 100"
            info "[dry-run] Would run: update-alternatives --set default.plymouth ${THEME_DEST_DIR}/${THEME_NAME}.plymouth"
            info "[dry-run] Would run: update-initramfs -u"
        else
            update-alternatives --install \
                /usr/share/plymouth/themes/default.plymouth \
                default.plymouth \
                "${THEME_DEST_DIR}/${THEME_NAME}.plymouth" \
                100

            update-alternatives --set default.plymouth "${THEME_DEST_DIR}/${THEME_NAME}.plymouth"
            ok "Registered and selected '${THEME_NAME}' via update-alternatives."

            update-initramfs -u
            ok "initramfs rebuilt via update-initramfs."
        fi
    elif [[ "${METHOD}" == "redhat-suse" ]]; then
        if [[ "${DRY_RUN}" == "true" ]]; then
            info "[dry-run] Would run: plymouth-set-default-theme -R ${THEME_NAME}"
        else
            if ! plymouth-set-default-theme -R "${THEME_NAME}"; then
                plymouth-set-default-theme "${THEME_NAME}"
                dracut --regenerate-all --force
            fi
            ok "Activated '${THEME_NAME}' and rebuilt initramfs."
        fi
    elif [[ "${METHOD}" == "arch" ]]; then
        if [[ "${DRY_RUN}" == "true" ]]; then
            info "[dry-run] Would run: plymouth-set-default-theme ${THEME_NAME}"
            info "[dry-run] Would check /etc/mkinitcpio.conf and rebuild initramfs"
        else
            plymouth-set-default-theme "${THEME_NAME}"
            ok "Activated '${THEME_NAME}' via plymouth-set-default-theme."
            rebuild_initramfs_generic
            ok "initramfs rebuilt."
        fi
    else
        if [[ "${DRY_RUN}" == "true" ]]; then
            info "[dry-run] Would set Theme=${THEME_NAME} in ${PLYMOUTH_CONF}"
            info "[dry-run] Would rebuild initramfs using detected tool"
        else
            update_plymouth_conf "${THEME_NAME}"
            ok "Updated ${PLYMOUTH_CONF} with Theme=${THEME_NAME}."
            rebuild_initramfs_generic
        fi
    fi

    step "4/4" "Done"

    if [[ "${DRY_RUN}" == "true" ]]; then
        printf "\n  ${CYAN}Dry run complete. No system files were modified.${RESET}\n\n"
    else
        printf "\n  ${GREEN}✓ PlayStation 1 Plymouth theme is installed and ready for next boot!${RESET}\n"
        info "Uninstall anytime with: sudo ./install.sh --uninstall"
        printf "\n"
    fi
}

main
