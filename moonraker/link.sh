#!/bin/sh
# Links Helix Plugins Manager's web page (components/helix_plugins_web.py)
# into Moonraker, or removes it. The installers run it; POSIX sh, so it also
# runs in Zmod's chroot.
#
#   link.sh install MOONRAKER_DIR CONF_FILE INCLUDE
#   link.sh remove  MOONRAKER_DIR CONF_FILE INCLUDE CONFIG_DIR
#
# MOONRAKER_DIR: Moonraker's checkout (components/ or moonraker/components/
# inside). CONF_FILE: the Moonraker config file that gets the line
# "[include INCLUDE]". CONFIG_DIR (remove): the config folder, for the
# Mainsail sidebar entry the component added.
# Moonraker loads the page at its next start. The last line printed is
# "changed" when Moonraker has to restart for it.

set -eu

ACTION=$1
MOON_DIR=$2
CONF_FILE=$3
INCLUDE="[include $4]"
NAME=helix-plugin-manager
HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
SOURCE="$HERE/components/helix_plugins_web.py"

COMPONENTS=
for dir in "$MOON_DIR/moonraker/components" "$MOON_DIR/components"; do
    if [ -d "$dir" ]; then
        COMPONENTS=$dir
        break
    fi
done
if [ -z "$COMPONENTS" ]; then
    echo "$NAME: no Moonraker components folder in $MOON_DIR" >&2
    exit 1
fi
TARGET="${COMPONENTS:?}/helix_plugins_web.py"
# Moonraker's update manager calls a checkout with untracked files dirty.
EXCLUDE="$MOON_DIR/.git/info/exclude"
REL=${TARGET#"$MOON_DIR"}
CHANGED=no

case "$ACTION" in
install)
    if [ -e "$TARGET" ] && [ ! -L "$TARGET" ]; then
        echo "$NAME: refusing to replace $TARGET" >&2
        exit 1
    fi
    if [ "$(readlink "$TARGET" 2>/dev/null || true)" != "$SOURCE" ]; then
        ln -sfn "$SOURCE" "$TARGET"
        CHANGED=yes
    fi
    if [ -d "$MOON_DIR/.git" ]; then
        mkdir -p "$MOON_DIR/.git/info"
        touch "$EXCLUDE"
        grep -qxF "$REL" "$EXCLUDE" || echo "$REL" >>"$EXCLUDE"
    fi
    touch "$CONF_FILE"
    if ! grep -qxF "$INCLUDE" "$CONF_FILE"; then
        # On a line of its own, even when the file doesn't end in one.
        if [ -s "$CONF_FILE" ] && [ "$(tail -c 1 "$CONF_FILE")" != "" ]; then echo >>"$CONF_FILE"; fi
        echo "$INCLUDE" >>"$CONF_FILE"
        CHANGED=yes
    fi
    echo "$NAME: web page linked into Moonraker ($TARGET)"
    ;;
remove)
    CONFIG_DIR=$5
    # The include goes first: a section whose component is gone is a warning
    # in Moonraker.
    if [ -f "$CONF_FILE" ] && grep -qxF "$INCLUDE" "$CONF_FILE"; then
        grep -vxF "$INCLUDE" "$CONF_FILE" >"${CONF_FILE:?}.hpm-tmp" || true
        cat "$CONF_FILE.hpm-tmp" >"$CONF_FILE"
        rm -f "${CONF_FILE:?}.hpm-tmp"
        CHANGED=yes
    fi
    if [ -L "$TARGET" ] && [ "$(readlink "$TARGET")" = "$SOURCE" ]; then
        rm "${TARGET:?}"
        CHANGED=yes
    fi
    if [ -f "$EXCLUDE" ]; then
        grep -vxF "$REL" "$EXCLUDE" >"$EXCLUDE.tmp" || true
        mv "$EXCLUDE.tmp" "$EXCLUDE"
    fi
    python3 "$SOURCE" remove-sidebar "$CONFIG_DIR" || true
    echo "$NAME: web page removed from Moonraker"
    ;;
*)
    echo "usage: link.sh install|remove MOONRAKER_DIR CONF_FILE INCLUDE [CONFIG_DIR]" >&2
    exit 2
    ;;
esac
[ "$CHANGED" = no ] || echo changed
