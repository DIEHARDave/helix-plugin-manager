"""The web page on the printer: moonraker/link.sh on a made-up Moonraker
folder, and the component with a stand-in server. Needs sh, so Linux or macOS
(on Windows: WSL). Run: python3 tests/test_printer_page.py"""
import asyncio
import hashlib
import importlib.util
import json
import pathlib
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
COMPONENT = ROOT / "moonraker/components/helix_plugins_web.py"
spec = importlib.util.spec_from_file_location("helix_plugins_web", COMPONENT)
web = importlib.util.module_from_spec(spec)
spec.loader.exec_module(web)
OTHER = {"title": "Other", "href": "/other", "target": "_blank"}


class Base(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = pathlib.Path(tmp.name)
        self.config = self.tmp / "config"
        (self.config / ".theme").mkdir(parents=True)
        self.navi = self.config / ".theme/navi.json"


class Link(Base):
    def setUp(self):
        super().setUp()
        self.moon = self.tmp / "moonraker"
        (self.moon / "moonraker/components").mkdir(parents=True)
        (self.moon / ".git/info").mkdir(parents=True)
        self.conf = self.config / "moonraker.conf"
        self.conf.write_text("[server]\nport: 7125")     # no newline at the end
        self.target = self.moon / "moonraker/components/helix_plugins_web.py"

    def run_link(self, action, *more, ok=True):
        r = subprocess.run(["sh", str(ROOT / "moonraker/link.sh"), action, str(self.moon),
                            str(self.conf), "hpw.conf", *more], capture_output=True, text=True)
        self.assertEqual(r.returncode == 0, ok, r.stderr)
        return r.stdout.strip().splitlines()

    def test_install_twice_then_remove(self):
        self.assertEqual(self.run_link("install")[-1], "changed")
        self.assertEqual(self.target.resolve(), COMPONENT)
        self.assertEqual(self.conf.read_text(), "[server]\nport: 7125\n[include hpw.conf]\n")
        self.assertNotEqual(self.run_link("install")[-1], "changed")
        self.assertEqual(self.conf.read_text().count("[include hpw.conf]"), 1)
        exclude = (self.moon / ".git/info/exclude").read_text()
        self.assertEqual(exclude, "/moonraker/components/helix_plugins_web.py\n")
        web.sidebar_entry(str(self.config), True)
        self.assertEqual(self.run_link("remove", str(self.config))[-1], "changed")
        self.assertFalse(self.target.is_symlink())
        self.assertEqual(self.conf.read_text(), "[server]\nport: 7125\n")
        self.assertFalse(self.navi.exists())

    def test_someone_elses_file_stays(self):
        self.target.write_text("mine")
        self.run_link("install", ok=False)
        self.run_link("remove", str(self.config))
        self.assertEqual(self.target.read_text(), "mine")


class Sidebar(Base):
    def test_keeps_the_others(self):
        self.navi.write_text(json.dumps([OTHER]))
        self.assertIn("added", web.sidebar_entry(str(self.config), True))
        self.assertEqual(web.sidebar_entry(str(self.config), True), "")
        self.assertEqual([e["href"] for e in json.loads(self.navi.read_text())],
                         ["/other", web.PAGE_PATH])
        web.sidebar_entry(str(self.config), False)
        self.assertEqual(json.loads(self.navi.read_text()), [OTHER])

    def test_broken_file_stays(self):
        self.navi.write_text("[{} {}]")
        self.assertIn("unreadable", web.sidebar_entry(str(self.config), True))
        self.assertEqual(self.navi.read_text(), "[{} {}]")


INDEX = "<html><head><title>fluidd</title>%s</head><body></body></html>\n"
OTHER_TAG = '<!-- zmod_update_all --><script src="/zmod_update_all.js?v=1" defer></script>'
SW = 'x([{"revision":"%s","url":"index.html"},{"revision":null,"url":"assets/a.js"}])'


class FluiddBase(Base):
    def setUp(self):
        super().setUp()
        self.fluidd = self.tmp / "fluidd"
        self.fluidd.mkdir()
        self.unpack()
        for name in ("FLUIDD_ZMOD", "FLUIDD_HOME"):
            self.addCleanup(setattr, web, name, getattr(web, name))
        web.FLUIDD_ZMOD = str(self.fluidd)
        web.FLUIDD_HOME = str(self.tmp / "none")

    def unpack(self, tags=""):
        (self.fluidd / "index.html").write_text(INDEX % tags)
        (self.fluidd / "sw.js").write_text(SW % "0123abcd")

    def index(self):
        return (self.fluidd / "index.html").read_text()


class Fluidd(FluiddBase):
    def test_add_twice_then_remove(self):
        self.unpack(OTHER_TAG)
        self.assertIn("added", web.fluidd_entry(str(self.fluidd), True))
        self.assertEqual(self.index(), INDEX % (OTHER_TAG + web.MENU_TAG))
        rev = hashlib.md5(self.index().encode()).hexdigest()
        self.assertEqual((self.fluidd / "sw.js").read_text(), SW % rev)
        self.assertEqual(web.fluidd_entry(str(self.fluidd), True), "")
        self.assertIn("removed", web.fluidd_entry(str(self.fluidd), False))
        self.assertEqual(self.index(), INDEX % OTHER_TAG)
        self.assertEqual(web.fluidd_entry(str(self.fluidd), False), "")
        self.assertEqual(sorted(p.name for p in self.fluidd.iterdir()), ["index.html", "sw.js"])

    def test_no_fluidd(self):
        self.assertEqual(web.fluidd_entry(str(self.tmp / "none"), True), "")


class Server:
    def __init__(self, config_dir, old=False):
        self.config_dir, self.old, self.endpoints = config_dir, old, {}
        self.events = {}

    def register_event_handler(self, event, callback):
        self.events[event] = callback

    def register_endpoint(self, path, types, callback, **options):
        if self.old and options:
            raise TypeError("unexpected keyword argument")
        self.endpoints[path] = (types, callback, options)

    def lookup_component(self, name):
        return self

    def get_directory(self, root):
        return self.config_dir

    # the config
    def get_server(self):
        return self

    def getboolean(self, name, default):
        return default


class Component(FluiddBase):
    def test_serves_the_page(self):
        server = Server(str(self.config))
        web.load_component(server)
        types, callback, options = server.endpoints["/server/helix_plugins/page"]
        self.assertEqual((types, options["wrap_result"]), (["GET"], False))
        self.assertEqual(asyncio.run(callback(None)), (ROOT / "web/index.html").read_text("utf-8"))
        self.assertTrue(self.navi.exists())
        types, callback, options = server.endpoints[web.MENU_PATH]
        self.assertEqual(asyncio.run(callback(None)), (ROOT / "web/fluidd-menu.js").read_text("utf-8"))

    def test_fluidd_update_gets_the_link_back(self):
        server = Server(str(self.config))
        web.load_component(server)
        self.assertIn(web.MENU_TAG, self.index())
        self.unpack()                       # a Fluidd update
        event = server.events["update_manager:update_response"]
        event({"application": "fluidd", "complete": False})
        self.assertNotIn(web.MENU_TAG, self.index())
        event({"application": "fluidd", "complete": True})
        self.assertIn(web.MENU_TAG, self.index())

    def test_fluidd_in_the_home_folder(self):
        web.FLUIDD_HOME, web.FLUIDD_ZMOD = web.FLUIDD_ZMOD, web.FLUIDD_HOME
        web.load_component(Server(str(self.config)))
        self.assertNotIn(web.MENU_TAG, self.index())    # another printer's ~/fluidd
        for name in web.KIT_FILES:
            self.unpack()
            (self.config / name).write_text("[plugins]\n")
            web.load_component(Server(str(self.config)))
            self.assertIn(web.MENU_TAG, self.index(), name)
            (self.config / name).unlink()

    def test_old_moonraker_gets_no_link(self):
        web.load_component(Server(str(self.config), old=True))
        self.assertFalse(self.navi.exists())
        self.assertNotIn(web.MENU_TAG, self.index())


if __name__ == "__main__":
    unittest.main()
