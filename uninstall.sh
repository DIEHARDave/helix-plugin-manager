#!/bin/sh
# Helix Plugins Manager for HelixScreen: remove the link install.sh made.
# DISABLE_PLUGIN NAME=helix-plugin-manager runs this (Zmod, DeltaKit Updater
# and HydraKit). On the Snapmaker U1 (run it as root) it also removes the
# paxx_settings component and its config, and restarts Moonraker. The
# clone, and the plugin's settings in HelixScreen, stay.

set -eu

NAME=helix-plugin-manager
ID=plugin-manager

REPO=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)

PAXX=no
PLATFORM=home       # DeltaKit Updater and HydraKit
if [ -n "${CONFIG_DIR:-}" ]; then
    PLATFORM=custom
elif [ -f /usr/local/bin/firmware-config.py ] && [ -d /home/lava/printer_data/config ]; then
    PAXX=yes
    PLATFORM=paxx
    CONFIG_DIR=/home/lava/printer_data/config
elif [ -d /opt/config/mod_data ]; then
    PLATFORM=zmod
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

# The web page (moonraker/). On Zmod, DeltaKit and HydraKit, Moonraker serves it until
# its next restart.
WEB_CONF=helix-plugins-web.conf
case "$PLATFORM" in
    zmod) sh "$REPO/moonraker/zmod.sh" remove || true ;;
    home)
        sh "$REPO/moonraker/link.sh" remove "$HOME/moonraker" "$CONFIG_DIR/moonraker.conf" "$WEB_CONF" "$CONFIG_DIR" || true
        if [ -L "$CONFIG_DIR/$WEB_CONF" ]; then rm "${CONFIG_DIR:?}/${WEB_CONF:?}"; fi
        ;;
    paxx)
        sh "$REPO/moonraker/link.sh" remove /home/lava/moonraker \
            "$CONFIG_DIR/extended/moonraker/90_helix_plugin_manager.cfg" "$REPO/moonraker/$WEB_CONF" "$CONFIG_DIR" || true
        ;;
esac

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
