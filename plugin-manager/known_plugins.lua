-- GENERATED from catalog.json by tools/make_catalog.py: do not edit by hand.
--
-- The catalog bundled with Printer Plugins. The plugin downloads
-- catalog.json from the main branch and uses that instead; this copy is
-- for the first start and for screens that can't reach GitHub.

return {
    {id = "lanetag", kind = "screen", title = "LaneTag-Helix", repo = "DIEHARDave/lanetag-helixscreen", path = "lanetag", about = "Spool tags on the screen: reads, writes and assigns NFC spool tags. Needs LaneTag for Klipper on the printer or a LaneTag Station Wi-Fi."},
    {id = "printer-stats", kind = "screen", title = "Printer Statistics", repo = "DIEHARDave/helix-printer-stats", path = "printer-stats", about = "Print hours, filament used, success rate, top colors and materials, records, milestones and cost, from the printer's print history."},
    {id = "plugin-manager", kind = "screen", title = "Printer Plugins", repo = "DIEHARDave/helix-plugin-manager", path = "plugin-manager", entry = "helix-plugin-manager", about = "Turns the printer's plugins on or off and updates HelixScreen plugins."},
    -- Not strictly a HelixScreen plugin: off the Community tab for now.
    {id = "printwarden", kind = "printer", title = "PrintWarden", repo = "DIEHARDave/printwarden-klipper", path = "helixscreen/printwarden", entry = "printwarden", about = "PrintWarden's failure alerts and bed check on this screen. Installs the PrintWarden printer plugin, which needs a PrintWarden server on your network.", printer = {zmod = "printwarden", flsun = "printwarden-klipper", u1 = "printwarden-klipper", kiln = "printwarden"}, channel = "dev", community = false},
    -- A printer plugin with a screen part: off the Community tab, like PrintWarden.
    {id = "pushraker", kind = "printer", title = "diehard-pushraker", repo = "DIEHARDave/diehard-pushraker", path = "helixscreen/pushraker", entry = "diehard-pushraker", about = "diehard-pushraker's notification settings on this screen. Installs the diehard-pushraker printer plugin (push notifications, e-mail, Discord cards).", printer = {zmod = "diehard-pushraker", flsun = "diehard-pushraker", kiln = "diehard-pushraker"}, community = false},
    {id = "lanetag-klipper", kind = "printer", title = "LaneTag for Klipper", repo = "DIEHARDave/lanetag-klipper", about = "NFC/RFID spool tags on the printer: a USB reader (PN532, ACR122U, ...) or a LaneTag Station Wi-Fi sets the active Spoolman spool, its material and color.", printer = {zmod = "lanetag_klipper", flsun = "lanetag-klipper", u1 = "lanetag-klipper", kiln = "lanetag_klipper"}, printer_old = {zmod = "ff_nfc", kiln = "ff_nfc"}, with = {"lanetag"}},
}
