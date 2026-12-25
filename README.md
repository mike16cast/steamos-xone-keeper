# steamos-xone-keeper

Keep the [xone](https://github.com/dlundqvist/xone) driver for the **Xbox Wireless Adapter** working on **SteamOS**, including after SteamOS updates.

> **Status: early.** Tested on one PC so far, including one real SteamOS update (3.9.8 → 3.9.10) where the driver rebuilt itself at boot (details below). Please open an issue with your results.

## The problem

SteamOS has no built-in driver for the Xbox Wireless Adapter. A request to include xone has been open since 2022 ([ValveSoftware/SteamOS#745](https://github.com/ValveSoftware/SteamOS/issues/745); [#1564](https://github.com/ValveSoftware/SteamOS/issues/1564) was marked a duplicate of it).

You can install xone yourself, but SteamOS updates swap in a fresh system partition. That erases a DKMS-built driver, its firmware, the build tools, and any `/etc` files that aren't on SteamOS's keep list (`/usr/lib/rauc/atomic-update-keep.conf` plus `/etc/atomic-update.conf.d/`). After an update, the kernel's `mt76x2u` Wi-Fi driver grabs the adapter instead, and controllers stop connecting.

Separately, xone itself has had trouble re-initializing the adapter after a reboot with a controller connected ([dlundqvist/xone#227](https://github.com/dlundqvist/xone/issues/227)). Fixes for that were merged to xone `master` on 2026-12-17 but aren't in a tagged release yet.

## What this does

- Installs a boot service, `xone-keeper.service`, and keeps everything it needs in `/home/xone-keeper` (root-owned). SteamOS updates don't touch `/home`, and `/etc/systemd/system/*.service` is on SteamOS's default keep list.
- **On every boot:**
  - It rewrites the module blocklist (`xpad`, `mt76x2u`) and adds it to the SteamOS keep list.
  - If xone isn't built for the running kernel (for example right after an update), it:
    1. waits for the network;
    2. turns off read-only mode;
    3. installs `base-devel`, `dkms` and the matching kernel headers from the SteamOS package mirror (no `pacman -Syu`);
    4. builds xone at a **pinned commit** using xone's own `install.sh` and `install/firmware.sh`;
    5. turns read-only mode back on.
  - It loads xone and checks the adapter bound with no init errors.
- **At shutdown:** it unloads `xone_dongle`, the workaround reported in xone#227, so controllers power off cleanly and the adapter isn't left stuck.
- It sets the usbcore `NO_LPM` quirk for `045e:02fe` at runtime, also from xone#227. **This does not apply at boot:** `usbcore` is built into the SteamOS kernel, and the adapter is enumerated before the service runs, so the quirk only takes effect after the adapter is unplugged and plugged back in. Applying it at boot would need `usbcore.quirks=045e:02fe:k` on the kernel command line, which this project does not change. On the test PC, reboots worked without it.
- It caches the adapter firmware in `/home/xone-keeper/firmware` with SHA-256 sums, so later rebuilds don't need to download it again.

The default pin is dlundqvist/xone `19b4087` (master, 2026-12-17, `v0.5.8-87`). It includes the warm-reboot fixes. Change the pin in `/home/xone-keeper/xone-keeper.conf` (see `xone-keeper.conf.example`).

## Tested on

| | |
|---|---|
| PC | GMKtec NucBox K8 Plus (Ryzen 7 8845HS), adapter on a USB root port (no hub) |
| OS | SteamOS 3.9.8 (build 20261208.2, kernel `7.2.15-valve1-nofrl-1-neptune-72`), then updated to SteamOS 3.9.10 (build 20261217.1, kernel `7.2.15-valve-stable3.9-3-1-neptune-72`) |
| Adapter | `045e:02fe` ("Xbox Wireless Adapter for Windows") |
| Controllers | Xbox Series controllers |

Results using the first version of this script (before it was renamed and generalized for publishing; same install, rebuild and boot logic):

- **Fresh install** (2026-12-19) on a system where an update had just erased the previous xone install: 20 packages installed, xone built, read-only mode restored, adapter bound to `xone-dongle`.
  - The first controller connection needed one physical replug and re-pair. A likely cause is that `mt76x2u` had loaded its Wi-Fi firmware into the adapter first, but that isn't confirmed.
- **Reboot with a controller connected** (2026-12-19): the driver unloaded at shutdown and loaded at boot with no errors. The controller reconnected with just the Xbox button.
- **Later boots** (2026-12-20 and 2026-12-25): the service passed each time with no xone errors, and the controller connected without a replug.
- **Real SteamOS update, 3.9.8 → 3.9.10** (2026-12-25), installed from Steam. The update switched slots (B → A) and changed the kernel. On the first boot:
  - The service, the `multi-user.target.wants` link, the keep-list file and the module blocklist were all carried over by SteamOS; the update log shows `Keeping user defined files from '/etc/atomic-update.conf.d/…'`. Because the blocklist survived, `mt76x2u` never claimed the adapter.
  - The service found no xone build for the new kernel and rebuilt it: 20 packages (151.6 MiB, including `linux-neptune-72-headers 7.2.15.valve.stable3.9.3-1`) from the SteamOS mirror, DKMS build, firmware, then read-only mode back on. The rebuild took 18 seconds, and the adapter was ready 39 seconds after boot.
  - The controller connected right away with the Xbox button, with no replug or re-pair.
  - SteamOS also logged `Warning: Failed to migrate the configuration changes!` during this update (and the previous one), but the listed files were kept anyway. The cause of that warning isn't known.

**Not tested yet:** the published `xone-keeper` script itself on real hardware (the results above used its first version), Steam Deck hardware, adapters other than `02fe`, adapters behind a USB hub, and SteamOS versions other than 3.9.8 and 3.9.10.

## Install

On SteamOS, open Konsole in Desktop Mode:

```bash
passwd                      # only if you've never set a password for 'deck'
git clone https://github.com/mike16cast/steamos-xone-keeper
cd steamos-xone-keeper
sudo ./install.sh
```

The first run downloads about 150 MB and builds the driver, so allow several minutes. It needs about 600 MB free on `/`.

If a controller won't connect the first time, unplug the adapter, plug it back in, and pair once.

## Check

```bash
/home/xone-keeper/xone-keeper --check        # no sudo needed
ls -t /home/xone-keeper/logs/                 # one log per boot
```

After a SteamOS update, the first boot rebuilds the driver before controllers work. This needs an internet connection; on the test PC it took under a minute, but a slow connection will take longer (the service waits up to 5 minutes for the network).

## Switching from another install

The installer stops if it finds another xone install, so the two don't fight.

- **Installed with xone's `steam-deck-install.sh` (AUR `xone-dkms`):**
  `sudo steamos-readonly disable && sudo pacman -Rcns xone-dkms; sudo steamos-readonly enable`
- **Installed with `make install` / DKMS** (xone or xonedo): run that project's `uninstall.sh` as root.
- **A SteamOS update already erased it:** there's nothing to remove.

## Uninstall

```bash
sudo ./uninstall.sh          # add --keep-files to keep /home/xone-keeper
```

This uses xone's own uninstaller, which removes the module, the `/usr/src` copy, the blocklist and the firmware. Build tools stay until the next SteamOS update.

## Files

| Path | Purpose |
|---|---|
| `/home/xone-keeper/xone-keeper` | the script (`--check`, `--ensure`, `--reset-usb`) |
| `/home/xone-keeper/src/xone` | xone source at the pinned commit |
| `/home/xone-keeper/firmware` | firmware cache + `SHA256SUMS` |
| `/home/xone-keeper/logs` | one log per boot (last 30 kept) |
| `/etc/systemd/system/xone-keeper.service` | boot/shutdown service |
| `/etc/atomic-update.conf.d/xone-keeper.conf` | keeps the blocklist across updates |
| `/etc/modprobe.d/xone-blacklist.conf` | blocks `xpad` and `mt76x2u` (from xone) |

## Notes and caveats

- **Root access:** the service runs as root at boot and briefly disables SteamOS read-only mode while it rebuilds. The script and source live in a root-owned directory.
- **Firmware terms:** the adapter firmware is downloaded from Microsoft by xone's `firmware.sh`, and is subject to [Microsoft's Terms of Use](https://www.microsoft.com/en-us/legal/terms-of-use).
- **`xpad` is blocked:** like xone's own installer, this blocks `xpad`, so Xbox 360 controllers need [`xpad-noone`](https://github.com/forkymcforkface/xpad-noone).
- **USB reset fallback:** with `USB_RESET_FALLBACK=1`, it resets the adapter's whole USB controller once if initialization fails. Other devices on that controller (keyboard, Bluetooth) disconnect for a few seconds. It's off by default.
- **Unofficial:** this is not affiliated with Valve, Microsoft or the xone project. Driver bugs belong in [dlundqvist/xone](https://github.com/dlundqvist/xone/issues); problems with this script belong here.

## Development

```bash
bash tests/test_check.sh     # offline tests with a fake sysfs and stub commands
```

## Credits

- [xone](https://github.com/dlundqvist/xone) by medusalix, dlundqvist, gabrielaguiar96 and contributors.
- The shutdown-unload and `NO_LPM` workarounds come from reports in [xone#227](https://github.com/dlundqvist/xone/issues/227).

Written with help from an AI assistant (Claude); reviewed and tested by the author on the hardware above.

## License

MIT. xone itself is GPL-2.0 and is downloaded at install time, not included here.
