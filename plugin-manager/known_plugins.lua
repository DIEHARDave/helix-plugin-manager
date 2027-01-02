-- GENERATED from catalog.json by tools/make_catalog.py: do not edit by hand.
--
-- The catalog bundled with Helix Plugins Manager. The plugin downloads
-- catalog.json from the main branch and uses that instead; this copy is
-- for the first start and for screens that can't reach GitHub.

return {
    {id = "lanetag", kind = "screen", title = "LaneTag-Helix", repo = "DIEHARDave/lanetag-helixscreen", path = "lanetag", about = "Spool tags on the screen: reads, writes and assigns NFC spool tags. Needs LaneTag for Klipper on the printer or a LaneTag Station Wi-Fi."},
    {id = "printer-stats", kind = "screen", title = "Printer Statistics", repo = "DIEHARDave/helix-printer-stats", path = "printer-stats", about = "Print hours, filament used, success rate, top colors and materials, records, milestones and cost, from the printer's print history."},
    {id = "plugin-manager", kind = "screen", title = "Helix Plugins Manager", repo = "DIEHARDave/helix-plugin-manager", path = "plugin-manager", entry = "helix-plugin-manager", about = "Turns the printer's plugins on or off and updates HelixScreen plugins."},
    -- Not strictly a HelixScreen plugin: off the Community tab for now.
    {id = "printwarden", kind = "printer", title = "PrintWarden", repo = "DIEHARDave/printwarden-klipper", path = "helixscreen/printwarden", entry = "printwarden", about = "PrintWarden's failure alerts and bed check on this screen. Installs the PrintWarden printer plugin, which needs a PrintWarden server on your network.", printer = {zmod = "printwarden", flsun = "printwarden-klipper", hydrakit = "printwarden-klipper", u1 = "printwarden-klipper", kiln = "printwarden"}, channel = "dev", community = false},
    {id = "pushraker", kind = "printer", title = "diehard-pushraker", repo = "DIEHARDave/diehard-pushraker", path = "helixscreen/pushraker", entry = "diehard-pushraker", about = "diehard-pushraker's notification settings on this screen. Installs the diehard-pushraker printer plugin (push notifications, e-mail, Discord cards).", printer = {zmod = "diehard-pushraker", flsun = "diehard-pushraker", kiln = "diehard-pushraker"}},
    {id = "lanetag-klipper", kind = "printer", title = "LaneTag for Klipper", repo = "DIEHARDave/lanetag-klipper", about = "NFC/RFID spool tags on the printer: a USB reader (PN532, ACR122U, ...) or a LaneTag Station Wi-Fi sets the active Spoolman spool, its material and color.", printer = {zmod = "lanetag_klipper", flsun = "lanetag-klipper", hydrakit = "lanetag-klipper", u1 = "lanetag-klipper", kiln = "lanetag_klipper"}, printer_old = {zmod = "ff_nfc", kiln = "ff_nfc"}, with = {"lanetag"}},
    {id = "ff-themes", kind = "printer", title = "FF_Themes", repo = "DIEHARDave/FF_Themes", about = "Mainsail and Fluidd themes for Flashforge printers (AD5X, Creator 5 Pro), picked with a macro.", printer = {zmod = "ff_themes", kiln = "ff_themes"}},
    {id = "ff-vds", kind = "printer", title = "ff-vds (VDS dryer)", repo = "DIEHARDave/ff-vds", about = "Flashforge VDS filament dryer support: temperature, timer and status from Klipper. Experimental, testers wanted.", printer = {zmod = "ff-vds", kiln = "ff-vds"}},
    {id = "zmod-dualweb", kind = "printer", title = "zmod_dualweb", repo = "DIEHARDave/zmod_dualweb", about = "Fluidd and Mainsail at the same time, on ports 80 and 81; the WEB macro swaps them.", printer = {zmod = "zmod_dualweb"}},
    {id = "zmod-services", kind = "printer", title = "zmod_services", repo = "DIEHARDave/zmod_services", about = "Service Control in the Mainsail and Fluidd power menu for Zmod's services.", printer = {zmod = "zmod_services"}},
    {id = "zmod-afcplus", kind = "printer", title = "zmod_afcplus", repo = "DIEHARDave/zmod_afcplus", about = "Additions to Zmod's built-in AFC (AD5X, Creator 5): lane data for OrcaSlicer, the Creator 5 lane map, lane spools that survive reboots.", printer = {zmod = "zmod_afcplus"}, unless = {"zmod_afc_full"}},
    {id = "zmod-afc-full", kind = "printer", title = "zmod_afc_full", repo = "DIEHARDave/zmod_afc_full", about = "The full AFC-Klipper-Add-On with the AD5X IFS as an AFC unit, in place of Zmod's built-in AFC.", printer = {zmod = "zmod_afc_full"}},
    -- mcu eheaterboard: only the Creator 5's Klipper has this board
    {id = "c5-usbnic", kind = "printer", title = "C5_USBNIC", repo = "DIEHARDave/C5_USBNIC", about = "Wired Ethernet for the Creator 5 Pro with an RTL8153 USB gigabit adapter. Creator 5 Pro only.", printer = {zmod = "c5_usbnic"}, requires = {all = {"mcu eheaterboard"}}},
    {id = "zmod-update-all", kind = "printer", title = "zmod_update_all", repo = "DIEHARDave/zmod_update_all", about = "Installs every waiting update with one macro and the fewest reboots. Experimental.", printer = {zmod = "zmod_update_all"}, channel = "dev"},
}
