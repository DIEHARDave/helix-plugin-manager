# Helix Plugins Manager's web page, served by the printer: web/index.html at
# /server/helix_plugins/page, and a "Printer plugins" entry in Mainsail's
# sidebar (config/.theme/navi.json) and, on Zmod, DeltaKit and HydraKit, in
# Fluidd's (a script in its index.html).
#
# The page does the work itself, through Moonraker's own API. This component
# only serves it, and reads the file for each request, so an updated page
# needs no Moonraker restart. Under /server/ the web interfaces' service
# workers leave it alone, and the printer's nginx passes it on already.
#
# [helix_plugins_web]
# sidebar_link: True
#   False: no entry in Mainsail's or Fluidd's sidebar (and an existing one is
#   removed).
#
# This file may be distributed under the terms of the GNU GPLv3 license.
import hashlib
import json
import logging
import os
import re
import subprocess

LOG = "helix_plugins_web:"
PLUGIN_DIR = os.path.dirname(os.path.dirname(os.path.dirname(os.path.realpath(__file__))))
PAGE = os.path.join(PLUGIN_DIR, "web", "index.html")
PAGE_PATH = "/server/helix_plugins/page"
MENU = os.path.join(PLUGIN_DIR, "web", "fluidd-menu.js")
MENU_PATH = "/server/helix_plugins/fluidd-menu.js"
MENU_TAG = '<!-- helix_plugins --><script src="%s" defer></script>' % MENU_PATH
FLUIDD_ZMOD = "/root/fluidd"      # as Zmod's Moonraker sees it
FLUIDD_HOME = "~/fluidd"          # DeltaKit Updater's and HydraKit's
KIT_FILES = ("deltakit_plugins.cfg", "flsun_plugins.cfg", "hydrakit_plugins.cfg")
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


def _replace(path, text):
    tmp = path + ".hpm-tmp"
    with open(tmp, "w", encoding="utf-8", newline="") as f:
        f.write(text)
    os.chmod(tmp, os.stat(path).st_mode & 0o777)
    os.replace(tmp, path)


def fluidd_dir(config_dir):
    """Where this printer's Fluidd is: DeltaKit Updater and HydraKit, known by
    their plugin choices, keep it in the home folder."""
    if any(os.path.exists(os.path.join(config_dir, name)) for name in KIT_FILES):
        return os.path.expanduser(FLUIDD_HOME)
    return FLUIDD_ZMOD


def fluidd_entry(folder, want):
    """Adds (or, want False, removes) web/fluidd-menu.js in Fluidd's
    index.html. A Fluidd update replaces that file, so this runs again after
    each one. Browsers keep index.html until its revision in Fluidd's service
    worker (sw.js) changes, so that follows. Another plugin's script there
    (zmod_update_all) stays. Returns what it did, "" if nothing."""
    index = os.path.join(folder, "index.html")
    try:
        with open(index, encoding="utf-8", newline="") as f:
            html = f.read()
    except (FileNotFoundError, PermissionError):     # not this printer's
        return ""
    if want:
        if MENU_TAG in html:
            return ""
        new = html.replace("</head>", MENU_TAG + "</head>", 1)
    else:
        new = html.replace(MENU_TAG, "")
    if new == html:
        return ""
    _replace(index, new)
    sw = os.path.join(folder, "sw.js")
    if os.path.exists(sw):
        with open(sw, encoding="utf-8", newline="") as f:
            old = f.read()
        rev = hashlib.md5(new.encode()).hexdigest()
        text = re.sub(r'(\{"revision":")[0-9a-f]*(","url":"index\.html")', r"\g<1>%s\g<2>" % rev, old)
        if text != old:
            _replace(sw, text)
    return "Fluidd sidebar link %s %s" % ("added to" if want else "removed from", index)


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
            self.server.register_endpoint(
                MENU_PATH, ["GET"], self._ep_menu, transports=["http"], wrap_result=False,
                content_type="text/javascript; charset=UTF-8", auth_required=False)
        except TypeError:
            # Moonraker before 0.9 can't serve a page from a component.
            logging.info("%s this Moonraker can't serve the page", LOG)
            sidebar_link = False
        config_dir = ""
        try:
            config_dir = self.server.lookup_component("file_manager").get_directory("config")
            done = sidebar_entry(config_dir, sidebar_link) if config_dir else ""
            if done:
                logging.info("%s %s", LOG, done)
        except Exception as e:
            logging.info("%s sidebar link: %s", LOG, e)
        self.sidebar_link = sidebar_link
        self.fluidd = fluidd_dir(config_dir or "")
        self._fluidd()
        self.server.register_event_handler("update_manager:update_response", self._on_update)

    def _fluidd(self):
        try:
            done = fluidd_entry(self.fluidd, self.sidebar_link)
            if done:
                logging.info("%s %s", LOG, done)
        except Exception as e:
            logging.info("%s Fluidd sidebar link: %s", LOG, e)

    def _on_update(self, response):
        # Any finished update: it may have been Fluidd's.
        if self.sidebar_link and response.get("complete"):
            self._fluidd()

    async def _ep_menu(self, web_request):
        try:
            with open(MENU, encoding="utf-8") as f:
                return f.read()
        except OSError:
            return ""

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
    for result in (sidebar_entry(sys.argv[2], False), fluidd_entry(fluidd_dir(sys.argv[2]), False)):
        if result:
            print("helix-plugin-manager: %s" % result)
