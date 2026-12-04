#!/bin/sh
# Zmod Plugins for HelixScreen: remove the link install.sh made.
# DISABLE_PLUGIN name=zmod_helixplugins runs this. The clone, and the
# plugin's settings in HelixScreen, stay.

set -eu

NAME=zmod_helixplugins
ID=zmod-plugins
CONFIG_DIR=${CONFIG_DIR:-/opt/config}

TARGET="$CONFIG_DIR/helixscreen/plugins/$ID"
if [ -L "$TARGET" ]; then
    rm "$TARGET"
    printf '%s: removed %s\n' "$NAME" "$TARGET"
elif [ -e "$TARGET" ]; then
    printf '%s: %s is not install.sh'"'"'s link; left alone\n' "$NAME" "$TARGET"
fi
