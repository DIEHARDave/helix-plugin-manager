#!/bin/sh
# Helix Plugins Manager for HelixScreen: install from this clone.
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
#   FLSun T1 (DeltaKit Updater): ENABLE_PLUGIN NAME=helix-plugin-manager, or
#       helix-plugin-manager: yes in deltakit_plugins.cfg. DeltaKit Updater runs
#       this as pi and adds the update manager entry itself.
#   Sovol M1D (HydraKit): ENABLE_PLUGIN NAME=helix-plugin-manager, or
#       helix-plugin-manager: yes in hydrakit_plugins.cfg. HydraKit runs this
#       as the printer's user and adds the update manager entry itself.
#   Snapmaker U1 (paxx12's Extended Firmware): run it as root. It also
#       links the paxx_settings Moonraker component (paxx/paxx_settings.py),
#       which passes Firmware Config's settings to the screen, adds
#       extended/moonraker/90_helix_plugin_manager.cfg and restarts
#       Moonraker. It also adds the Firmware Config action that runs plugins'
#       update.sh as root (paxx/30_actions_helix_plugin_updates.yaml, the
#       screen's Updates tab). Keep the clone in /home/lava/printer_data,
#       which a reboot keeps. A firmware update removes the component link
#       and the action: run this again.
#
# On all of them it also adds the manager's web page to Moonraker (moonraker/):
# http://<printer>/server/helix_plugins/page
#
# Running it again is safe. Then turn the plugin on in HelixScreen:
# Settings > Plugins > Helix Plugins Manager.

set -eu

NAME=helix-plugin-manager
ID=plugin-manager
REPO=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)

msg() { printf '%s: %s\n' "$NAME" "$*"; }
die() { printf '%s: ERROR: %s\n' "$NAME" "$*" >&2; exit 1; }
# Runs the given Moonraker restart command, except during a print.
restart_moonraker() {
    STATE=$(curl -s -m 5 "http://127.0.0.1:7125/printer/objects/query?print_stats=state" 2>/dev/null \
        | sed -n 's/.*"state": *"\([a-z]*\)".*/\1/p') || STATE=
    case "$STATE" in
        printing|paused) msg "a print is $STATE: the web page starts at Moonraker's next restart" ;;
        *)
            msg "restarting Moonraker for the web page"
            "$@" >/dev/null 2>&1 || msg "restart Moonraker yourself to start the web page"
            ;;
    esac
}

[ -f "$REPO/$ID/manifest.json" ] || die "no $ID/manifest.json next to this script"

if [ -n "${CONFIG_DIR:-}" ]; then
    PLATFORM=custom
elif [ -f /usr/local/bin/firmware-config.py ] && [ -d /home/lava/printer_data/config ]; then
    PLATFORM=paxx
    CONFIG_DIR=/home/lava/printer_data/config
elif [ -d /opt/config/mod_data ]; then
    PLATFORM=zmod
    CONFIG_DIR=/opt/config
else
    CONFIG_DIR="${PRINTER_DATA:-$HOME/printer_data}/config"
    # The DeltaKit Updater's plugin choices (flsun_plugins.cfg before its
    # DeltaKit rename)
    if [ -f "$CONFIG_DIR/deltakit_plugins.cfg" ] || [ -f "$CONFIG_DIR/flsun_plugins.cfg" ]; then
        PLATFORM=flsun
    elif [ -f "$CONFIG_DIR/hydrakit_plugins.cfg" ]; then
        PLATFORM=hydrakit
    else
        die "no Zmod, DeltaKit Updater, HydraKit or Snapmaker U1 Extended Firmware found: this plugin switches their plugins (on Kiln OS use Settings > Printer > Plugins)"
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

if [ "$PLATFORM" = paxx ]; then
    [ "$(id -u)" = 0 ] || die "run this as root on the U1"
    COMPONENTS=/home/lava/moonraker/moonraker/components
    COMPONENT="$COMPONENTS/paxx_settings.py"
    CFG="$CONFIG_REAL/extended/moonraker/90_helix_plugin_manager.cfg"
    [ -d "$COMPONENTS" ] || die "$COMPONENTS not found"
    CHANGED=no
    if [ "$(readlink "$COMPONENT" 2>/dev/null || true)" != "$REPO/paxx/paxx_settings.py" ]; then
        ln -sfn "$REPO/paxx/paxx_settings.py" "$COMPONENT"
        CHANGED=yes
    fi
    if [ ! -f "$CFG" ]; then
        mkdir -p "$(dirname "$CFG")"
        printf '%s
' "# Helix Plugins Manager for HelixScreen: Firmware Config settings on the screen."             "# Removed by $REPO/uninstall.sh." "[paxx_settings]" > "$CFG"
        chown lava:lava "$CFG" 2>/dev/null || true
        CHANGED=yes
    fi
    # Firmware Config action that runs plugins' update.sh as root (the
    # screen's Updates tab). Firmware Config reads its files at start.
    FUNCTIONS_DIR=/usr/local/share/firmware-config/functions
    ACTIONS=30_actions_helix_plugin_updates.yaml
    if [ -d "$FUNCTIONS_DIR" ]; then
        if ! cmp -s "$REPO/paxx/$ACTIONS" "$FUNCTIONS_DIR/$ACTIONS"; then
            install -m 644 "$REPO/paxx/$ACTIONS" "$FUNCTIONS_DIR/$ACTIONS"
            msg "added Firmware Config > Actions > Plugins > Update plugins; restarting Firmware Config"
            /etc/init.d/S99firmware-config restart >/dev/null 2>&1 || msg "restart Firmware Config yourself: /etc/init.d/S99firmware-config restart"
        fi
    else
        msg "no Firmware Config functions folder: the Updates tab can't run updates"
    fi
    if [ "$CHANGED" = yes ]; then
        msg "restarting Moonraker for the paxx_settings component"
        /etc/init.d/S61moonraker restart >/dev/null 2>&1 || msg "restart Moonraker yourself: /etc/init.d/S61moonraker restart"
    fi
fi

# The same manager as a web page, served by the printer's own Moonraker
# (moonraker/). The screen plugin works without it, so a failure here doesn't
# stop the install.
PAGE="http://<printer>/server/helix_plugins/page"
WEB_CONF=helix-plugins-web.conf
WEB=
case "$PLATFORM" in
    zmod)
        WEB=$(sh "$REPO/moonraker/zmod.sh" install) || WEB=failed
        ;;
    flsun|hydrakit)
        ln -sfn "$REPO/moonraker/$WEB_CONF" "$CONFIG_REAL/$WEB_CONF"
        WEB=$(sh "$REPO/moonraker/link.sh" install "$HOME/moonraker" "$CONFIG_REAL/moonraker.conf" "$WEB_CONF") || WEB=failed
        ;;
    paxx)
        WEB=$(sh "$REPO/moonraker/link.sh" install /home/lava/moonraker "$CFG" "$REPO/moonraker/$WEB_CONF") || WEB=failed
        ;;
esac
case "$WEB" in
    '') ;;
    failed) msg "the web page was not added (the screen plugin works without it)" ;;
    *changed)
        case "$PLATFORM" in
            flsun|hydrakit) restart_moonraker sudo -n systemctl restart moonraker ;;
            paxx) restart_moonraker /etc/init.d/S61moonraker restart ;;
            *) msg "the web page starts when Moonraker restarts (reboot, or restart Moonraker in Mainsail or Fluidd)" ;;
        esac
        msg "web page: $PAGE"
        ;;
    *) msg "web page: $PAGE" ;;
esac
msg "installed ($PLATFORM). Turn it on in HelixScreen: Settings > Plugins > Helix Plugins Manager"
