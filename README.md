# caelestia-noded-setup

One-shot installer for **caelestia-shell** on a **no-desktop-environment EndeavourOS**
install, tuned for **2GB RAM** systems.

`install.sh` will:

1. Enable parallel package downloads (`ParallelDownloads` in `pacman.conf`)
2. Update the system
3. Install `yay` if it's missing
4. Install Hyprland + every runtime/build dependency caelestia-shell needs (official repos)
5. Install AUR-only pieces (`quickshell-git`, `caelestia-cli`, fonts, `brave-bin`) —
   while the caelestia-shell source is cloned in the background at the same time
6. Build + install caelestia-shell from source (`cmake` + `ninja`)
7. Configure `zram-generator` + `sysctl` tuning for low-RAM systems
8. Install the Brave browser
9. Write a minimal `~/.config/hypr/hyprland.conf` that autostarts caelestia (only if
   you don't already have one)
10. Configure SDDM to **auto-login straight into Hyprland** on every boot — no session
    picker, no password prompt
11. Ask if you want to **reboot immediately** to land straight into your new setup

It asks for a **y/n** confirmation before touching your system, and another **y/n**
at the very end before rebooting.

## Requirements

- A fresh EndeavourOS install with **no desktop environment** selected during setup
  (minimal/terminal profile)
- A regular user with sudo access (do **not** run the script as root)
- An internet connection

## Usage (on the target machine, no DE running)

```bash
sudo pacman -S --needed git
git clone https://github.com/<your-username>/caelestia-noded-setup.git
cd caelestia-noded-setup
chmod +x install.sh
./install.sh
```

Answer `y` at the confirmation prompt. When it finishes, reboot and pick the
**Hyprland** session at the SDDM login screen.

## Publishing this repo to GitHub

From this folder:

```bash
git init
git add .
git commit -m "Initial commit: caelestia-shell installer for no-DE EndeavourOS"
git branch -M main
git remote add origin https://github.com/<your-username>/caelestia-noded-setup.git
git push -u origin main
```

(Create the empty repo on GitHub first, e.g. via `gh repo create caelestia-noded-setup --public --source=. --remote=origin` if you have the `gh` CLI.)

## What gets installed

| Category | Packages |
|---|---|
| Compositor | `hyprland`, `xdg-desktop-portal-hyprland` |
| Shell runtime | `quickshell-git` (AUR), `caelestia-cli` (AUR), Qt6, `libqalculate`, `aubio`, `cava`, `pipewire`/`wireplumber` |
| Shell build deps | `cmake`, `ninja`, `git`, `base-devel` |
| Fonts | `ttf-cascadia-code-nerd`, `ttf-jetbrains-mono-nerd`, `ttf-material-symbols-variable-git` (AUR) |
| System niceties | `ddcutil`, `brightnessctl`, `networkmanager`, `lm-sensors`, `fish`, `sddm`, `polkit-kde-agent` |
| Apps referenced by shell defaults | `foot`, `thunar`, `pavucontrol`, `mpv`, `swappy` |
| Browser | `brave-bin` (AUR — Brave has no official Arch repo) |
| Memory | `zram-generator` |

## zram tuning notes (2GB RAM)

`/etc/systemd/zram-generator.conf` is set to:

```ini
[zram0]
zram-size = min(ram * 1.5, 4096)
compression-algorithm = zstd
swap-priority = 100
```

On a 2GB machine this creates roughly a 3GB zram swap device with zstd
compression, which typically compresses 2:1–3:1, giving meaningful extra
working memory instead of falling back to slow disk swap. `vm.swappiness`,
`vm.watermark_boost_factor`, `vm.watermark_scale_factor`, and `vm.page-cluster`
are tuned per current Arch Wiki / Pop!_OS recommendations for zram-backed swap.
The script also offers to disable `zswap` via a GRUB kernel parameter, since
zswap and zram fight over the same pages if both are active.

## Troubleshooting

- **Black screen after login**: make sure `xdg-desktop-portal-hyprland` is
  installed (the script installs it) and that you selected the Hyprland
  session in SDDM.
- **`qs -c caelestia` errors**: run it manually from a TTY/terminal to see the
  actual error output.
- **Wallpaper picker empty**: drop images into `~/Pictures/Wallpapers`; the
  launcher needs an odd number of wallpapers to display them.
- **AUR build failures**: run `yay -Syu` first to fully sync/update, then
  re-run `./install.sh`.
