#!/bin/sh
# Zmod Plugins for HelixScreen: install from this clone (Zmod only).
#
# HelixScreen loads plugins from <Moonraker config>/helixscreen/plugins/<id>/.
# This links helixscreen/plugins/zmod-plugins to the clone's zmod-plugins/
# folder, so updating the clone (Moonraker's update manager) updates the
# plugin. ENABLE_PLUGIN name=zmod_helixplugins runs this, after the
# [update_manager zmod_helixplugins] entry in mod_data/user.moonraker.conf.
#
# Running it again is safe. Then turn the plugin on in HelixScreen:
# Settings > Plugins > Zmod Plugins.

set -eu

NAME=zmod_helixplugins
ID=zmod-plugins
REPO=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)

msg() { printf '%s: %s\n' "$NAME" "$*"; }
die() { printf '%s: ERROR: %s\n' "$NAME" "$*" >&2; exit 1; }

[ -f "$REPO/$ID/manifest.json" ] || die "no $ID/manifest.json next to this script"
CONFIG_DIR=${CONFIG_DIR:-/opt/config}
[ -d "$CONFIG_DIR/mod_data" ] || die "$CONFIG_DIR/mod_data not found: this plugin is for Zmod"
CONFIG_REAL=$(CDPATH= cd -- "$CONFIG_DIR" && pwd -P)

# Relative when the clone is in mod_data/plugins, so the link resolves the
# same inside and outside Zmod's chroot (/opt/config and /usr/data/config are
# the same folder).
case "$REPO/" in
    */mod_data/plugins/*) SOURCE="../../mod_data/plugins/$(basename "$REPO")/$ID" ;;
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
msg "installed. Turn it on in HelixScreen: Settings > Plugins > Zmod Plugins"
