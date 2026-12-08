#!/bin/bash
# Install or update Helix Plugins Manager for HelixScreen on the Snapmaker U1
# (paxx12's Extended Firmware, HelixScreen screen). The U1 has no git and
# its Moonraker has no update manager, so this downloads the code from
# GitHub, puts it in place of the installed copy and runs install.sh again.
# As root:
#
#   First install:
#     curl -fsSL https://raw.githubusercontent.com/DIEHARDave/helix-plugin-manager/main/paxx/update.sh | bash
#   Update:
#     bash /home/lava/printer_data/helix-plugin-manager/paxx/update.sh
#
# Channels:
#   release (default)  the newest release (vX.Y.Z tag; GitHub's "latest",
#                      which leaves drafts and pre-releases out)
#   main               the newest commit on main: work not released yet
#
#   CHANNEL=main bash .../update.sh      or      bash .../update.sh main
#
# FORCE=1 installs again even when that version is already installed.
# The plugin's settings live in HelixScreen's settings.json, not in this
# folder, and stay. If install.sh fails, the previous copy is put back.

set -e

REPO=DIEHARDave/helix-plugin-manager
NAME=helix-plugin-manager
DEFAULT_DIR=/home/lava/printer_data/$NAME
STAMP=.installed_version
MOONRAKER=http://127.0.0.1:7125

msg() { printf '\033[1;32m==>\033[0m %s\n' "$*"; }
die() { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

fetch() { curl -fsSL -m 60 "$@"; }

# The screen copies a plugin's files only when it connects to Moonraker or
# when a file changes under config/helixscreen/plugins/. An update changes
# files behind the link, so make and remove an empty folder there.
sync_screen() {
    local p="config/helixscreen/plugins/.sync"
    curl -s -m 10 -X POST "${MOONRAKER}/server/files/directory?path=${p}" > /dev/null 2>&1 || true
    curl -s -m 10 -X DELETE "${MOONRAKER}/server/files/directory?path=${p}&force=true" > /dev/null 2>&1 || true
}

main() {
    local channel="${1:-${CHANNEL:-release}}"
    [ "$(id -u)" -eq 0 ] || die "run as root"
    command -v curl > /dev/null || die "curl missing"
    [ -f /usr/local/bin/firmware-config.py ] || die "this is for the Snapmaker U1 with paxx12's Extended Firmware"

    # Run from an installed copy: update that one. Piped from curl: the
    # default folder.
    local repo_dir="$DEFAULT_DIR" here=""
    case "${BASH_SOURCE[0]:-}" in
        */*) here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." 2> /dev/null && pwd)" ;;
    esac
    [ -n "$here" ] && [ -f "${here}/plugin-manager/manifest.json" ] && repo_dir="$here"
    # Leave the folder this ran from: the swap deletes it, and a service
    # restarted from a deleted folder fails os.getcwd() (pushraker's Apprise
    # did, 2026-12-06).
    cd / || die "cannot cd /"

    local state
    state=$(curl -s -m 5 "${MOONRAKER}/printer/objects/query?print_stats=state" 2> /dev/null \
        | sed -n 's/.*"state": *"\([a-z]*\)".*/\1/p')
    case "$state" in
        printing|paused) die "a print is $state; run this when the printer is idle" ;;
    esac

    local version url
    case "$channel" in
        release)
            version=$(fetch "https://api.github.com/repos/${REPO}/releases/latest" \
                | sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' | head -n 1)
            [ -n "$version" ] || die "could not read the latest release from GitHub"
            url="https://github.com/${REPO}/archive/refs/tags/${version}.tar.gz"
            ;;
        main)
            local sha
            sha=$(fetch -H "Accept: application/vnd.github.sha" \
                "https://api.github.com/repos/${REPO}/commits/main")
            case "$sha" in
                [0-9a-f]*) ;;
                *) die "could not read main's newest commit from GitHub" ;;
            esac
            version="main@${sha:0:7}"
            url="https://github.com/${REPO}/archive/${sha}.tar.gz"
            ;;
        *) die "unknown channel '$channel' (use release or main)" ;;
    esac

    local installed=""
    [ -f "${repo_dir}/${STAMP}" ] && installed=$(cat "${repo_dir}/${STAMP}")
    if [ "$installed" = "$version" ] && [ "${FORCE:-0}" != 1 ]; then
        msg "Already on ${version}. FORCE=1 installs it again."
        exit 0
    fi
    if [ -d "$repo_dir" ]; then
        msg "Updating ${installed:-this copy} to ${version}"
    else
        msg "Installing ${version} in ${repo_dir}"
    fi

    # Unpack next to the folder (same file system) so the swap is two renames.
    local new old
    new="${repo_dir}.new"
    old="${repo_dir}.old"
    rm -rf "$new" "$old"
    mkdir -p "$new"
    trap 'rm -rf "'"$new"'"' EXIT

    msg "Downloading ${url}"
    fetch "$url" | tar -xz -C "$new" || die "download or unpack failed"
    local top
    top=$(find "$new" -mindepth 1 -maxdepth 1 -type d | head -n 1)
    [ -f "${top}/install.sh" ] && [ -f "${top}/plugin-manager/manifest.json" ] \
        && [ -f "${top}/paxx/paxx_settings.py" ] \
        || die "the download has no install.sh, plugin-manager/ or paxx/"
    echo "$version" > "${top}/${STAMP}"
    chown -R lava:lava "$top" 2> /dev/null || true

    # install.sh restarts Moonraker only when it makes the component link,
    # and an update keeps the link: restart it here when the component
    # changed.
    local comp_before=""
    [ -f "${repo_dir}/paxx/paxx_settings.py" ] && comp_before=$(md5sum < "${repo_dir}/paxx/paxx_settings.py")

    msg "Swapping in the new copy"
    [ -d "$repo_dir" ] && mv "$repo_dir" "$old"
    mv "$top" "$repo_dir"
    sync

    if sh "${repo_dir}/install.sh"; then
        rm -rf "$old"
        if [ -n "$comp_before" ] && [ "$comp_before" != "$(md5sum < "${repo_dir}/paxx/paxx_settings.py")" ]; then
            msg "Restarting Moonraker for the new paxx_settings component"
            /etc/init.d/S61moonraker restart > /dev/null 2>&1 \
                || msg "restart Moonraker yourself: /etc/init.d/S61moonraker restart"
        else
            sync_screen
        fi
        msg "Helix Plugins Manager ${version} installed. The screen loads it within a minute or two."
    else
        printf '\033[1;31mERROR:\033[0m %s\n' "install.sh failed; putting ${installed:-the previous copy} back" >&2
        rm -rf "$repo_dir"
        if [ -d "$old" ]; then
            mv "$old" "$repo_dir"
            sync
            sh "${repo_dir}/install.sh" || true
        fi
        exit 1
    fi
}

# Everything runs from main(): bash has read the whole script before the
# folder that holds it is moved.
main "$@"
exit $?
