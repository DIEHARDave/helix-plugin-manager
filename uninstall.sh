#!/bin/sh
# Helix Plugins Manager for HelixScreen: remove the link install.sh made.
# DISABLE_PLUGIN NAME=helix-plugin-manager runs this (Zmod and
# DeltaKit Updater). On the Snapmaker U1 (run it as root) it also removes the
# paxx_settings component and its config, and restarts Moonraker. The
# clone, and the plugin's settings in HelixScreen, stay.

set -eu

NAME=helix-plugin-manager
ID=plugin-manager

PAXX=no
if [ -n "${CONFIG_DIR:-}" ]; then
    :
elif [ -f /usr/local/bin/firmware-config.py ] && [ -d /home/lava/printer_data/config ]; then
    PAXX=yes
    CONFIG_DIR=/home/lava/printer_data/config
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

if [ "$PAXX" = yes ]; then
    COMPONENT=/home/lava/moonraker/moonraker/components/paxx_settings.py
    CFG="$CONFIG_DIR/extended/moonraker/90_helix_plugin_manager.cfg"
    CHANGED=no
    if [ -L "$COMPONENT" ]; then rm "$COMPONENT"; CHANGED=yes; fi
    if [ -f "$CFG" ]; then rm "$CFG"; CHANGED=yes; fi
    ACTIONS=/usr/local/share/firmware-config/functions/30_actions_helix_plugin_updates.yaml
    if [ -f "$ACTIONS" ]; then
        rm "$ACTIONS"
        printf '%s: removed the Firmware Config plugin update action\n' "$NAME"
        /etc/init.d/S99firmware-config restart >/dev/null 2>&1 || true
    fi
    if [ "$CHANGED" = yes ]; then
        printf '%s: removed the paxx_settings component; restarting Moonraker
' "$NAME"
        /etc/init.d/S61moonraker restart >/dev/null 2>&1 || true
    fi
fi
