# Helix Plugins Manager's web page, served by the printer: web/index.html at
# /server/helix_plugins/page, and a "Printer plugins" entry in Mainsail's
# sidebar (config/.theme/navi.json).
#
# The page does the work itself, through Moonraker's own API. This component
# only serves it, and reads the file for each request, so an updated page
# needs no Moonraker restart. Under /server/ the web interfaces' service
# workers leave it alone, and the printer's nginx passes it on already.
#
# [helix_plugins_web]
# sidebar_link: True
#   False: no entry in Mainsail's sidebar (and an existing one is removed).
#
# This file may be distributed under the terms of the GNU GPLv3 license.
import json
import logging
import os
import subprocess

LOG = "helix_plugins_web:"
PLUGIN_DIR = os.path.dirname(os.path.dirname(os.path.dirname(os.path.realpath(__file__))))
PAGE = os.path.join(PLUGIN_DIR, "web", "index.html")
PAGE_PATH = "/server/helix_plugins/page"
NAVI_TITLE = "Printer plugins"
# mdi-puzzle
NAVI_ICON = ("M20.5,11H19V7C19,5.89 18.1,5 17,5H13V3.5A2.5,2.5 0 0,0 10.5,1A2.5,2.5 0 0,0 "
             "8,3.5V5H4A2,2 0 0,0 2,7V10.8H3.5C5,10.8 6.2,12 6.2,13.5C6.2,15 5,16.2 3.5,16.2H2V20"
             "A2,2 0 0,0 4,22H7.8V20.5C7.8,19 9,17.8 10.5,17.8C12,17.8 13.2,19 13.2,20.5V22H17A2,2 "
             "0 0,0 19,20V16H20.5A2.5,2.5 0 0,0 23,13.5A2.5,2.5 0 0,0 20.5,11Z")
MISSING = ("<!doctype html><meta charset=\"utf-8\"><title>Printer plugins</title>"
           "<p>The page (%s) is missing: reinstall Helix Plugins Manager.</p>")


def sidebar_entry(config_dir, want):
    """Adds (or, want False, removes) the entry in Mainsail's
    config/.theme/navi.json, keeping the others. .theme may be a theme
    plugin's folder (FF_Themes): navi.json then stays out of that repo's
    git status (.git/info/exclude), unless the theme tracks its own
    navi.json, which is left alone. Returns what it did, "" if nothing."""
    theme = os.path.join(config_dir, ".theme")
    if not os.path.isdir(theme):
        if not want:
            return ""
        os.makedirs(theme, exist_ok=True)
    real = os.path.realpath(theme)
    navi = os.path.join(real, "navi.json")
    repo, d = "", real
    while d and d != os.path.dirname(d):
        if os.path.isdir(os.path.join(d, ".git")):
            repo = d
            break
        d = os.path.dirname(d)
    rel = os.path.relpath(navi, repo).replace(os.sep, "/") if repo else ""
    if repo:
        try:
            tracked = subprocess.run(["git", "-C", repo, "ls-files", "--error-unmatch", rel],
                                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0
        except OSError:
            tracked = False
        if tracked:
            return "%s belongs to the theme in %s; sidebar link not changed" % (rel, repo)
    entries = []
    if os.path.exists(navi):
        try:
            with open(navi, encoding="utf-8") as f:
                entries = json.load(f)
        except (OSError, ValueError) as e:
            return "navi.json unreadable (%s); sidebar link not changed" % e
        if not isinstance(entries, list):
            return "navi.json isn't a list; sidebar link not changed"
    others = [e for e in entries
              if not (isinstance(e, dict) and str(e.get("href", "")).startswith(PAGE_PATH))]
    new = others + ([{"title": NAVI_TITLE, "href": PAGE_PATH, "target": "_blank",
                      "position": 87, "icon": NAVI_ICON}] if want else [])
    if new == entries or (not new and not os.path.exists(navi)):
        return ""
    if new:
        tmp = navi + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(new, f, indent=2)
            f.write("\n")
        os.replace(tmp, navi)
    else:
        os.remove(navi)
    if repo and want:
        exclude = os.path.join(repo, ".git", "info", "exclude")
        os.makedirs(os.path.dirname(exclude), exist_ok=True)
        lines = []
        if os.path.exists(exclude):
            with open(exclude, encoding="utf-8") as f:
                lines = f.read().splitlines()
        if "/" + rel not in lines:
            with open(exclude, "a", encoding="utf-8") as f:
                f.write(("" if not lines or lines[-1] == "" else "\n") + "/" + rel + "\n")
    return "Mainsail sidebar link %s %s" % ("added to" if want else "removed from", navi)


class HelixPluginsWeb:
    def __init__(self, config):
        self.server = config.get_server()
        sidebar_link = config.getboolean("sidebar_link", True)
        try:
            # The page holds no secrets; what it does goes through endpoints
            # that check the login themselves.
            self.server.register_endpoint(
                PAGE_PATH, ["GET"], self._ep_page, transports=["http"], wrap_result=False,
                content_type="text/html; charset=UTF-8", auth_required=False)
        except TypeError:
            # Moonraker before 0.9 can't serve a page from a component.
            logging.info("%s this Moonraker can't serve the page", LOG)
            sidebar_link = False
        try:
            config_dir = self.server.lookup_component("file_manager").get_directory("config")
            done = sidebar_entry(config_dir, sidebar_link) if config_dir else ""
            if done:
                logging.info("%s %s", LOG, done)
        except Exception as e:
            logging.info("%s sidebar link: %s", LOG, e)

    async def _ep_page(self, web_request):
        try:
            with open(PAGE, encoding="utf-8") as f:
                return f.read()
        except OSError:
            return MISSING % PAGE


def load_component(config):
    return HelixPluginsWeb(config)


if __name__ == "__main__":
    # The uninstallers (moonraker/link.sh): python3 helix_plugins_web.py
    # remove-sidebar CONFIG_DIR
    import sys
    if len(sys.argv) != 3 or sys.argv[1] != "remove-sidebar":
        sys.exit("usage: helix_plugins_web.py remove-sidebar CONFIG_DIR")
    result = sidebar_entry(sys.argv[2], False)
    if result:
        print("helix-plugin-manager: %s" % result)
