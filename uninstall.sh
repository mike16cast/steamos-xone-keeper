#!/usr/bin/env bash
# Remove xone-keeper and the xone driver it installed.  sudo ./uninstall.sh [--keep-files]
set -uo pipefail
BASE=/home/xone-keeper
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo: sudo ./uninstall.sh" >&2; exit 1; }

systemctl disable --now xone-keeper.service 2>/dev/null || true
rm -f /etc/systemd/system/xone-keeper.service /etc/atomic-update.conf.d/xone-keeper.conf
systemctl daemon-reload

if [ -x "$BASE/src/xone/uninstall.sh" ] && command -v dkms >/dev/null; then
    ro=$(steamos-readonly status 2>/dev/null || true)
    if [ "$ro" = enabled ]; then steamos-readonly disable; fi
    # xone's own uninstaller: removes the DKMS module, the /usr/src copy, the blocklist and the firmware
    (cd "$BASE/src/xone" && ./uninstall.sh) || echo "WARN: xone uninstall.sh reported an error"
    if [ "$ro" = enabled ]; then steamos-readonly enable; fi
fi
rm -f /etc/modprobe.d/xone-blacklist.conf

if [ "${1:-}" != --keep-files ]; then rm -rf "$BASE"; fi
echo "xone-keeper removed. Build tools installed with pacman remain until the next SteamOS update."
echo "Unplug and replug the adapter (or restart) to return it to the kernel's default driver."
