#!/usr/bin/env bash
# Install xone-keeper on SteamOS. From the cloned repository:  sudo ./install.sh
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
BASE=/home/xone-keeper

[ "$(id -u)" -eq 0 ] || { echo "Run with sudo: sudo ./install.sh" >&2; exit 1; }
command -v steamos-readonly >/dev/null || { echo "This installer is for SteamOS (steamos-readonly not found)." >&2; exit 1; }

# Refuse to fight another xone install (see README: Switching from another install).
if [ ! -e "$BASE/state/installed" ]; then
    for p in xone-dkms xone-dkms-git xonedo-dkms xone-dongle-firmware; do
        if pacman -Q "$p" >/dev/null 2>&1; then
            echo "Found pacman package '$p'. Remove it first (README: Switching from another install)." >&2
            exit 1
        fi
    done
    if command -v dkms >/dev/null && dkms status 2>/dev/null | grep -qE '^xone(do)?[/,]'; then
        echo "Found an existing xone/xonedo DKMS install. Remove it first (README: Switching from another install)." >&2
        exit 1
    fi
fi

install -d -m 755 -o root -g root "$BASE" "$BASE/src" "$BASE/firmware" "$BASE/pkgcache" "$BASE/logs" "$BASE/state"
install -m 755 -o root -g root "$HERE/xone-keeper" "$BASE/xone-keeper"
install -m 644 -o root -g root "$HERE/xone-keeper.conf.example" "$BASE/xone-keeper.conf.example"
install -m 644 -o root -g root "$HERE/systemd/xone-keeper.service" /etc/systemd/system/xone-keeper.service
install -D -m 644 -o root -g root "$HERE/atomic-update/xone-keeper.conf" /etc/atomic-update.conf.d/xone-keeper.conf

cfg=$("$BASE/xone-keeper" --print-config)
XONE_REPO=$(printf '%s\n' "$cfg" | sed -n 's/^XONE_REPO=//p')
XONE_PIN=$(printf '%s\n' "$cfg" | sed -n 's/^XONE_PIN=//p')

if [ ! -d "$BASE/src/xone/.git" ]; then
    git clone --quiet "$XONE_REPO" "$BASE/src/xone"
fi
git -C "$BASE/src/xone" fetch --quiet origin
git -C "$BASE/src/xone" checkout --quiet --detach "$XONE_PIN"
[ "$(git -C "$BASE/src/xone" rev-parse HEAD)" = "$XONE_PIN" ]
echo "xone source: $(git -C "$BASE/src/xone" describe --tags --always) ($XONE_PIN)"
touch "$BASE/state/installed"

systemctl daemon-reload
systemctl enable xone-keeper.service
echo
echo "Building and installing xone now. The first run downloads about 150 MB of build tools"
echo "from the SteamOS package mirror and builds the driver; allow several minutes..."
if ! systemctl restart xone-keeper.service; then
    echo "xone-keeper failed. Last log lines:"
    tail -40 "$(ls -1t "$BASE"/logs/ensure-*.log | head -1)"
    exit 1
fi
echo
"$BASE/xone-keeper" --check || true
echo
echo "Installed. Check any time with: /home/xone-keeper/xone-keeper --check"
echo "If a controller will not connect the first time, unplug the adapter, plug it back in, and pair once."
