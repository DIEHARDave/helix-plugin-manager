# Printer Plugins for HelixScreen: the Snapmaker U1 bridge.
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
# SPDX-License-Identifier: GPL-3.0-or-later

import json
import logging
import os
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


class PaxxSettings:
    def __init__(self, config: Any) -> None:
        self.server = config.get_server()
        self.eventloop = self.server.get_event_loop()
        self.proc: Optional[subprocess.Popen] = None
        self._register_endpoint("/server/paxx_settings/list", "GET",
                                self._ep_list)
        self._register_endpoint("/server/paxx_settings/set", "POST",
                                self._ep_set)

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


def load_component(config: Any) -> PaxxSettings:
    return PaxxSettings(config)
