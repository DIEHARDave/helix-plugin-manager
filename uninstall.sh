#!/bin/sh
# Printer Plugins for HelixScreen: remove the link install.sh made.
# DISABLE_PLUGIN NAME=helix-plugin-manager runs this (Zmod and
# FLSUN_Updater). The clone, and the plugin's settings in HelixScreen, stay.

set -eu

NAME=helix-plugin-manager
ID=plugin-manager

if [ -n "${CONFIG_DIR:-}" ]; then
    :
elif [ -d /opt/config/mod_data ]; then
    CONFIG_DIR=/opt/config
else
    CONFIG_DIR="${PRINTER_DATA:-$HOME/printer_data}/config"
fi

TARGET="$CONFIG_DIR/helixscreen/plugins/$ID"
if [ -L "$TARGET" ]; then
    rm "$TARGET"
    printf '%s: removed %s\n' "$NAME" "$TARGET"
elif [ -e "$TARGET" ]; then
    printf '%s: %s is not install.sh'"'"'s link; left alone\n' "$NAME" "$TARGET"
fi
