#!/bin/sh
# The web page on Zmod: install.sh and uninstall.sh run it on the host
# (zmod.sh install|remove). Moonraker runs in Zmod's chroot, so the script
# reruns itself there and links the page into Moonraker (link.sh), with an
# [include] in mod_data/plugins.moonraker.conf. Moonraker loads it when it
# next starts: a reboot, or Restart Moonraker in Mainsail or Fluidd.

set -eu

ACTION=$1
NAME=helix-plugin-manager
# /opt/config is the config folder both on the host and in the chroot.
CHROOT_PLUGIN=/opt/config/mod_data/plugins/$NAME

if [ -z "${HPM_CHROOT:-}" ]; then
    # Zmod's environment: MOD, the chroot's root (none: Moonraker runs here).
    # Its scripts aren't written for set -eu.
    set +eu
    [ -f /opt/config/mod/.shell/0.sh ] && . /opt/config/mod/.shell/0.sh
    [ -f /usr/data/zmod/zmod/.shell/0.sh ] && . /usr/data/zmod/zmod/.shell/0.sh
    set -eu
    if [ -n "${MOD:-}" ] && [ -d "$MOD" ]; then
        unset LD_LIBRARY_PATH LD_PRELOAD
        exec chroot "$MOD" /bin/sh -c "HPM_CHROOT=1 /bin/sh $CHROOT_PLUGIN/moonraker/zmod.sh $ACTION"
    fi
fi

# Zmod 1.7+ keeps Moonraker in $DATA/zmod/moonraker, older ones in
# config/base/moonraker.
for dir in ${DATA:+"$DATA/zmod/moonraker"} /usr/data/zmod/moonraker /data/zmod/moonraker \
    /root/printer_data/config/base/moonraker /opt/config/base/moonraker; do
    if [ -d "$dir/components" ] || [ -d "$dir/moonraker/components" ]; then
        exec /bin/sh "$CHROOT_PLUGIN/moonraker/link.sh" "$ACTION" "$dir" \
            /opt/config/mod_data/plugins.moonraker.conf \
            "plugins/$NAME/moonraker/helix-plugins-web.conf" /opt/config
    fi
done
echo "$NAME: Zmod's Moonraker not found" >&2
exit 1
