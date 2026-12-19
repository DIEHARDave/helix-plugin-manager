# Helix Plugins Manager for HelixScreen: the Snapmaker U1 bridge.
#
# A Moonraker component for paxx12's Extended Firmware. Its Firmware Config
# page (firmware-config.py, 127.0.0.1:9091) turns the firmware's extras on
# and off; HelixScreen's Lua plugins can't reach that port, so this passes
# two calls through:
#
#   GET  /server/paxx_settings/list   the settings the screen may change
#   POST /server/paxx_settings/set    id=<setting> value=<option>
#
# A change runs Firmware Config's own script for that option, the same as
# the web page. Many of them restart Klipper or Moonraker (this component
# included), so the request is sent by a curl in its own session that
# outlives Moonraker, and its output goes to LOG. The screen follows the
# change through "job" in the list.
#
# Settings that could lock you out, take the screen away or touch the
# hardware are never listed or changed here (PROTECTED_*), nor options that
# need typed input (Spoolman host, chamber heater IP): use the Firmware
# Config web page for those.
#
# Plugin updates (the screen's Updates tab):
#
#   GET  /server/paxx_settings/updates  plugins in /home/lava/printer_data
#                                       with an update.sh, their installed
#                                       and latest versions, the last update
#   POST /server/paxx_settings/update   name=<plugin|all> channel=<release|main|remove>
#
# Plugins that can be installed and removed are the catalog's U1 entries
# (helix-plugin-manager's catalog.json on GitHub, printer.u1 = folder name);
# "updates" lists them under "catalog". The action's runner checks the
# same catalog itself, as root.
#
# The update scripts need root and Moonraker runs as lava, so an update goes
# through Firmware Config's "helix-plugin-update" action
# (30_actions_helix_plugin_updates.yaml, copied by install.sh), with the
# plugin and channel in UPD_REQUEST. The action runs them detached and
# reports in UPD_DIR.
#
# SPDX-License-Identifier: GPL-3.0-or-later

import json
import logging
import os
import re
import subprocess
import time
import urllib.parse
import urllib.request
from typing import Any, Dict, List, Optional

API = "http://127.0.0.1:9091"
LOG = "/tmp/paxx_settings.log"
STATE = "/tmp/paxx_settings.json"
# remote_access: SSH, VPN, cloud and web authentication.
# troubleshooting: the toolhead thermistor/MCU bypasses.
PROTECTED_GROUPS = ("remote_access", "troubleshooting")
PROTECTED_IDS = (
    "firmware-config",           # turning it off removes the web page
    "gui",                       # Snapmaker's screen instead of HelixScreen
    "firmware-upgrade-channel",
    "ssh", "authorization", "vpn", "cloud",
)
JOB_TIMEOUT = 900  # seconds: curl gives up after this

# ---- plugin updates
PRINTER_DATA = "/home/lava/printer_data"
UPDATE_SCRIPTS = ("snapmaker_u1/update.sh", "paxx/update.sh")
UPD_ACTION = "helix-plugin-update"
UPD_REQUEST = "/tmp/helix_plugin_update.request"
# The catalog: its U1 entries are the plugins that can be installed and
# removed (the action's runner reads the same file).
CATALOG_URL = ("https://raw.githubusercontent.com/DIEHARDave/"
               "helix-plugin-manager/main/catalog.json")
CATALOG_TTL = 600  # seconds the catalog is kept
REPO_ONLY_RE = re.compile(r"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$")
SCRIPT_RE = re.compile(r"^[A-Za-z0-9_][A-Za-z0-9_/.-]*\.sh$")
UPD_DIR = "/run/helix-plugin-update"
STAMP = ".installed_version"
NAME_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$")
REPO_RE = re.compile(r"^REPO=([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)\s*$", re.M)
ANSI_RE = re.compile(r"\x1b\[[0-9;]*m")
TITLES = {
    "lanetag-klipper": "LaneTag for Klipper",
    "printwarden-klipper": "PrintWarden",
    "helix-plugin-manager": "Helix Plugins Manager",
}
LATEST_TTL = 1800  # seconds a GitHub "latest release" answer is kept
# The Updates tab's channel (release or main). Outside the plugin folder,
# which an update replaces.
CHANNEL_FILE = os.path.join(PRINTER_DATA, ".helix_plugin_update_channel")


class PaxxSettings:
    def __init__(self, config: Any) -> None:
        self.server = config.get_server()
        self.eventloop = self.server.get_event_loop()
        self.proc: Optional[subprocess.Popen] = None
        # repo -> (time asked, tag or None)
        self.latest: Dict[str, Any] = {}
        # (time read, {name: entry}) of the catalog's U1 plugins
        self.catalog: Any = (0.0, {})
        self._register_endpoint("/server/paxx_settings/list", "GET",
                                self._ep_list)
        self._register_endpoint("/server/paxx_settings/set", "POST",
                                self._ep_set)
        self._register_endpoint("/server/paxx_settings/updates", "GET",
                                self._ep_updates)
        self._register_endpoint("/server/paxx_settings/update", "POST",
                                self._ep_update)
        self._register_endpoint("/server/paxx_settings/channel", "POST",
                                self._ep_channel)

    def _register_endpoint(self, path: str, method: str, cb: Any) -> None:
        try:
            from ..common import RequestType
            self.server.register_endpoint(path, RequestType[method], cb)
        except ImportError:
            self.server.register_endpoint(path, [method], cb)

    # ------------------------------------------------------------ reading

    @staticmethod
    def _fetch() -> Dict[str, Any]:
        # Firmware Config runs each setting's get command: a second or two.
        with urllib.request.urlopen(API + "/api/settings", timeout=30) as r:
            return json.loads(r.read().decode("utf-8"))

    @staticmethod
    def _items(data: Dict[str, Any]) -> List[Dict[str, Any]]:
        items = []
        for gkey, group in data.items():
            if gkey in PROTECTED_GROUPS or not isinstance(group, dict):
                continue
            for it in group.get("items", []):
                sid = it.get("id")
                if not sid or sid in PROTECTED_IDS or it.get("hidden"):
                    continue
                opts = it.get("options") or {}
                if any(o.get("inputs") for o in opts.values()):
                    continue  # typed input: the web page only
                options = [{"value": k, "label": o.get("label", k),
                            "confirm": o.get("confirm") or ""}
                           for k, o in opts.items() if not o.get("hidden")]
                if len(options) < 2:
                    continue
                items.append({
                    "id": sid, "label": it.get("label", sid),
                    "description": it.get("description") or "",
                    "group": gkey, "group_label": group.get("label", gkey),
                    "current": it.get("current", ""), "options": options,
                })
        return items

    def _job(self) -> Dict[str, Any]:
        """The last change: running, or how it ended (from LOG)."""
        try:
            with open(STATE) as f:
                job = json.load(f)
        except (OSError, ValueError):
            return {}
        running = False
        if self.proc is not None and self.proc.pid == job.get("pid"):
            running = self.proc.poll() is None
        else:
            # Started before a Moonraker restart: init reaps it, so a live
            # /proc entry that is still curl means it's still running.
            try:
                with open("/proc/%d/cmdline" % int(job.get("pid", 0)),
                          "rb") as f:
                    running = b"curl" in f.read()
            except (OSError, ValueError):
                running = False
        job["running"] = running
        if not running:
            tail = ""
            try:
                with open(LOG, "rb") as f:
                    f.seek(0, os.SEEK_END)
                    f.seek(max(0, f.tell() - 4096))
                    tail = f.read().decode("utf-8", "replace")
            except OSError:
                pass
            if "SUCCESS:" in tail:
                job["result"] = "ok"
            else:
                job["result"] = "error"
                lines = [ln for ln in tail.splitlines() if ln.strip()
                         and not ln.startswith("=")]
                job["error"] = lines[-1][:200] if lines else "no answer"
        return job

    async def _ep_list(self, web_request: Any) -> Dict[str, Any]:
        try:
            data = await self.eventloop.run_in_thread(self._fetch)
        except Exception as e:
            raise self.server.error(
                "Firmware Config is not answering: %s" % e, 503)
        return {"items": self._items(data), "job": self._job()}

    # ------------------------------------------------------------ changing

    async def _printing(self) -> bool:
        try:
            kapis = self.server.lookup_component("klippy_apis")
            res = await kapis.query_objects({"print_stats": ["state"]})
            return res.get("print_stats", {}).get("state") in (
                "printing", "paused")
        except Exception:
            return False  # Klipper down: nothing is printing

    async def _ep_set(self, web_request: Any) -> Dict[str, Any]:
        sid = web_request.get_str("id")
        value = web_request.get_str("value")
        if sid in PROTECTED_IDS:
            raise self.server.error(
                "%s can't be changed from the screen: use Firmware Config "
                "in the web UI" % sid, 403)
        if self._job().get("running"):
            raise self.server.error("Another change is still running", 409)
        if self._update_job().get("running"):
            raise self.server.error("A plugin update is still running", 409)
        if await self._printing():
            raise self.server.error(
                "Not while a print is running: the change may restart "
                "Klipper", 409)
        try:
            data = await self.eventloop.run_in_thread(self._fetch)
        except Exception as e:
            raise self.server.error(
                "Firmware Config is not answering: %s" % e, 503)
        item = next((i for i in self._items(data) if i["id"] == sid), None)
        if item is None:
            raise self.server.error(
                "%s can't be changed from the screen" % sid, 403)
        opt = next((o for o in item["options"] if o["value"] == value), None)
        if opt is None:
            raise self.server.error("%s has no option %s" % (sid, value), 400)
        if item["current"] == value:
            return {"id": sid, "value": value, "changed": False}
        url = "%s/api/settings/%s/%s" % (
            API, urllib.parse.quote(sid, safe=""),
            urllib.parse.quote(value, safe=""))
        with open(LOG, "wb") as out:
            # Its own session: the option's script may restart Moonraker.
            self.proc = subprocess.Popen(
                ["curl", "-sS", "-N", "-m", str(JOB_TIMEOUT), "-X", "POST",
                 url], stdin=subprocess.DEVNULL, stdout=out,
                stderr=subprocess.STDOUT, start_new_session=True,
                close_fds=True)
        with open(STATE, "w") as f:
            json.dump({"pid": self.proc.pid, "id": sid, "value": value,
                       "label": item["label"], "option": opt["label"],
                       "started": time.time()}, f)
        logging.info("paxx_settings: %s -> %s (pid %d)", sid, value,
                     self.proc.pid)
        return {"id": sid, "value": value, "changed": True}

    # ------------------------------------------------------ plugin updates

    @staticmethod
    def _plugins() -> List[Dict[str, Any]]:
        """Plugins kept in PRINTER_DATA/<name>/ with an update.sh."""
        found = []
        try:
            names = sorted(os.listdir(PRINTER_DATA))
        except OSError:
            return found
        for name in names:
            path = os.path.join(PRINTER_DATA, name)
            if (not NAME_RE.match(name) or name.endswith((".new", ".old"))
                    or not os.path.isdir(path)):
                continue
            script = next((s for s in UPDATE_SCRIPTS
                           if os.path.isfile(os.path.join(path, s))), None)
            if script is None:
                continue
            repo = ""
            try:
                with open(os.path.join(path, script)) as f:
                    m = REPO_RE.search(f.read(8192))
                    repo = m.group(1) if m else ""
            except OSError:
                pass
            installed = ""
            try:
                with open(os.path.join(path, STAMP)) as f:
                    installed = f.read().strip()[:64]
            except OSError:
                pass
            found.append({"name": name, "title": TITLES.get(name, name),
                          "repo": repo, "script": script,
                          "installed": installed})
        return found

    def _catalog_u1(self) -> Dict[str, Dict[str, Any]]:
        """The catalog's U1 plugins, name -> entry; kept CATALOG_TTL. Checked
        as the runner checks them: plain names, owner/repo, a .sh script."""
        now = time.time()
        if now - self.catalog[0] < CATALOG_TTL:
            return self.catalog[1]
        found: Dict[str, Dict[str, Any]] = {}
        try:
            req = urllib.request.Request(
                CATALOG_URL, headers={"User-Agent": "helix-plugin-manager"})
            with urllib.request.urlopen(req, timeout=15) as r:
                cat = json.loads(r.read().decode("utf-8"))
            for k in cat.get("plugins", []) if cat.get("format") == 1 else []:
                p = k.get("printer") if isinstance(k, dict) else None
                n = p.get("u1") if isinstance(p, dict) else None
                repo = k.get("repo", "")
                script = k.get("u1_script", "snapmaker_u1/update.sh")
                if (isinstance(n, str) and NAME_RE.match(n)
                        and isinstance(repo, str) and REPO_ONLY_RE.match(repo)
                        and isinstance(script, str) and SCRIPT_RE.match(script)
                        and ".." not in script):
                    found[n] = {"name": n, "id": k.get("id", n),
                                "title": k.get("title") or n, "repo": repo,
                                "about": k.get("about", ""),
                                "listed": k.get("community") is not False}
        except Exception as e:
            logging.info("paxx_settings: catalog: %s", e)
            # Not kept as long: try again in a minute.
            self.catalog = (now - CATALOG_TTL + 60, self.catalog[1])
            return self.catalog[1]
        self.catalog = (now, found)
        return found

    def _latest(self, repo: str) -> Optional[str]:
        """The newest release tag on GitHub, kept for LATEST_TTL."""
        now = time.time()
        hit = self.latest.get(repo)
        if hit is not None and now - hit[0] < LATEST_TTL:
            return hit[1]
        tag = None
        try:
            req = urllib.request.Request(
                "https://api.github.com/repos/%s/releases/latest" % repo,
                headers={"Accept": "application/vnd.github+json",
                         "User-Agent": "helix-plugin-manager"})
            with urllib.request.urlopen(req, timeout=8) as r:
                tag = json.loads(r.read().decode("utf-8")).get("tag_name")
        except Exception as e:
            logging.info("paxx_settings: latest release of %s: %s", repo, e)
            # Not kept as long: try again in a few minutes.
            self.latest[repo] = (now - LATEST_TTL + 300, None)
            return None
        self.latest[repo] = (now, tag)
        return tag

    @staticmethod
    def _update_job() -> Dict[str, Any]:
        """The last plugin update, as the action's runner wrote it."""
        try:
            with open(os.path.join(UPD_DIR, "state.json")) as f:
                job = json.load(f)
        except (OSError, ValueError):
            return {}
        running = False
        if "rc" not in job:
            try:
                with open("/proc/%d/cmdline" % int(job.get("pid", 0)),
                          "rb") as f:
                    running = b"helix-plugin-update" in f.read()
            except (OSError, ValueError):
                running = False
        job["running"] = running
        if not running:
            job["result"] = "ok" if job.get("rc") == 0 else "error"
        # The last lines of the output, for the screen.
        try:
            with open(os.path.join(UPD_DIR, "log"), "rb") as f:
                f.seek(0, os.SEEK_END)
                f.seek(max(0, f.tell() - 4096))
                tail = ANSI_RE.sub("", f.read().decode("utf-8", "replace"))
            lines = [ln.strip() for ln in tail.splitlines() if ln.strip()]
            job["last_line"] = lines[-1][:200] if lines else ""
            errors = [ln for ln in lines if "ERROR" in ln]
            if errors and job.get("result") == "error":
                job["error"] = errors[-1][:200]
        except OSError:
            pass
        return job

    @staticmethod
    def _action_present() -> bool:
        with urllib.request.urlopen(API + "/api/actions", timeout=15) as r:
            groups = json.loads(r.read().decode("utf-8"))
        return any(it.get("id") == UPD_ACTION
                   for g in groups.values() if isinstance(g, dict)
                   for it in g.get("items", []))

    def _updates(self) -> Dict[str, Any]:
        plugins = self._plugins()
        cat = self._catalog_u1()
        for p in plugins:
            c = cat.get(p["name"])
            if c:
                p["title"], p["removable"] = c["title"], True
                p["repo"] = p["repo"] or c["repo"]
            else:
                p["removable"] = False
            latest = self._latest(p["repo"]) if p["repo"] else None
            p["latest"] = latest or ""
            inst = p["installed"]
            # A main@ install is newer than any release by choice, and a
            # local@ one has changes made on the printer: neither is offered
            # the release as an update (it would replace them).
            p["update"] = bool(latest) and inst != latest \
                and not inst.startswith(("main@", "local@"))
        try:
            ready = self._action_present()
            why = "" if ready else (
                "Firmware Config has no plugin update action: run "
                "helix-plugin-manager's install.sh again (as after a "
                "firmware update)")
        except Exception as e:
            ready, why = False, "Firmware Config is not answering: %s" % e
        have = {p["name"] for p in plugins}
        catalog = [dict(c, installed=c["name"] in have)
                   for c in cat.values()]
        return {"plugins": plugins, "catalog": catalog,
                "job": self._update_job(), "ready": ready, "why": why,
                "channel": self._channel()}

    @staticmethod
    def _channel() -> str:
        try:
            with open(CHANNEL_FILE) as f:
                ch = f.read().strip()
        except OSError:
            return "release"
        return ch if ch in ("release", "main") else "release"

    async def _ep_channel(self, web_request: Any) -> Dict[str, Any]:
        channel = web_request.get_str("channel")
        if channel not in ("release", "main"):
            raise self.server.error("Unknown channel %s" % channel, 400)
        with open(CHANNEL_FILE, "w") as f:
            f.write(channel + "\n")
        return {"channel": channel}

    async def _ep_updates(self, web_request: Any) -> Dict[str, Any]:
        return await self.eventloop.run_in_thread(self._updates)

    @staticmethod
    def _start_update(name: str, channel: str) -> str:
        with open(UPD_REQUEST, "w") as f:
            f.write("%s %s\n" % (name, channel))
        req = urllib.request.Request(
            "%s/api/action/%s" % (API, UPD_ACTION), data=b"", method="POST")
        with urllib.request.urlopen(req, timeout=60) as r:
            return r.read().decode("utf-8", "replace")

    async def _ep_update(self, web_request: Any) -> Dict[str, Any]:
        name = web_request.get_str("name")
        channel = web_request.get_str("channel", self._channel())
        if channel not in ("release", "main", "remove"):
            raise self.server.error("Unknown channel %s" % channel, 400)
        cat = await self.eventloop.run_in_thread(self._catalog_u1)
        if channel == "remove" and name not in cat:
            raise self.server.error(
                "%s is not in the catalog: it can't be removed from here"
                % name, 403)
        names = [p["name"] for p in self._plugins()]
        if name != "all" and name not in names and name not in cat:
            raise self.server.error("No plugin %s with an update.sh" % name,
                                    404)
        if self._update_job().get("running"):
            raise self.server.error("A plugin update is still running", 409)
        if self._job().get("running"):
            raise self.server.error(
                "A Firmware Config change is still running", 409)
        if await self._printing():
            raise self.server.error(
                "Not while a print is running: an update may restart "
                "Klipper", 409)
        try:
            out = await self.eventloop.run_in_thread(
                self._start_update, name, channel)
        except Exception as e:
            raise self.server.error(
                "Firmware Config is not answering: %s" % e, 503)
        if "SUCCESS:" not in out:
            lines = [ln for ln in out.splitlines() if ln.strip()
                     and not ln.startswith("=")]
            raise self.server.error(
                lines[-1][:200] if lines else "the update did not start", 500)
        logging.info("paxx_settings: plugin update %s (%s) started",
                     name, channel)
        return {"name": name, "channel": channel, "started": True}


def load_component(config: Any) -> PaxxSettings:
    return PaxxSettings(config)
