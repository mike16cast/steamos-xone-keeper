#!/usr/bin/env bash
# Offline tests for `xone-keeper --check` and option handling, using a fake sysfs and stub commands.
# Run: bash tests/test_check.sh
set -u
HERE=$(cd "$(dirname "$0")/.." && pwd)
KEEPER="$HERE/xone-keeper"
PIN=$(XK_BASE=/nonexistent "$KEEPER" --print-config | sed -n 's/^XONE_PIN=//p')
FAILS=0
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

mkdir -p "$T/bin"
cat > "$T/bin/uname" <<'EOF'
#!/bin/sh
echo 7.2.15-test
EOF
cat > "$T/bin/modinfo" <<'EOF'
#!/bin/sh
case "$*" in
  *vermagic*) [ -n "${FAKE_VERMAGIC:-}" ] && echo "$FAKE_VERMAGIC" && exit 0; exit 1 ;;
  *version*)  echo 0.5.8-test ;;
esac
EOF
cat > "$T/bin/journalctl" <<'EOF'
#!/bin/sh
[ -n "${FAKE_JOURNAL:-}" ] && printf '%s\n' "$FAKE_JOURNAL"
exit 0
EOF
cat > "$T/bin/systemctl" <<'EOF'
#!/bin/sh
case "$1" in is-enabled) echo enabled ;; is-active) echo active ;; esac
EOF
chmod +x "$T/bin/"*

reset_world() {   # $1 = pid, $2 = driver name or "none"
    rm -rf "$T/sys" "$T/base" "$T/fw" "$T/blacklist.conf"
    local dev="$T/sys/bus/usb/devices/1-3"
    mkdir -p "$dev/power" "$dev/1-3:1.0" "$T/sys/bus/usb/drivers/$2/1-3:1.0" "$T/base/state" "$T/fw"
    echo 045e > "$dev/idVendor"; echo "$1" > "$dev/idProduct"; echo 1 > "$dev/busnum"
    echo enabled > "$dev/power/usb2_hardware_lpm"
    [ "$2" != none ] && ln -s "$T/sys/bus/usb/drivers/$2" "$dev/1-3:1.0/driver"
    echo 'Active clients: 1' > "$T/sys/bus/usb/drivers/$2/1-3:1.0/active_clients"
    echo "$PIN" > "$T/base/state/built-pin"
    echo fw > "$T/fw/xone_dongle_$1.bin"
    printf 'blacklist xpad\nblacklist mt76x2u\n' > "$T/blacklist.conf"
}

run() {
    OUT=$(PATH="$T/bin:$PATH" XK_SYSFS="$T/sys" XK_BASE="$T/base" XK_FWDIR="$T/fw" \
          XK_BLACKLIST="$T/blacklist.conf" FAKE_VERMAGIC="${FAKE_VERMAGIC-7.2.15-test SMP preempt mod_unload}" \
          FAKE_JOURNAL="${FAKE_JOURNAL:-}" bash "$KEEPER" "$@" 2>&1)
    RC=$?
}

expect() {   # name, expected rc, required substring
    if [ "$RC" -eq "$2" ] && printf '%s' "$OUT" | grep -qF -- "$3"; then
        echo "ok   - $1"
    else
        echo "FAIL - $1 (rc=$RC, wanted rc=$2 and '$3')"; printf '%s\n' "$OUT" | sed 's/^/       /'
        FAILS=$((FAILS + 1))
    fi
}

reset_world 02fe xone-dongle; run --check
expect "healthy 02fe adapter passes" 0 "CHECK PASS"
expect "reports adapter binding" 0 "adapter: 1-3 045e:02fe driver=xone-dongle"

reset_world 02e6 xone-dongle; run --check
expect "02e6 adapter is recognized" 0 "045e:02e6 driver=xone-dongle"

reset_world 02fe mt76x2u; run --check
expect "Wi-Fi driver binding fails the check" 1 "FAIL adapter bound to mt76x2u"

reset_world 02fe none; run --check
expect "unbound adapter fails the check" 1 "FAIL adapter bound to none"

reset_world 02fe xone-dongle; rm -rf "$T/sys/bus/usb/devices/1-3"; run --check
expect "missing adapter fails the check" 1 "FAIL no Xbox Wireless Adapter detected"

reset_world 02fe xone-dongle; echo 02ff > "$T/sys/bus/usb/devices/1-3/idProduct"; run --check
expect "other Microsoft USB devices are ignored" 1 "FAIL no Xbox Wireless Adapter detected"

reset_world 02fe xone-dongle; FAKE_VERMAGIC="7.2.7-old SMP" run --check
expect "module for another kernel is reported missing" 1 "FAIL xone_dongle is missing for 7.2.15-test"

reset_world 02fe xone-dongle; FAKE_VERMAGIC="" run --check
expect "absent module is reported missing" 1 "FAIL xone_dongle is missing"

reset_world 02fe xone-dongle; echo 0000000 > "$T/base/state/built-pin"; run --check
expect "a changed pin forces a rebuild" 1 "FAIL xone_dongle is missing"

reset_world 02fe xone-dongle; rm "$T/fw/xone_dongle_02fe.bin"; run --check
expect "missing firmware fails the check" 1 "FAIL adapter firmware missing"

reset_world 02fe xone-dongle; rm "$T/blacklist.conf"; run --check
expect "missing blocklist fails the check" 1 "blacklist.conf missing"

reset_world 02fe xone-dongle; FAKE_JOURNAL="kernel: xone-dongle 1-3:1.0: xone_dongle_fw_load: init radio failed: -110" run --check
expect "init errors are surfaced" 0 "WARN xone errors this boot"

run --bogus
expect "unknown option exits 2" 2 "usage:"

run --print-config
expect "print-config shows the pin" 0 "XONE_PIN=$PIN"

run --ensure
if [ "$(id -u)" -ne 0 ]; then expect "--ensure refuses to run without root" 1 "run as root"; fi

echo
if [ "$FAILS" -eq 0 ]; then echo "ALL TESTS PASSED"; else echo "$FAILS TEST(S) FAILED"; exit 1; fi
