# Zmod Plugins for HelixScreen

A HelixScreen screen plugin for Zmod printers (AD5M, AD5X, Creator 5 Pro). It lists the Zmod plugins on the printer and turns them on or off from the touch screen.

It runs Zmod's own commands, `ENABLE_PLUGIN NAME=<name>` and `DISABLE_PLUGIN NAME=<name>`, so the result is the same as typing them in the Mainsail or Fluidd console. Zmod restarts Klipper after each change.

## What it lists

- **Plugins:** each `[update_manager <name>]` entry of type `git_repo` whose path is in `mod_data/plugins/`. It reads `moonraker.conf`, `mod_data/extra_plugins.moonraker.conf`, `mod_data/plugins.moonraker.conf` and `mod_data/user.moonraker.conf`. These entries are the plugins that `ENABLE_PLUGIN` accepts.
- **On or off:** a plugin is on when `mod_data/plugins.cfg` has an `[include plugins/<name>/...]` line for it.
- **On (no update entry):** a plugin that is on in `plugins.cfg` but has no update entry. You can still turn it off.

The setting "List Zmod's own plugins" hides the plugins from `github.com/ghzserg` that are off.

Changes are refused while a print is running or paused, and while Klipper is not ready.

HelixScreen itself (`helixscreen`) is never listed and can never be switched from this screen, so the screen cannot turn itself off. Use Zmod's `PLUGINS` menu for it.

## Install

1. Add this to `mod_data/user.moonraker.conf`:

   ```ini
   [update_manager zmod_helixplugins]
   type: git_repo
   channel: stable
   path: /root/printer_data/config/mod_data/plugins/zmod_helixplugins
   origin: https://github.com/DIEHARDave/zmod_helixplugins.git
   is_system_service: False
   primary_branch: main
   ```

2. Restart Moonraker.
3. Run `ENABLE_PLUGIN NAME=zmod_helixplugins` in the console. It links `helixscreen/plugins/zmod-plugins` to the plugin's folder.
4. On the screen, go to **Settings > Plugins > Zmod Plugins** and turn it on. The plugin asks for the G-code and Moonraker permissions.
5. Open the list from the plugin's settings, or add the **Zmod Plugins** home tile.

`DISABLE_PLUGIN NAME=zmod_helixplugins` removes the link.

## Permissions

- `gcode`: to send `ENABLE_PLUGIN` and `DISABLE_PLUGIN`.
- `moonraker_write`: to read `plugins.cfg` and the Moonraker config files through Moonraker's file API. The plugin never writes them.

## License

GPL-3.0-or-later
