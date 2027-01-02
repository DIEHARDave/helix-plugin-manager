<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/logo/helix-plugin-manager-logo-dark.png">
    <img src="docs/logo/helix-plugin-manager-logo.png" alt="Helix Plugins Manager for HelixScreen" width="520">
  </picture>
</p>

# Helix Plugins Manager for HelixScreen

A HelixScreen screen plugin that lists the printer's plugins and turns them on or off from the touch screen.

![The plugin list on a Zmod AD5X](docs/screenshots/plugin-list-zmod.png)

The **Helix Plugins Manager** home tile, here on an FLSun T1, opens the list:

![The Helix Plugins Manager home tile on an FLSun T1](docs/screenshots/home-tile-t1.png)

It works with the printer's own plugin manager:

| Printer | Plugin manager | Turning a plugin on or off |
|---|---|---|
| Zmod (AD5M, AD5X, Creator 5 Pro) | Zmod | Runs Zmod's `ENABLE_PLUGIN NAME=<name>` / `DISABLE_PLUGIN NAME=<name>`, as if typed in the console. Zmod restarts Klipper after each change. |
| DeltaKit | [DeltaKit Updater](https://github.com/DIEHARDave/deltakit-updater) | Sets the plugin to yes or no in `deltakit_plugins.cfg` through DeltaKit Updater's `server.deltakit.set`. DeltaKit Updater installs or removes it in the background, after any print. |
| Sovol M1D | [HydraKit](https://github.com/DIEHARDave/hydrakit) | The same through HydraKit's `server.hydrakit.set`, in `hydrakit_plugins.cfg`. The screen plugin is not tried on a real M1D yet; the web page is. |
| Snapmaker U1 | [Extended Firmware](https://github.com/paxx12-snapmaker-u1/SnapmakerU1-Extended-Firmware)'s Firmware Config | Picks another option for a Firmware Config setting, through this plugin's `paxx_settings` Moonraker component. Firmware Config runs that option's script in the background, as its web page does. |
| Kiln OS | Kiln | Not from here: Kiln's screen has Settings > Printer > Plugins. The page opens on the HelixScreen tab and has no Software tab. |

HelixScreen itself (`helixscreen`), DeltaKit Updater (`deltakit-updater`) and HydraKit are never listed and can never be switched from this screen. This plugin (`helix-plugin-manager`) is listed as "On (this screen)" but can't be turned off from here either. Use the `PLUGINS` window in Mainsail or Fluidd for both.

## Install from your browser (no SSH)

[Printer Plugins Manager](https://projects.die-hard.net/tools/printer-plugins/) is the same manager as a web page, working through the printer's Moonraker: no SSH. It is one of the tools in [Pegboard](https://projects.die-hard.net/tools/pegboard/#plugins), in your browser or as the Pegboard tab of [PrintWarden](https://projects.die-hard.net/printwarden). The page is [`web/index.html`](web/index.html). It has four tabs:

- **Printer plugins** finds the printer's plugin manager and uses it: turn plugins on or off, update them (Moonraker's update manager), install more and remove them.
  - **Zmod:** `ENABLE_PLUGIN` / `DISABLE_PLUGIN`. Install adds the plugin's `[update_manager]` section from [the catalog](catalog.json) to `mod_data/user.moonraker.conf` (the old file is kept as `.bak`), then `ENABLE_PLUGIN` downloads it. Remove takes the section out again; only plugins whose section is in `user.moonraker.conf` can be removed here. Zmod's own plugins that are off are hidden unless you tick the box. After an update the page offers Zmod's `REBOOT`. **Show Zmod's own plugins** adds a **Built into Zmod** group (`github.com/ghzserg`: timelapse, recommend, …) under the plugins you added; they come with Zmod, so they are only turned on or off.
  - **DeltaKit Updater and HydraKit:** their plugin list; Install and Remove set the plugin to yes or no, and DeltaKit Updater or HydraKit does the work in the background.
  - **Kiln OS:** Kiln's own `ENABLE_PLUGIN`, `DISABLE_PLUGIN`, `UPDATE_PLUGIN`, `REMOVE_PLUGIN`, and `INSTALL_PLUGIN` from Kiln's signed catalog (our catalog isn't used on Kiln: Kiln installs only from its own).
  - Changes are refused while a print is running or paused. **Check for updates** asks every update source again.
- **Plugin configurations** links the settings pages the printer's plugins serve: Pushraker's push notifications, LaneTag for Klipper's scale page, and every link in Mainsail's sidebar file (`config/.theme/navi.json`). On a Snapmaker U1 the Extended Firmware's settings page has its own **Firmware Config** button in the top bar.
- **Cameras** lists the printer's cameras from Moonraker with each camera server's own pages: **Settings** (image controls) on camera-streamer (`/webcam/control`, the U1) and mjpg-streamer (`/webcam/control.htm`), and the server's **Camera page**. µStreamer has no settings page.
- **HelixScreen plugins** installs and updates HelixScreen plugins, this one included. Pick the printer, press **Install** next to Helix Plugins Manager, then turn it on on the screen (Settings > Plugins). From then on its Get Plugins tab installs the rest from the screen too.

- It installs a plugin's folder from its latest GitHub release into `config/helixscreen/plugins/<id>`, the way the HelixScreen tab does. Printer plugins and plugins that update another way (a git clone with an update entry, a U1 update script) are listed but left alone.
- On projects.die-hard.net (HTTPS) it works in Chrome or Edge 142 or newer: allow **local network access** when asked, and add `https://projects.die-hard.net` to `[authorization] cors_domains` in the printer's `moonraker.conf`. With other browsers, save `web/index.html` and serve it from a plain `http://` web server on your network (that server's address goes in `cors_domains` instead).
- The screen-only install is all of Helix Plugins Manager on Zmod, the FLSun T1 and Kiln. On the Snapmaker U1, the System and Updates tabs also need the [U1 install](#install-on-the-u1).

## The page on the printer

On Zmod, DeltaKit, HydraKit and the Snapmaker U1, installing Helix Plugins Manager also puts this page on the printer itself:

```
http://PRINTER/server/helix_plugins/page
```

It does the same as the page above, for that printer only, and is laid out like a settings page: a menu on the left, a page of rows with switches, and on a phone the menu first, then a page with a back arrow. There is no printer to add, no `cors_domains` and no HTTPS to set up. While a print runs or is paused, the printer plugin buttons are off. The page can't switch itself off or remove itself; the printer's own plugin commands and the screen can.

Mainsail gets a **Printer plugins** entry in its sidebar (`config/.theme/navi.json`). On Zmod, DeltaKit and HydraKit, Fluidd gets the same entry above **Settings**: Fluidd has no such file, so the component adds a small script (`web/fluidd-menu.js`) to its `index.html`, at each Moonraker start and after each Fluidd update. Reload Fluidd to see it. On the U1, Fluidd gets no entry: open the address or bookmark it. To leave the entries out, set `sidebar_link: False` under `[helix_plugins_web]` in `moonraker/helix-plugins-web.conf`.

A small Moonraker component (`moonraker/components/helix_plugins_web.py`) serves the page. Moonraker has to restart once to load it:

- **Zmod:** the page is there after the next reboot, or after restarting Moonraker in Mainsail or Fluidd. If you updated from a version without the page, run `ENABLE_PLUGIN NAME=helix-plugin-manager` once first: an update alone doesn't run the installer. After an update that changes the component itself (not only the page), reboot: Restart Moonraker keeps the old code loaded.
- **DeltaKit, HydraKit and the U1:** the installer restarts Moonraker, except during a print.

Kiln OS isn't covered: its plugins are in Kiln's own Settings.

The page has no login of its own. What it does goes through Moonraker, which answers only the addresses it trusts; on a Moonraker with forced logins the page loads but can't read anything.

## Zmod

- **Plugins:** each `[update_manager <name>]` entry of type `git_repo` whose path is in `mod_data/plugins/`. It reads `moonraker.conf`, `mod_data/extra_plugins.moonraker.conf`, `mod_data/plugins.moonraker.conf` and `mod_data/user.moonraker.conf`. These entries are the plugins that `ENABLE_PLUGIN` accepts.
- **On or off:** a plugin is on when `mod_data/plugins.cfg` has an `[include plugins/<name>/...]` line for it.
- **"no update entry":** a plugin that is on in `plugins.cfg` but has no update entry. You can still turn it off.
- The **Zmod's own** button on the Software tab (Zmod only) switches between listing all of Zmod's own plugins (`github.com/ghzserg`) and only those that are on. The choice is kept in Moonraker's database (namespace `helix_plugin_manager`).
- Changes are refused while a print is running or paused, and while Klipper is not ready.

### Install on Zmod

1. Add this to `mod_data/user.moonraker.conf`:

   ```ini
   [update_manager helix-plugin-manager]
   type: git_repo
   channel: stable
   path: /root/printer_data/config/mod_data/plugins/helix-plugin-manager
   origin: https://github.com/DIEHARDave/helix-plugin-manager.git
   is_system_service: False
   primary_branch: main
   ```

2. Restart Moonraker.
3. Run `ENABLE_PLUGIN NAME=helix-plugin-manager` in the console. It links `helixscreen/plugins/plugin-manager` to the plugin's folder.

`DISABLE_PLUGIN NAME=helix-plugin-manager` removes the link.

## FLSun T1 (DeltaKit Updater)

![The plugin list on an FLSun T1](docs/screenshots/plugin-list-t1.png)

The list shows every plugin in `deltakit_plugins.cfg`. The state column shows "Installing..." or "Removing..." while DeltaKit Updater works; the list follows it while it is open.

Needs a DeltaKit Updater with the `server.deltakit.list` and `server.deltakit.set` endpoints.

### Install on the T1

Run `ENABLE_PLUGIN NAME=helix-plugin-manager` in the console, or set `helix-plugin-manager: yes` in `deltakit_plugins.cfg`.

## Sovol M1D (HydraKit)

It works as on the T1, with the plugins in `hydrakit_plugins.cfg`. The screen needs HydraKit's `helixscreen` plugin; the [page on the printer](#the-page-on-the-printer) works without it.

### Install on the M1D

Run `ENABLE_PLUGIN NAME=helix-plugin-manager` in the console, or set `helix-plugin-manager: yes` in `hydrakit_plugins.cfg`. Needs a HydraKit that lists it.

## Snapmaker U1 (Extended Firmware)

![The Firmware Config settings on a Snapmaker U1](docs/screenshots/plugin-list-u1.png)

The home tile counts the settings that are on:

![The Helix Plugins Manager home tile on a Snapmaker U1](docs/screenshots/home-tile-u1.png)

The list shows the settings on the Firmware Config page (web UI > Firmware Config), with each one's current option. Tap a setting to see its options, then tap one to change it. A setting that has a warning on the web page shows that warning first. Many changes restart Klipper or Moonraker; the screen reconnects and says when the change is done.

Not listed, and refused by the component too:

- Firmware Config itself, the Touchscreen GUI choice (it would replace HelixScreen) and the Firmware Upgrade channel.
- Everything under Remote Access (SSH, web authentication, VPN, cloud) and Troubleshooting (toolhead bypasses).
- Settings with an option that needs typed input, such as Spoolman's host or the chamber heater's address. Use the web page for these.

Changes are refused while a print is running or paused, and while another change is still running.

### Updates tab (U1)

On the U1 the page has three tabs: **System** (the list above), **Updates** and **HelixScreen**. Updates lists the plugins kept in `/home/lava/printer_data/<name>/` that have an update script (`snapmaker_u1/update.sh` or `paxx/update.sh`): LaneTag for Klipper, LaneTag for HelixScreen and this plugin. Each row shows the installed version, GitHub's latest release and whether an update is waiting; the tab's title counts the waiting updates.

- Tap a plugin to update it, or **Update all** to update every listed plugin, one after the other.
- The update runs in the background. It may restart Klipper or Moonraker; the screen reconnects and says when it is done.
- The **Channel** button switches between `release` (the latest release, the default) and `main` (the newest commit on `main`, for trying a fix before it is released). The choice is kept on the printer, in `/home/lava/printer_data/.helix_plugin_update_channel`.
- Updates are refused while a print is running or paused, and while another update or Firmware Config change is running.

The update scripts need root, and Moonraker runs as `lava`. So `install.sh` adds a Firmware Config action (**Actions > Plugins > Update plugins**, from `paxx/30_actions_helix_plugin_updates.yaml`) that runs them as root. The screen tells it which plugin to update. Run from the Firmware Config web page, the action updates every plugin to its latest release. The output is in `/run/helix-plugin-update/log`.

Anything on your network that can reach Firmware Config can already run its actions as root. This action only runs update scripts that are already in `/home/lava/printer_data`.

### HelixScreen tab

Every printer except a plain Klipper one gets a **HelixScreen** tab: the HelixScreen plugins in `config/helixscreen/plugins/`, the version each one's `manifest.json` gives, the latest version and whether an update is waiting. Plugins to install are in the Get Plugins tab. **Refresh** asks GitHub again. Tap a plugin to open its settings, the same page as Settings > Plugins > (plugin) > Settings. When it has an update, the tap shows a menu instead: **Settings**, or **Update to vX.Y.Z**, which updates it at once. A plugin without settings goes straight to its update. The screen loads the new version within a minute or two. Opening the settings needs a HelixScreen with `helix.ui.open_settings` (proposed upstream); an older HelixScreen says where to find them instead. A plugin that is off says to turn it on in Settings > Plugins first.

Each plugin's update comes from one of three places:

- **GitHub releases** (any printer): for a plugin with no update entry, whose GitHub repository is known (below). The tab reads the latest release's file list, downloads the plugin's folder from it and writes the files into `config/helixscreen/plugins/<id>` through Moonraker. Nothing is written until every file has downloaded, `manifest.json` is written last, and files the new version no longer has are removed. No git, no update manager and no root. Needs the `http` permission. A plugin folder over 1 MB is refused. Needs HelixScreen 1.2 or newer: HelixScreen 1.1.2 crashes on a plugin's request to GitHub (seen on an FLSun T1), so where Moonraker's update manager reports HelixScreen 1.1, GitHub is never asked and the row says **Needs 1.2**. The FLSun T1's build (HelixScreen's Centauri Carbon package) crashes on 1.2.0-alpha.6 too, so the tab also remembers a crash: a flag in Moonraker's database is set before the first GitHub request and cleared when it returns. If the screen died in between, GitHub stays off after the restart and the rows say **Crashed**, until you tap Refresh on the HelixScreen tab. Install plugins on the T1 by hand for now.
- **Moonraker's update manager** (Zmod, FLSun T1, Kiln OS): for a plugin installed as a git clone with an `[update_manager]` entry (`machine.update.upgrade`). A clone with local changes is shown but not updated.
- **`update.sh`** (Snapmaker U1): for a plugin installed by its update script (see Updates tab). A plugin listed in the HelixScreen tab is left out of the Updates tab.

**Checks on a schedule.** While the screen runs, the HelixScreen plugins are checked a few minutes after it starts and then on the schedule set in Helix Plugins Manager's settings (**Check HelixScreen plugins for updates**: every 6, 12 or 24 hours, or never; default 12 hours). A new version shows on the home tile ("1 update"), in the tab's title and as one message per version; the versions already announced are kept in Moonraker's database (namespace `helix_plugin_manager`), so a restart doesn't repeat them. The screen gives plugins no clock, so each restart checks again (one GitHub request per plugin).

**Installs by itself, if you want.** With **Install HelixScreen plugin updates by themselves** on (off by default), plugins that come from GitHub releases are updated after the check. Plugins updated through Moonraker's update manager or `update.sh` are only announced.

**Never during a print.** A check that falls while a print is running or paused is skipped and runs a minute after the print ends. Each install checks the print state again first, and the Update button is refused during a print too.

An update entry wins over GitHub releases: a plugin installed as a git clone keeps updating that way. Moonraker can't write into an update manager's clone, so to switch such a plugin to GitHub releases, remove the clone and its link first (on Zmod: `DISABLE_PLUGIN`), then install it from the Get Plugins tab.

Every folder in `config/helixscreen/plugins` is listed. A plugin copied in by hand whose manifest names no repository (and that isn't in the catalog) says **Installed by hand**: Helix Plugins Manager can't update it, and a tap says why. A printer plugin's screen part (diehard-pushraker's, PrintWarden's) updates with the printer plugin: it shows that plugin's update entry, or **With printer plugin** where it has none here.

On Zmod and the FLSun T1 the first tab is **Software**: the printer's plugins. HelixScreen plugins are managed here, not as printer plugins: one that still has its own update entry from an old git-clone install is listed only in the HelixScreen tab, not in Software. This plugin is in both, so it can be turned off in Software.

### Software tab: updates (Zmod, FLSun T1)

The Software tab also shows which printer plugins have an update in Moonraker's update manager: their state reads **On, update**, the tab says **Software (n)** and the home tile counts them. Tap one to pick **Update to vX.Y.Z** or to turn it off or on; **Update all** updates every listed plugin with an update, one after the other. **Refresh** asks GitHub again, one entry at a time.

- Entries on the stable channel offer an update only when a new release tag is out, not for every commit.
- No updates during a print or while the update manager is busy. A clone with local changes is not updated from here: use the web UI.
- On Zmod the update restarts nothing, so Klipper still runs the old code: afterwards the screen offers **Reboot the printer now?** (not during a print). It uses Zmod's `REBOOT` macro, because a Klipper `RESTART` keeps the old plugin code loaded and can hang on the Creator 5. A plugin whose install script must run again after an update needs turning off and on instead (its notes say when). On the T1, DeltaKit Updater sets it up again by itself.
- Only the plugins listed in Software: Klipper, Moonraker, the web UIs and HelixScreen itself are never updated from here.

### Get Plugins tab

Every printer gets a **Get Plugins** tab, the last one: the catalog in [`catalog.json`](catalog.json) (see [The catalog](#the-catalog)). It lists every plugin in the catalog: the ones that aren't installed, with **Install**, and the installed ones, as **Installed**. Tap one installed from this tab to **Remove** it. A plugin installed some other way (by hand, Zmod's or DeltaKit Updater's own menus, its own installer) is listed as Installed too. When a newer version is out, any installed plugin shows **Update** here, however it was installed: the tap does what a tap in its own tab does (HelixScreen: the Settings / Update menu; Software on Zmod and the T1: the update). Otherwise a tap only says where it is managed: remove it the way it was installed (on Zmod `DISABLE_PLUGIN`, on the T1 DeltaKit Updater's PLUGINS window, on the U1 its `uninstall.sh`).

A plugin that isn't for this printer is left out (the status line counts them as "not for this printer"): a printer plugin with no install for this printer's firmware (no `printer` name for it), an entry whose `firmware` doesn't name this printer's, and an entry whose `requires` names Klipper objects the printer doesn't have. Installed plugins are always listed.

Once installed, a plugin is listed, turned on and off and updated in its own tab, by its kind:

- **HelixScreen** (`kind = "screen"`): a HelixScreen plugin only. Installed from its repository's latest GitHub release into `config/helixscreen/plugins/<id>`, and updated in the HelixScreen tab. Turn it on in Settings > Plugins.
- **Printer** (`kind = "printer"`): a printer plugin (Klipper/Moonraker side). It may bring its own HelixScreen part, linked into `config/helixscreen/plugins/` and updated with it (PrintWarden). Installed with the printer's own plugin system, so it gets its Software Updates entry; listed in Software (Updates on the U1); its screen part also shows in the HelixScreen tab and updates with the printer plugin.

| Plugin | Kind | What it does |
|---|---|---|
| [LaneTag](https://github.com/DIEHARDave/lanetag-helixscreen) (`lanetag-helixscreen`) | HelixScreen | Spool tags on the screen: reads, writes and assigns NFC spool tags. Needs LaneTag for Klipper on the printer or a LaneTag Station Wi-Fi. |
| [LaneTag for Klipper](https://github.com/DIEHARDave/lanetag-klipper) (`lanetag-klipper`) | Printer | NFC/RFID spool tags on the printer, from a USB reader or a LaneTag Station Wi-Fi. Install offers LaneTag (HelixScreen) with it. |
| [diehard-pushraker](https://github.com/DIEHARDave/diehard-pushraker) (`diehard-pushraker`) | Printer | Push notifications, e-mail and Discord cards from the printer. Its notification settings come with it as a HelixScreen part. Zmod, FLSun T1 and Kiln (on Kiln, from Kiln's own plugin list). |
| [Printer Statistics](https://github.com/DIEHARDave/helix-printer-stats) (`helix-printer-stats`) | HelixScreen | Print hours, filament used, success rate, top colors and materials, records, milestones and cost, from the printer's print history. |
| [FF_Themes](https://github.com/DIEHARDave/FF_Themes) (`ff_themes`) | Printer | Mainsail and Fluidd themes for Flashforge printers. Zmod. |
| [ff-vds](https://github.com/DIEHARDave/ff-vds) (`ff-vds`) | Printer | Flashforge VDS filament dryer support. Zmod. Experimental. |
| [zmod_dualweb](https://github.com/DIEHARDave/zmod_dualweb) (`zmod_dualweb`) | Printer | Fluidd and Mainsail at once on ports 80 and 81. Zmod. |
| [zmod_services](https://github.com/DIEHARDave/zmod_services) (`zmod_services`) | Printer | Service Control in the Mainsail and Fluidd power menu. Zmod. |
| [zmod_afcplus](https://github.com/DIEHARDave/zmod_afcplus) (`zmod_afcplus`) | Printer | Additions to Zmod's built-in AFC: lane data for OrcaSlicer, Creator 5 lane map, lane spools that survive reboots. Zmod. |
| [zmod_afc_full](https://github.com/DIEHARDave/zmod_afc_full) (`zmod_afc_full`) | Printer | The full AFC-Klipper-Add-On with the AD5X IFS as an AFC unit. Zmod. |
| [C5_USBNIC](https://github.com/DIEHARDave/C5_USBNIC) (`c5_usbnic`) | Printer | Wired Ethernet for the Creator 5 Pro (RTL8153 USB adapter). Zmod, Creator 5 Pro only. |
| [zmod_update_all](https://github.com/DIEHARDave/zmod_update_all) (`zmod_update_all`) | Printer | Every waiting update with one macro and the fewest reboots. Zmod. Experimental (dev channel). |

**Installed together, kept apart.** A printer entry can name HelixScreen plugins that go with it (`with`). Install then offers them too. They stay separate plugins: each is listed in its own tab, updated on its own, and removed on its own.

| Printer | Install | Remove |
|---|---|---|
| Zmod | Adds the `[update_manager]` section to `mod_data/user.moonraker.conf`, restarts Moonraker (which downloads the clone), then runs `ENABLE_PLUGIN`. Klipper restarts. | `DISABLE_PLUGIN` (runs its uninstall), removes the section, restarts Moonraker and deletes the clone. |
| FLSun T1 | Turns it on in DeltaKit Updater, which installs it in the background. Needs a DeltaKit Updater that lists it. | Turns it off in DeltaKit Updater, which uninstalls it and deletes the clone. |
| Sovol M1D | Turns it on in HydraKit, which installs it in the background. Needs a HydraKit that lists it. | Turns it off in HydraKit, which uninstalls it and deletes the clone. |
| Snapmaker U1 | The Update plugins action downloads it into `/home/lava/printer_data/<name>` and runs its install script. Only plugins the catalog lists for the U1 (see [Plugins for the U1](#plugins-for-the-u1)). | The same action runs its `uninstall.sh` and deletes the folder. Only plugins the catalog lists for the U1. |
| Kiln OS | Not offered: Kiln installs and updates printer plugins itself (Settings > Printer > Plugins on its screen). Get Plugins lists only HelixScreen plugins there. | (not listed) |

What this tab installed is kept in Moonraker's database (namespace `helix_plugin_manager`, key `installed`). Plugins installed before this tab existed count as installed some other way. A plugin's own settings in `printer_data` stay when it is removed.

#### HelixScreen tab: third-party plugins

The simplest way: publish GitHub releases, and add an `updates` block to the plugin's `manifest.json` (HelixScreen skips keys it doesn't know):

```json
"updates": {"repo": "me/my-helix-plugin", "path": "my-plugin"}
```

`repo` is the GitHub repository. `path` is the plugin's folder in it, the one holding `manifest.json` (default: the plugin id; `""` for the repository's top level). The release tag should match the manifest's `version` (`v1.2.0` and `1.2.0` both match). Copy the plugin folder onto a printer once, and from then on the HelixScreen tab updates it.

To get a plugin listed, yours or someone else's, [send a plugin request](https://github.com/DIEHARDave/helix-plugin-manager/issues/new?template=plugin-request.yml) (repository, what it does, which printers). Kiln OS printer plugins go through Kiln's own catalog instead: [djvalic/kiln-catalog](https://github.com/djvalic/kiln-catalog). Or open a pull request that adds an entry to [`catalog.json`](catalog.json) (see [The catalog](#the-catalog)) and a row to the table above. A U1 plugin also follows [Plugins for the U1](#plugins-for-the-u1). Each entry is reviewed: installing a printer plugin runs its install script as root.

A plugin installed as a git clone with an update entry is matched to its entry in this order: the manifest's `updates.entry` (or `updates.repo`), then the catalog (`entry`, `repo`), then the name (`<id>`, `<id>-helixscreen`, `helixscreen-<id>`, `helix-<id>`, `<id>-helix`). On the U1, `entry` is the folder in `/home/lava/printer_data` that holds `snapmaker_u1/update.sh` or `paxx/update.sh`; that script sets `REPO=<owner>/<repo>` on a line of its own (`paxx/update.sh` here is a template).

#### The catalog

[`catalog.json`](catalog.json) is the catalog. Helix Plugins Manager downloads it from the `main` branch, so **a plugin added there shows on every screen without a new Helix Plugins Manager release**. It is read when the Get Plugins or HelixScreen tab opens (once per start; **Refresh** reads it again) and at each scheduled update check. The last good copy is kept in Moonraker's database for the next start; with neither, the copy bundled with the plugin ([`plugin-manager/known_plugins.lua`](plugin-manager/known_plugins.lua), generated from `catalog.json`) is used. The Get Plugins tab's status line says when it isn't using GitHub's copy.

After editing `catalog.json`, run `python tools/make_catalog.py`: it checks every entry and writes `known_plugins.lua`. Commit both.

```json
{"format": 1, "plugins": [
  {"id": "my-plugin", "kind": "screen", "title": "My Plugin", "repo": "me/my-helix-plugin",
   "path": "my-plugin", "about": "One line for the Install dialog."}
]}
```

| Field | What it is |
|---|---|
| `id` | The plugin's folder in `config/helixscreen/plugins` (its manifest id). Required. |
| `kind` | `"screen"` (default): a HelixScreen plugin only, listed in the HelixScreen tab once installed. `"printer"`: a printer plugin (Klipper/Moonraker side) that may bring a HelixScreen part; listed in Software (Updates on the U1); needs `printer`. |
| `repo` | The GitHub repository, `owner/name`: where a plugin without an update entry is installed and updated from (its latest release), and matched against update entries. Required. |
| `path` | The plugin's folder in that repository (default: `id`). For kind `"printer"`, set only when the printer plugin brings its own HelixScreen part. |
| `entry` | The update source's name: the Moonraker `[update_manager <entry>]` section of the plugin's clone, or on the U1 the folder in `/home/lava/printer_data` that has its `update.sh`. |
| `title` | The name shown before the plugin is installed. |
| `about` | One line for the Install dialog: what it does and what it needs. |
| `printer` | Kind `"printer"` only: its name on each printer. `zmod` = the folder in `mod_data/plugins` (`ENABLE_PLUGIN NAME=`), `flsun` = the DeltaKit Updater registry name, `hydrakit` = the HydraKit registry name, `u1` = the folder in `/home/lava/printer_data` (the U1 installs only names the catalog gives it; `u1_script` sets another update script than `snapmaker_u1/update.sh`), `kiln` = the folder in `/data/ad5x/plugins` (Kiln OS: install instructions only). |
| `printer_old` | Kind `"printer"` only, optional: the names it had before a rename, same keys as `printer`. An install still under the old name counts as installed. |
| `channel` | Kind `"printer"`, Zmod: the update entry's channel, `"stable"` (default: release tags) or `"dev"` (every commit on main). |
| `community` | `false`: not offered on the Get Plugins tab (the entry still decides where the plugin is listed once installed). |
| `with` | Kind `"printer"`: ids of `"screen"` entries that Install offers too. They stay separate plugins. Before installing, Helix Plugins Manager writes `config/helixscreen/<id>.screen-offered`, so a printer installer that also installs the screen plugins skips them. |
| `firmware` | Optional: offer the entry only on these printers: `"zmod"`, `"flsun"` (FLSun T1 with DeltaKit Updater), `"hydrakit"` (Sovol M1D with HydraKit), `"u1"` (Snapmaker U1), `"kiln"` (Kiln OS), `"klipper"` (any other Klipper printer). Leave it out for a plugin that works on any Klipper printer. Helix Plugins Manager 0.4.2 and older ignore it. |
| `requires` | Optional: Klipper objects the printer must have for the entry to be offered, as `printer.objects.list` names them (`"AFC"`, `"temperature_sensor chamber"`). `{"all": [...]}`: every one; `{"any": [...]}`: at least one; both may be given. If Klipper can't be asked, nothing is left out. Helix Plugins Manager 0.4.2 and older ignore it and offer the entry everywhere. |
| `unless` | Optional: a list of Klipper objects that keep the entry from being offered, for a plugin that another one replaces (`["zmod_afc_full"]`: not while zmod_afc_full is on). Helix Plugins Manager 0.5.1 and older ignore it and offer the entry. |
| `needs` | Features of Helix Plugins Manager the entry needs. An older Helix Plugins Manager that lacks one leaves the entry out instead of offering what it can't install. None are defined yet. |
| `note` | A remark for people reading the file; Helix Plugins Manager ignores it. |

Helix Plugins Manager checks every downloaded entry before using it: names that reach a G-code command or a file path must be plain names (letters, digits, `.`, `_`, `-`), and an entry with a `kind` this version doesn't know is left out. A change to the file's layout that older versions can't read gets a new `format` number; older versions then keep the copy they have.

### Plugins for the U1

The U1 has no plugin manager of its own, so this plugin's U1 part is one: the screen's Updates tab, the Get Plugins tab and [Printer Plugins Manager](https://projects.die-hard.net/tools/printer-plugins/) on the web install, update and remove plugins through it. A plugin is a folder in `/home/lava/printer_data/<name>` with an update script; the Firmware Config action runs that script as root.

Only plugins listed in [`catalog.json`](catalog.json) for the U1 (`"printer": {"u1": "<name>"}`) can be installed or removed. The action reads the catalog from GitHub itself, so a request can name a plugin but never a repository. Plugins already on the printer with an update script are updated whether listed or not.

To make a plugin installable on the U1, its repository needs:

- `snapmaker_u1/update.sh` (or another path, set as `u1_script` in its catalog entry). It runs as root and must:
  - have a line `REPO=<owner>/<repo>`;
  - take the channel as its first argument: `release` (latest GitHub release) or `main` (newest commit);
  - install into `$REPO_DIR` when it is set (the first install), else into its own folder;
  - download into a `.new` folder, swap it in, keep the old copy as `.old` and put it back if the install fails;
  - write the installed version to `.installed_version` in the folder: the release tag (`v1.2.3`) or `main@<sha>`. A copy changed by hand can be marked `local@<sha>` there: neither `main@` nor `local@` is offered a release as an update;
  - run its own install (links, Firmware Config files, restarts) and `cd /` first.
- `snapmaker_u1/uninstall.sh`, next to it, that undoes the install. The action deletes the folder afterwards.

[LaneTag for Klipper](https://github.com/DIEHARDave/lanetag-klipper/tree/main/snapmaker_u1)'s `update.sh` and `uninstall.sh` are a working example. Then [send a plugin request](https://github.com/DIEHARDave/helix-plugin-manager/issues/new?template=plugin-request.yml).

### Install on the U1

The U1's Moonraker has no update manager and the U1 has no git, so `paxx/update.sh` installs and updates it from GitHub. Over SSH, as root:

```sh
curl -fsSL https://raw.githubusercontent.com/DIEHARDave/helix-plugin-manager/main/paxx/update.sh | bash
```

It downloads the latest release to `/home/lava/printer_data/helix-plugin-manager` and runs `install.sh`. To update later:

```sh
bash /home/lava/printer_data/helix-plugin-manager/paxx/update.sh
```

It does nothing when the latest release is already installed (`FORCE=1` installs it again). `bash .../paxx/update.sh main` takes the newest commit on `main` instead of a release. If `install.sh` fails, the previous copy is put back. It refuses to run while a print is running or paused.

`install.sh` links the plugin into `helixscreen/plugins`, links `paxx/paxx_settings.py` into Moonraker's components, adds `extended/moonraker/90_helix_plugin_manager.cfg`, adds the Firmware Config update action and restarts what changed. A firmware update removes the component link and the action: run `install.sh` (or `paxx/update.sh`) again. `uninstall.sh` removes all four.

## Then, on the screen

1. Go to **Settings > Plugins > Helix Plugins Manager** and turn it on. The plugin asks for the G-code and Moonraker permissions.
2. Open the list from the plugin's settings, or add the **Helix Plugins Manager** home tile.

## Permissions

- `gcode`: Zmod's `ENABLE_PLUGIN` and `DISABLE_PLUGIN`.
- `moonraker_write`: reading Zmod's config files through Moonraker's file API (the plugin never writes them), writing HelixScreen plugins into `config/helixscreen/plugins/`, Moonraker's update manager, DeltaKit Updater's `server.deltakit.set` and the U1's `server.paxx_settings.set`.
- `http`: GitHub (`api.github.com` and `raw.githubusercontent.com`), for the latest releases and the files of HelixScreen plugins. Nothing else. An update that adds this permission waits for you to allow it in Settings > Plugins.

## License

GPL-3.0-or-later. The logo shows HelixScreen's icon, which belongs to the HelixScreen project ([docs/logo/third-party](docs/logo/third-party/README.md)). Regenerate the logos with `python docs/logo/make_logo.py <Poppins-Bold.ttf> docs/logo [<chrome.exe>]`, and the home tile icon with `python docs/logo/make_tile_icon.py`.
