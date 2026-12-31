#!/bin/bash
# FLSUN_Macros installer for the FLSun T1 Pro.
# Run as the pi user from the cloned repo: ~/FLSUN_Macros/install.sh
# Safe to re-run, e.g. after a FLSun firmware update.

set -e

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_DIR="${HOME}/printer_data/config"
MOONRAKER_CONF="${CONFIG_DIR}/moonraker.conf"
PRINTER_CFG="${CONFIG_DIR}/printer.cfg"
# Where plugins' [include] lines go with DeltaKit Klipper; the DeltaKit Updater
# makes this file. Without it, they go in printer.cfg.
PLUGIN_INCLUDES="${CONFIG_DIR}/deltakit_plugin_includes.cfg"
INCLUDE_CFG="$PRINTER_CFG"
[ ! -f "$PLUGIN_INCLUDES" ] || INCLUDE_CFG="$PLUGIN_INCLUDES"
MOONRAKER_URL="http://127.0.0.1:7125"
SAVE_CONFIG_MARKER='#\*# <-* SAVE_CONFIG -*>'

msg() { printf '\033[1;32m==>\033[0m %s\n' "$*"; }
die() { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" -ne 0 ] || die "run as the pi user, not root (sudo is used where needed)"
[ -f "$MOONRAKER_CONF" ] || die "$MOONRAKER_CONF not found"
[ -f "$PRINTER_CFG" ] || die "$PRINTER_CFG not found"

# Restarting Klipper mid-print would kill the print.
state=$(curl -s -m 5 "${MOONRAKER_URL}/printer/objects/query?print_stats=state" \
    | sed -n 's/.*"state": *"\([a-z]*\)".*/\1/p')
case "$state" in
    printing|paused) die "a print is $state; run this again when the printer is idle" ;;
esac

msg "Linking the Klipper macros"
# Each .cfg in klipper/ is symlinked into config/flsun_macros/ and loaded by the
# glob include below, so adding a shared macro file still needs no new include.
# Most of klipper/ is shared across the FLSun models; our versions override the
# stock macro of the same name where they overlap (Klipper keeps the later
# definition), which is fine and intended.
#
# A few files are specific to one model and must NOT load on another. light.cfg
# drives the chamber light of the T1 (FLSun's F106 command) and the S1 (its
# box_led pin); the V400 has neither
# and ships its own led_on/led_off (SET_PIN PIN=LED_pin) in printer.cfg, where
# loading light.cfg both adds a broken F106 macro and aborts Klipper with
# "gcode command LED_ON already registered". skip_file returns success when this
# printer already handles such a file natively, so it is left out of the include.
skip_file() {
    case "$1" in
        light.cfg) grep -qiE '^\[gcode_macro[[:space:]]+led_on[[:space:]]*\]' "$PRINTER_CFG" ;;
        *) return 1 ;;
    esac
}
STAGE="${CONFIG_DIR}/flsun_macros"
rm -rf "$STAGE"
mkdir -p "$STAGE"
for f in "${REPO_DIR}"/klipper/*.cfg; do
    base=$(basename "$f")
    if skip_file "$base"; then
        msg "skipping ${base}: this model provides its own equivalent"
        continue
    fi
    ln -sfn "$f" "${STAGE}/${base}"
done
if ! grep -qs '^\[include flsun_macros/\*\.cfg\]' "$PRINTER_CFG" "$PLUGIN_INCLUDES"; then
    cp "$INCLUDE_CFG" "${INCLUDE_CFG}.flsun_macros.bak"
    # Above SAVE_CONFIG's block, which must stay last: Klipper ignores the
    # saved calibration if anything follows it.
    if grep -q "^${SAVE_CONFIG_MARKER}" "$INCLUDE_CFG"; then
        sed -i "/^${SAVE_CONFIG_MARKER}/i [include flsun_macros/*.cfg]\n" "$INCLUDE_CFG"
    else
        printf '\n[include flsun_macros/*.cfg]\n' >> "$INCLUDE_CFG"
    fi
fi

msg "Adding the update manager entry"
ln -sfn "${REPO_DIR}/moonraker/flsun_macros.conf" "${CONFIG_DIR}/flsun_macros.conf"
if ! grep -q '^\[include flsun_macros\.conf\]' "$MOONRAKER_CONF"; then
    cp "$MOONRAKER_CONF" "${MOONRAKER_CONF}.flsun_macros.bak"
    printf '\n[include flsun_macros.conf]\n' >> "$MOONRAKER_CONF"
fi

msg "Restarting Moonraker and Klipper"
sudo systemctl restart moonraker
sudo systemctl restart klipper

msg "Done. See https://github.com/DIEHARDave/deltakit-macros for the slicer lines."
