-- The catalog: the plugins the Community tab offers to install, and where
-- the HelixScreen tab finds updates for them. A HelixScreen plugin can
-- instead name its own update source in its manifest.json (see the README,
-- "HelixScreen tab: third-party plugins"); that wins over this list.
--
-- One entry per plugin:
--   kind   what the plugin is, and where it is listed once installed:
--            "screen"   a HelixScreen plugin only (Lua on the screen):
--                       listed in the HelixScreen tab
--            "printer"  a printer plugin (Klipper/Moonraker side), which
--                       may bring a HelixScreen part with it: listed in
--                       Software (Updates on the Snapmaker U1); its screen
--                       part shows in the HelixScreen tab too, updating with
--                       the printer plugin; needs `printer` below
--   id     the plugin's folder in config/helixscreen/plugins (its manifest id)
--   entry  the update source's name: the Moonraker [update_manager <entry>]
--          section of the plugin's git clone, or on the Snapmaker U1 the
--          folder in /home/lava/printer_data that has its update.sh
--   repo   the GitHub repository, owner/name: matched when the entry name
--          differs on some printer, and where a plugin without an update
--          entry is installed and updated from (its latest release)
--   path   the plugin's folder in that repository (default: id)
--   title  the name shown before the plugin is installed
--   about  one line for the Install dialog: what it does and what it needs
--   printer  kind "printer" only: Install installs the printer plugin
--          (and its Software Updates entry), which links its HelixScreen
--          part, instead of copying the screen files from GitHub.
--          Its name on each printer: zmod = the plugin folder in
--          mod_data/plugins (ENABLE_PLUGIN NAME=), flsun = the FLSUN_Updater
--          registry name, u1 = the folder in /home/lava/printer_data (the
--          name must also be on the install list of the Snapmaker U1
--          action, paxx/30_actions_helix_plugin_updates.yaml, and in
--          INSTALLABLE in paxx/paxx_settings.py), kiln = the folder in
--          /data/ad5x/plugins (Kiln OS: install instructions only).
--          For kind "printer", `path` is set only when the printer plugin
--          brings its own HelixScreen part (that folder in its repository).
--   channel  kind "printer" only, Zmod: the update entry's channel, "stable"
--          (default: release tags) or "dev" (every commit on main, for a
--          plugin with no release yet)
--   community  false: not offered on the Community tab (the entry still
--          decides where the plugin is listed once installed)
--   with   kind "printer" only: ids of "screen" entries that Install offers
--          to install too. They stay separate plugins: each is listed,
--          updated and removed on its own. Before installing, this writes
--          config/helixscreen/<id>.screen-offered: a printer installer that
--          also installs the screen plugins (LaneTag for Klipper's does)
--          skips them when that file is there.
--
-- Install and Remove are on the Community tab. Remove is offered only for
-- plugins installed there; a plugin installed another way isn't listed.
--
-- An entry without kind is "screen".
--
-- To add a plugin, open a pull request that adds a line here.

return {
    {kind = "screen", id = "lanetag", repo = "DIEHARDave/lanetag-helixscreen",
     path = "lanetag", title = "LaneTag-Helix",
     about = "Spool tags on the screen: reads, writes and assigns NFC spool tags. Needs LaneTag for Klipper on the printer or a LaneTag Station Wi-Fi."},
    {kind = "screen", id = "printer-stats", repo = "DIEHARDave/helix-printer-stats",
     path = "printer-stats", title = "Printer Statistics",
     about = "Print hours, filament used, success rate, top colors and materials, records, milestones and cost, from the printer's print history."},
    {kind = "screen", id = "plugin-manager", entry = "helix-plugin-manager", repo = "DIEHARDave/helix-plugin-manager",
     path = "plugin-manager", title = "Printer Plugins",
     about = "Turns the printer's plugins on or off and updates HelixScreen plugins."},
    {kind = "printer", id = "printwarden", entry = "printwarden", repo = "DIEHARDave/printwarden-klipper",
     path = "helixscreen/printwarden", title = "PrintWarden",
     about = "PrintWarden's failure alerts and bed check on this screen. Installs the PrintWarden printer plugin, which needs a PrintWarden server on your network.",
     printer = {zmod = "printwarden", flsun = "printwarden-klipper", u1 = "printwarden-klipper",
                kiln = "printwarden"}, channel = "dev",
     -- Not strictly a HelixScreen plugin: off the Community tab for now.
     community = false},
    {kind = "printer", id = "pushraker", entry = "diehard-pushraker", repo = "DIEHARDave/diehard-pushraker",
     path = "helixscreen/pushraker", title = "diehard-pushraker",
     about = "diehard-pushraker's notification settings on this screen. Installs the diehard-pushraker printer plugin (push notifications, e-mail, Discord cards).",
     printer = {zmod = "diehard-pushraker", flsun = "diehard-pushraker", kiln = "diehard-pushraker"},
     -- A printer plugin with a screen part: off the Community tab, like PrintWarden.
     community = false},
    {kind = "printer", id = "lanetag-klipper", repo = "DIEHARDave/lanetag-klipper",
     title = "LaneTag for Klipper",
     about = "NFC/RFID spool tags on the printer: a USB reader (PN532, ACR122U, ...) or a LaneTag Station Wi-Fi sets the active Spoolman spool, its material and color.",
     printer = {zmod = "ff_nfc", flsun = "lanetag-klipper", u1 = "lanetag-klipper", kiln = "ff_nfc"},
     with = {"lanetag"}},
}
