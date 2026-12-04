#!/bin/sh
# Printer Plugins for HelixScreen: install from this clone.
#
# HelixScreen loads plugins from <Moonraker config>/helixscreen/plugins/<id>/.
# This links helixscreen/plugins/plugin-manager to the clone's
# plugin-manager/ folder, so updating the clone (Moonraker's update manager)
# updates the plugin. The clone stays outside the plugins folder: HelixScreen
# copies every file of a plugin folder, and Moonraker refuses .git folders.
#
#   Zmod (AD5M, AD5X, Creator 5 Pro): ENABLE_PLUGIN NAME=helix-plugin-manager
#       runs this, after the [update_manager helix-plugin-manager] entry in
#       mod_data/user.moonraker.conf.
#   FLSun T1 (FLSUN_Updater): ENABLE_PLUGIN NAME=helix-plugin-manager, or
#       helix-plugin-manager: yes in flsun_plugins.cfg. FLSUN_Updater runs
#       this as pi and adds the update manager entry itself.
#
# Running it again is safe. Then turn the plugin on in HelixScreen:
# Settings > Plugins > Printer Plugins.

set -eu

NAME=helix-plugin-manager
ID=plugin-manager
REPO=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)

msg() { printf '%s: %s\n' "$NAME" "$*"; }
die() { printf '%s: ERROR: %s\n' "$NAME" "$*" >&2; exit 1; }

[ -f "$REPO/$ID/manifest.json" ] || die "no $ID/manifest.json next to this script"

if [ -n "${CONFIG_DIR:-}" ]; then
    PLATFORM=custom
elif [ -d /opt/config/mod_data ]; then
    PLATFORM=zmod
    CONFIG_DIR=/opt/config
else
    CONFIG_DIR="${PRINTER_DATA:-$HOME/printer_data}/config"
    if [ -f "$CONFIG_DIR/flsun_plugins.cfg" ]; then
        PLATFORM=flsun
    else
        die "no Zmod or FLSUN_Updater found: this plugin switches their plugins (on Kiln OS use Settings > Printer > Plugins)"
    fi
fi
[ -d "$CONFIG_DIR" ] || die "$CONFIG_DIR not found (set PRINTER_DATA or CONFIG_DIR)"
CONFIG_REAL=$(CDPATH= cd -- "$CONFIG_DIR" && pwd -P)

# Relative when the clone is inside the config folder (Zmod's
# mod_data/plugins), so the link resolves the same inside and outside Zmod's
# chroot (/opt/config and /usr/data/config are the same folder); absolute
# otherwise.
case "$PLATFORM:$REPO/" in
    zmod:*/mod_data/plugins/*) SOURCE="../../mod_data/plugins/$(basename "$REPO")/$ID" ;;
    *:"$CONFIG_REAL"/*) SOURCE="../../${REPO#"$CONFIG_REAL"/}/$ID" ;;
    *) SOURCE="$REPO/$ID" ;;
esac

PLUGINS="$CONFIG_REAL/helixscreen/plugins"
TARGET="$PLUGINS/$ID"
mkdir -p "$PLUGINS"
if [ -L "$TARGET" ]; then
    rm "$TARGET"
elif [ -e "$TARGET" ]; then
    # A copy installed by hand: kept next to the plugins folder, not in it
    # (HelixScreen would see a second plugin).
    BACKUP="$CONFIG_REAL/helixscreen/$ID-plugin-backup-$(date +%Y%m%d-%H%M%S)"
    mv "$TARGET" "$BACKUP"
    msg "moved the copy that was there to $BACKUP"
fi
ln -s "$SOURCE" "$TARGET"
[ -f "$TARGET/manifest.json" ] || die "the link $TARGET -> $SOURCE does not resolve"
msg "installed ($PLATFORM). Turn it on in HelixScreen: Settings > Plugins > Printer Plugins"
