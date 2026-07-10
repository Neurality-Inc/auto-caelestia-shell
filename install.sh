#!/usr/bin/env bash
#
# install.sh — Caelestia Shell bootstrap for a no-desktop-environment EndeavourOS install
#
# What this does:
#   1. Sanity checks (Arch-based, not root, has sudo)
#   2. Enables parallel package downloads in pacman.conf
#   3. Installs yay (AUR helper) if missing
#   4. Installs Hyprland + all caelestia-shell runtime/build dependencies (pacman, one
#      transaction so pacman's ParallelDownloads fetches them concurrently)
#   5. Installs AUR-only pieces (quickshell-git, caelestia-cli, fonts, brave-bin) in one
#      yay transaction, while the caelestia-shell source is git-cloned in the background
#      at the same time (genuine parallel download of independent things)
#   6. Builds + installs caelestia-shell via cmake/ninja (per upstream manual-install docs)
#   7. Sets up zram-generator + sysctl tuning for 2GB RAM systems
#   8. Installs Brave (brave-bin, AUR — Brave has no official Arch repo)
#   9. Drops a minimal Hyprland config that autostarts caelestia + prints next steps
#
# Usage:
#   git clone <this-repo-url> caelestia-setup
#   cd caelestia-setup
#   chmod +x install.sh
#   ./install.sh
#
set -euo pipefail

# ---------------------------------------------------------------------------
# Pretty output helpers
# ---------------------------------------------------------------------------
C_RESET='\033[0m'; C_BOLD='\033[1m'; C_GREEN='\033[1;32m'; C_YELLOW='\033[1;33m'; C_RED='\033[1;31m'; C_BLUE='\033[1;34m'

info()  { echo -e "${C_BLUE}[*]${C_RESET} $*"; }
ok()    { echo -e "${C_GREEN}[ok]${C_RESET} $*"; }
warn()  { echo -e "${C_YELLOW}[!]${C_RESET} $*"; }
err()   { echo -e "${C_RED}[x]${C_RESET} $*" >&2; }

confirm() {
    local prompt="$1"
    local reply
    while true; do
        read -r -p "$(echo -e "${C_BOLD}${prompt}${C_RESET} [y/n]: ")" reply
        case "$reply" in
            [Yy]|[Yy][Ee][Ss]) return 0 ;;
            [Nn]|[Nn][Oo])     return 1 ;;
            *) echo "Please answer y or n." ;;
        esac
    done
}

# ---------------------------------------------------------------------------
# Sanity checks
# ---------------------------------------------------------------------------
if [[ $EUID -eq 0 ]]; then
    err "Do not run this script as root. Run it as your normal user; it will call sudo when needed."
    exit 1
fi

if ! command -v pacman >/dev/null 2>&1; then
    err "pacman not found. This script only supports Arch-based systems (EndeavourOS)."
    exit 1
fi

if [[ -r /etc/os-release ]] && grep -qi endeavouros /etc/os-release; then
    ok "EndeavourOS detected."
else
    warn "This doesn't look like EndeavourOS, but it's Arch-based so we'll continue anyway."
fi

if [[ -n "${XDG_CURRENT_DESKTOP:-}" || -n "${DESKTOP_SESSION:-}" ]]; then
    warn "A desktop session environment variable is set (${XDG_CURRENT_DESKTOP:-${DESKTOP_SESSION:-unknown}})."
    warn "This script targets a bare/no-DE install. Proceed only if you know what you're doing."
fi

TOTAL_RAM_KB=$(awk '/MemTotal/ {print $2}' /proc/meminfo)
TOTAL_RAM_MB=$(( TOTAL_RAM_KB / 1024 ))
info "Detected total RAM: ${TOTAL_RAM_MB}MiB"

# ---------------------------------------------------------------------------
# Summary + single approval gate
# ---------------------------------------------------------------------------
cat <<EOF

${C_BOLD}This script will:${C_RESET}
  1. Enable parallel downloads in /etc/pacman.conf
  2. Run a full system update (pacman -Syu)
  3. Install yay (AUR helper) if not already present
  4. Install Hyprland + all caelestia-shell dependencies (official repos)
  5. Install AUR packages: quickshell-git, caelestia-cli, nerd/material fonts, brave-bin
  6. Build and install caelestia-shell from source (cmake/ninja)
  7. Configure zram (compressed RAM swap) tuned for low-RAM (2GB) systems
  8. Install the Brave browser
  9. Write a minimal ~/.config/hypr/hyprland.conf that autostarts caelestia (only if you
     don't already have one)
 10. Configure SDDM to auto-login straight into Hyprland on every boot (no manual
     session selection needed)
 11. Offer to reboot immediately once everything is done

This requires sudo privileges and an internet connection.
EOF

if ! confirm "Proceed with installation?"; then
    warn "Aborted by user."
    exit 0
fi

# ---------------------------------------------------------------------------
# 1. Parallel downloads in pacman.conf
# ---------------------------------------------------------------------------
info "Enabling parallel downloads in pacman.conf..."
if grep -qE '^#?ParallelDownloads' /etc/pacman.conf; then
    sudo sed -i -E 's/^#?ParallelDownloads.*/ParallelDownloads = 10/' /etc/pacman.conf
else
    echo "ParallelDownloads = 10" | sudo tee -a /etc/pacman.conf >/dev/null
fi
# Make sure color + ILoveCandy don't break anything if absent; harmless either way.
ok "ParallelDownloads = 10 set."

# ---------------------------------------------------------------------------
# 2. Full system update
# ---------------------------------------------------------------------------
info "Updating system (pacman -Syu)..."
sudo pacman -Syu --noconfirm
ok "System updated."

# ---------------------------------------------------------------------------
# 3. Install yay if missing
# ---------------------------------------------------------------------------
if ! command -v yay >/dev/null 2>&1; then
    info "yay not found, building it from AUR..."
    sudo pacman -S --needed --noconfirm base-devel git
    tmp_yay_dir=$(mktemp -d)
    git clone --depth=1 https://aur.archlinux.org/yay-bin.git "$tmp_yay_dir/yay-bin"
    (cd "$tmp_yay_dir/yay-bin" && makepkg -si --noconfirm)
    rm -rf "$tmp_yay_dir"
    ok "yay installed."
else
    ok "yay already installed."
fi

# ---------------------------------------------------------------------------
# 4. Official repo packages: Hyprland + caelestia-shell runtime/build deps
#    (single pacman transaction -> ParallelDownloads fetches these concurrently)
# ---------------------------------------------------------------------------
PACMAN_PKGS=(
    hyprland
    xdg-desktop-portal-hyprland
    qt6-base
    qt6-declarative
    ddcutil
    brightnessctl
    networkmanager
    lm-sensors
    fish
    aubio
    pipewire
    wireplumber
    swappy
    libqalculate
    bash
    cmake
    ninja
    git
    base-devel
    cava
    foot
    thunar
    pavucontrol
    mpv
    polkit-kde-agent
    sddm
    zram-generator
    ttf-cascadia-code-nerd
    ttf-jetbrains-mono-nerd
)

# caelestia-shell's source-build step below starts in the background right now,
# in parallel with this pacman transaction and the yay transaction after it.
info "Cloning caelestia-shell source in the background while packages install..."
CAELESTIA_SRC="$HOME/.config/quickshell/caelestia"
mkdir -p "$HOME/.config/quickshell"
(
    if [[ -d "$CAELESTIA_SRC/.git" ]]; then
        git -C "$CAELESTIA_SRC" pull --ff-only
    else
        rm -rf "$CAELESTIA_SRC"
        git clone https://github.com/caelestia-dots/shell.git "$CAELESTIA_SRC"
    fi
) &
CLONE_PID=$!

info "Installing Hyprland + caelestia-shell dependencies via pacman..."
sudo pacman -S --needed --noconfirm "${PACMAN_PKGS[@]}"
ok "Official repo dependencies installed."

# ---------------------------------------------------------------------------
# 5. AUR packages (quickshell git build required by caelestia, caelestia-cli,
#    fonts not in official repos, and Brave)
# ---------------------------------------------------------------------------
AUR_PKGS=(
    quickshell-git
    caelestia-cli
    ttf-material-symbols-variable-git
    brave-bin
)

info "Installing AUR packages via yay: ${AUR_PKGS[*]}"
info "(yay resolves + downloads these concurrently where dependencies allow)"
yay -S --needed --noconfirm "${AUR_PKGS[@]}"
ok "AUR packages installed."

# Make sure the background clone of caelestia-shell finished before we build it
wait "$CLONE_PID"
ok "caelestia-shell source ready at $CAELESTIA_SRC"

# ---------------------------------------------------------------------------
# 6. Build + install caelestia-shell
# ---------------------------------------------------------------------------
info "Building caelestia-shell (cmake + ninja)..."
(
    cd "$CAELESTIA_SRC"
    cmake -B build -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/
    cmake --build build
    sudo cmake --install build
    sudo chown -R "$USER" "$CAELESTIA_SRC"
)
ok "caelestia-shell built and installed."

mkdir -p "$HOME/Pictures/Wallpapers"
mkdir -p "$HOME/.config/caelestia"
if [[ ! -f "$HOME/.config/caelestia/shell.json" ]]; then
    cat > "$HOME/.config/caelestia/shell.json" <<'JSON'
{
    "enabled": true
}
JSON
    ok "Wrote a minimal ~/.config/caelestia/shell.json (defaults will be used for everything else)."
fi

# ---------------------------------------------------------------------------
# 7. zram setup, tuned for 2GB RAM
# ---------------------------------------------------------------------------
info "Configuring zram for low-RAM (2GB) systems..."

# On a 2GB box we want zram roughly equal to (or a bit more than) physical RAM,
# since compression typically yields 2:1-3:1, giving effective extra headroom
# without the latency hit of disk swap.
sudo tee /etc/systemd/zram-generator.conf >/dev/null <<'EOF'
[zram0]
zram-size = min(ram * 1.5, 4096)
compression-algorithm = zstd
swap-priority = 100
EOF
ok "Wrote /etc/systemd/zram-generator.conf"

info "Applying recommended sysctl values for zram-backed swap..."
sudo tee /etc/sysctl.d/99-zram-tuning.conf >/dev/null <<'EOF'
vm.swappiness = 180
vm.watermark_boost_factor = 0
vm.watermark_scale_factor = 125
vm.page-cluster = 0
EOF
sudo sysctl --system >/dev/null
ok "sysctl tuning applied."

# zswap fights with zram; disable it via kernel param if using GRUB.
if [[ -f /etc/default/grub ]] && ! grep -q 'zswap.enabled=0' /etc/default/grub; then
    if confirm "Disable zswap via GRUB kernel parameter (recommended alongside zram)?"; then
        sudo cp /etc/default/grub /etc/default/grub.bak."$(date +%s)"
        sudo sed -i -E 's/(GRUB_CMDLINE_LINUX_DEFAULT=")([^"]*)"/\1\2 zswap.enabled=0"/' /etc/default/grub
        if command -v grub-mkconfig >/dev/null 2>&1; then
            sudo grub-mkconfig -o /boot/grub/grub.cfg
            ok "GRUB updated; zswap will be disabled after reboot. Backup saved as grub.bak.*"
        else
            warn "grub-mkconfig not found; edit/regenerate your bootloader config manually to apply zswap.enabled=0."
        fi
    fi
else
    info "zswap kernel param already set or GRUB not in use; skipping."
fi

sudo systemctl daemon-reload
sudo systemctl start systemd-zram-setup@zram0.service || warn "zram0 will start on next boot."
ok "zram configured (device will be fully active after reboot)."

# ---------------------------------------------------------------------------
# 8. Enable core services for a no-DE setup
# ---------------------------------------------------------------------------
info "Enabling NetworkManager, bluetooth (if present) and sddm..."
sudo systemctl enable NetworkManager.service
if pacman -Qi bluez >/dev/null 2>&1; then
    sudo systemctl enable bluetooth.service
fi
sudo systemctl enable sddm.service
ok "Services enabled."

# ---------------------------------------------------------------------------
# 8b. Auto-login straight into Hyprland (no manual session pick each boot)
# ---------------------------------------------------------------------------
info "Configuring SDDM to auto-login into Hyprland..."

HYPR_SESSION_NAME="hyprland"
if [[ -f /usr/share/wayland-sessions/hyprland.desktop ]]; then
    HYPR_SESSION_NAME="hyprland"
elif ls /usr/share/wayland-sessions/*.desktop >/dev/null 2>&1; then
    # fall back to whatever hypr-ish session file actually exists
    HYPR_SESSION_NAME=$(basename "$(ls /usr/share/wayland-sessions/*hyprland*.desktop 2>/dev/null | head -n1)" .desktop)
    HYPR_SESSION_NAME=${HYPR_SESSION_NAME:-hyprland}
fi

sudo mkdir -p /etc/sddm.conf.d
sudo tee /etc/sddm.conf.d/autologin.conf >/dev/null <<EOF
[General]
DisplayServer=wayland

[Autologin]
User=${USER}
Session=${HYPR_SESSION_NAME}
Relogin=false
EOF
ok "SDDM will auto-login '${USER}' into '${HYPR_SESSION_NAME}' on every boot."
info "(To disable auto-login later, delete /etc/sddm.conf.d/autologin.conf)"

# ---------------------------------------------------------------------------
# 9. Minimal Hyprland config that autostarts caelestia
# ---------------------------------------------------------------------------
HYPR_DIR="$HOME/.config/hypr"
mkdir -p "$HYPR_DIR"
if [[ ! -f "$HYPR_DIR/hyprland.conf" ]]; then
    info "No existing hyprland.conf found, writing a minimal one..."
    cat > "$HYPR_DIR/hyprland.conf" <<'EOF'
# Minimal Hyprland config generated by caelestia install.sh
monitor=,preferred,auto,auto

exec-once = dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP HYPRLAND_INSTANCE_SIGNATURE
exec-once = /usr/lib/polkit-kde-authentication-agent-1
exec-once = qs -c caelestia

input {
    kb_layout = us
    follow_mouse = 1
}

general {
    gaps_in = 4
    gaps_out = 8
    border_size = 2
}

$mainMod = SUPER
bind = $mainMod, Return, exec, foot
bind = $mainMod, Q, killactive,
bind = $mainMod, E, exec, thunar
bind = $mainMod, V, togglefloating,
bind = $mainMod, 1, workspace, 1
bind = $mainMod, 2, workspace, 2
bind = $mainMod, 3, workspace, 3
bind = $mainMod SHIFT, 1, movetoworkspace, 1
bind = $mainMod SHIFT, 2, movetoworkspace, 2
bind = $mainMod SHIFT, 3, movetoworkspace, 3
EOF
    ok "Wrote $HYPR_DIR/hyprland.conf"
else
    warn "Existing hyprland.conf found — leaving it untouched. Make sure it has:"
    warn '  exec-once = qs -c caelestia'
fi

echo
ok "Installation complete."
cat <<EOF

${C_BOLD}What happens on next boot:${C_RESET}
  - SDDM starts, auto-logs in as '${USER}', and launches Hyprland automatically —
    no manual session selection needed.
  - caelestia-shell autostarts inside Hyprland (exec-once = qs -c caelestia).

${C_BOLD}After it's up:${C_RESET}
  - Drop a wallpaper into ~/Pictures/Wallpapers, open the launcher (Super key),
    and type '>' to access wallpaper/scheme commands.
  - Verify zram:  ${C_BOLD}zramctl${C_RESET}
  - Verify Brave: ${C_BOLD}brave --version${C_RESET}
  - If caelestia fails to start, run it manually to see errors: ${C_BOLD}qs -c caelestia${C_RESET}
  - To turn off auto-login later: delete /etc/sddm.conf.d/autologin.conf
EOF

echo
if confirm "Reboot now to finish setup?"; then
    info "Rebooting..."
    sudo reboot
else
    warn "Skipped reboot. Run 'sudo reboot' manually when ready — auto-login into Hyprland is already configured."
fi
