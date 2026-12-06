-- HelixScreen plugins whose update source Printer Plugins knows, for the
-- HelixScreen tab. A plugin can instead name its own source in its
-- manifest.json (see the README, "HelixScreen tab: third-party plugins");
-- that wins over this list.
--
-- One entry per plugin:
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
--
-- To add a plugin, open a pull request that adds a line here.

return {
    {id = "lanetag", entry = "lanetag-helixscreen", repo = "DIEHARDave/lanetag-helixscreen",
     path = "lanetag", title = "LaneTag",
     about = "Spool tags on the screen: reads, writes and assigns NFC spool tags. Needs LaneTag for Klipper on the printer or a LaneTag Station Wi-Fi."},
    {id = "plugin-manager", entry = "helix-plugin-manager", repo = "DIEHARDave/helix-plugin-manager",
     path = "plugin-manager", title = "Printer Plugins",
     about = "Turns the printer's plugins on or off and updates HelixScreen plugins."},
}
