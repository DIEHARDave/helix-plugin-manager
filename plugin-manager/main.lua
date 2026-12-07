-- Printer Plugins for HelixScreen.
--
-- Lists the printer's plugins and turns them on or off, through whatever
-- manages plugins on this printer. One backend per plugin system:
--
-- Zmod (AD5M, AD5X, Creator 5 Pro): no status object, so it reads Zmod's
--   files from the Moonraker "config" root (/opt/config):
--   * a plugin exists when an [update_manager <name>] section of type
--     git_repo points into mod_data/plugins/ (moonraker.conf or the
--     mod_data includes below); ENABLE_PLUGIN refuses a name without one;
--   * a plugin is on when mod_data/plugins.cfg has an
--     [include plugins/<name>/...] line.
--   ENABLE_PLUGIN / DISABLE_PLUGIN NAME=<name> switch it; both end with a
--   FIRMWARE_RESTART, so switching waits for an idle printer.
--
-- FLSUN_Updater (FLSun T1): its Moonraker component flsun_plugins answers
--   server.flsun_plugins.list (each plugin: chosen yes/no and installed)
--   and server.flsun_plugins.set (writes the choice to flsun_plugins.cfg;
--   flsun_updater.service installs or removes it in the background, after
--   any print).
--
-- Snapmaker U1 (paxx12's Extended Firmware): its Firmware Config page sets
--   the firmware's extras, each a setting with two or more options. The
--   paxx_settings Moonraker component (paxx/paxx_settings.py) passes
--   server.paxx_settings.list and .set through; a change runs Firmware
--   Config's own script in the background, which may restart Klipper or
--   Moonraker. A tap opens the setting's options.
--
--   The U1 also gets an Updates tab: plugins kept in
--   /home/lava/printer_data/<name>/ with an update.sh (LaneTag for Klipper,
--   LaneTag for HelixScreen, this plugin), from
--   server.paxx_settings.updates. A tap runs that plugin's update.sh as
--   root through Firmware Config (server.paxx_settings.update), in the
--   background.
--
-- Kiln OS: its own screen has Settings > Printer > Plugins; the Plugins
--   tab only points there. The HelixScreen tab works as on Zmod.
--
-- HelixScreen itself is never listed and never switched from here: that
-- would take the screen away. Zmod's PLUGINS menu and FLSUN_Updater's
-- PLUGINS window still can.

local ZMOD_CONF_FILES = {
    "moonraker.conf",
    "mod_data/extra_plugins.moonraker.conf",
    "mod_data/plugins.moonraker.conf",
    "mod_data/user.moonraker.conf",
}
local ZMOD_PLUGINS_CFG = "mod_data/plugins.cfg"
-- This plugin's own name in Zmod and FLSUN_Updater. It is listed but never
-- turned off from here: that would remove this screen plugin while it runs.
-- The web UI's PLUGINS window (or DISABLE_PLUGIN) still can.
local SELF = "helix-plugin-manager"
-- Never listed, never switched: the screen, and the plugin managers this
-- screen works through. Matched case-insensitively.
local PROTECTED = {
    helixscreen = true, ["helix-screen"] = true, helix = true,
    flsun_updater = true, ["flsun-updater"] = true,
    -- Snapmaker U1 Firmware Config: the page itself, the screen, and what
    -- could lock you out (paxx_settings refuses them too)
    ["firmware-config"] = true, gui = true, ["firmware-upgrade-channel"] = true,
    ssh = true, authorization = true, vpn = true, cloud = true,
}
-- Names that reach G-code or Moonraker: what the plugin folders use.
local NAME_PATTERN = "^[%w][%w_%.%-]*$"
local NAME_MAX = 64
local POLL_MS = 3000

local status_subject = helix.subject.string("status", "Reading the plugin list...")
-- Every status line also goes to the log, so a failure shows there too.
local status = {}
function status:set(text)
    if status_subject:get() ~= text then helix.log.info(text) end
    status_subject:set(text)
end
local hint = helix.subject.string("hint", "")
local tile_line = helix.subject.string("tile_line", "-")
-- The home tile: waiting HelixScreen plugin updates first, else how many
-- plugins are on.
local tile_counts = {on = 0, total = 0, updates = 0}
local function set_tile()
    local c = tile_counts
    if c.updates > 0 then
        tile_line:set(c.updates == 1 and "1 update" or string.format("%d updates", c.updates))
    elseif c.total > 0 then
        tile_line:set(string.format("%d of %d on", c.on, c.total))
    else
        tile_line:set("-")
    end
end
-- Tabs: 0 = Software (System on the U1: Firmware Config), 1 = Updates
-- (U1 only), 2 = HelixScreen (updates for its own plugins)
local tab = helix.subject.int("tab", 0)
local show_tabs = helix.subject.int("show_tabs", 0)
local has_u1_tab = helix.subject.int("has_u1_tab", 0)
-- 0 on Kiln OS: its plugins are switched in its own panel, so the page
-- opens on the HelixScreen tab and has no Software tab.
local has_tab0 = helix.subject.int("has_tab0", 1)
local tab0_label = helix.subject.string("tab0_label", "Software")
local screen_tab_label = helix.subject.string("screen_tab_label", "HelixScreen")
local scr_status = helix.subject.string("scr_status", "")
local scr_hint = helix.subject.string("scr_hint",
    "HelixScreen's own plugins. Refresh asks GitHub for new versions; tap a plugin to update it. The screen loads the new version within a minute or two.")
local updates_tab_label = helix.subject.string("updates_tab_label", "Updates")
local upd_status = helix.subject.string("upd_status", "")
local upd_hint = helix.subject.string("upd_hint",
    "Tap a plugin to update it. The update runs in the background and may restart Klipper or Moonraker; the screen reconnects.")

local backend = nil  -- the detected backend table, or nil
local on_kiln = false  -- Kiln OS: no backend, but the HelixScreen tab works
local plugins = {}   -- name -> {name, title, enabled, installed, info}
local loading = false
local busy = nil     -- name of the plugin being switched
local page = nil
local poll = nil
local chooser = nil  -- the options overlay (Snapmaker U1)
local my_job = nil   -- the U1 change this screen started: {id=, value=}
local updates = {}   -- U1: name -> {name, title, installed, latest, update}
local upd_job = {}   -- U1: the last plugin update (server.paxx_settings.updates job)
local upd_ready = false
local my_update = nil  -- U1: the update this screen started: {name=, started_after=}

local function protected(name)
    return PROTECTED[name:lower()] == true
end

-- Some HelixScreen builds hand back the whole JSON-RPC message
-- ({jsonrpc=, id=, result=}) instead of its result: take the result.
local function unwrap(res, err)
    if type(res) == "table" and res.jsonrpc ~= nil and res.id ~= nil then
        if res.error ~= nil then
            local e = res.error
            return nil, type(e) == "table" and tostring(e.message) or tostring(e)
        end
        return res.result
    end
    return res, err
end

local function rpc(method, params)
    if params == nil then return unwrap(helix.moonraker.call(method)) end
    return unwrap(helix.moonraker.call(method, params))
end

local function query(objects)
    return unwrap(helix.moonraker.query(objects))
end

local choose_title = helix.subject.string("choose_title", "")
local choose_text = helix.subject.string("choose_text", "")
local choosing = nil  -- the setting whose options are shown

local list = helix.ui.table("list", {
    columns = {{title = "Plugin", width = 46}, {title = "State", width = 26}, {title = "From"}},
    on_activate = function(key) ask_toggle(key) end,
})

local function lines(text)
    return (text .. "\n"):gmatch("([^\n]*)\n")
end

-- ---------- Zmod ----------

-- [update_manager <name>] sections: name -> {type=, path=, origin=}. A later
-- file's section adds to or replaces an earlier one's keys, as Moonraker
-- merges a section that appears twice.
local function parse_sections(text, into)
    local cur = nil
    for line in lines(text) do
        line = line:gsub("\r$", "")
        local name = line:match("^%[update_manager%s+([^%]]-)%s*%]")
        if name then
            cur = into[name] or {}
            into[name] = cur
        elseif line:match("^%[") then
            cur = nil
        elseif cur then
            local k, v = line:match("^([%w_]+)%s*[:=]%s*(.-)%s*$")
            if k then cur[k:lower()] = v end
        end
    end
end

local function parse_enabled(text)
    local on = {}
    for line in lines(text) do
        local name = line:match("^%s*%[include%s+plugins/([^/%]]+)/")
        if name then on[name] = true end
    end
    return on
end

local function owner_of(origin)
    if not origin then return "" end
    return origin:match("github%.com[/:]([^/]+)/") or origin:match("://([^/]+)/") or ""
end

local zmod = {
    label = "Zmod",
    restarts_klipper = true,
    hint = "Tap a plugin to turn it on or off. Zmod restarts Klipper after each change.",
}

-- Whether Zmod's own plugins (github.com/ghzserg) that are off are listed.
-- Kept in Moonraker's database, not as a plugin setting: a setting would
-- show on every printer, and this one only means something on Zmod.
local DB_NS = "helix_plugin_manager"
local show_ghzserg = nil  -- nil until read from the database (per connection)
local zmod_btn = helix.subject.int("zmod_btn", 0)
local ghzserg_label = helix.subject.string("ghzserg_label", "Zmod's own: all")

local function ghzserg_show_label()
    ghzserg_label:set(show_ghzserg and "Zmod's own: all" or "Zmod's own: on only")
end

local function read_show_ghzserg()
    if show_ghzserg ~= nil then return end
    local res = rpc("server.database.get_item", {namespace = DB_NS, key = "show_ghzserg"})
    if type(res) == "table" and type(res.value) == "boolean" then
        show_ghzserg = res.value
    else
        show_ghzserg = true
    end
    ghzserg_show_label()
end

function zmod.load()
    read_show_ghzserg()
    local cfg, err = helix.moonraker.download("config", ZMOD_PLUGINS_CFG)
    if not cfg then return nil, err end
    local sections = {}
    for _, path in ipairs(ZMOD_CONF_FILES) do
        local text = helix.moonraker.download("config", path)   -- a missing include is fine
        if text then parse_sections(text, sections) end
    end
    local enabled = parse_enabled(cfg)
    local found = {}
    for entry, s in pairs(sections) do
        local name = s.type == "git_repo" and s.path
            and s.path:match("/mod_data/plugins/([^/%s]+)/?$")
        if name then
            -- The plugin is its folder (plugins.cfg include, ENABLE_PLUGIN NAME=);
            -- the update entry may have another name (ff_nfc -> lanetag-klipper).
            local owner = owner_of(s.origin)
            local repo = s.origin and s.origin:match("github%.com[/:]([^/]+/[^/%s]-)%.git$")
                or s.origin and s.origin:match("github%.com[/:]([^/]+/[^/%s]+)$")
            found[name] = {name = name, title = entry, entry = entry, repo = repo,
                           enabled = enabled[name] == true,
                           installed = enabled[name] == true, zmod_own = owner == "ghzserg",
                           info = owner == "ghzserg" and "Zmod" or owner}
        end
    end
    -- On without an update entry (installed by hand): it can still be turned off.
    for name in pairs(enabled) do
        if not found[name] then
            found[name] = {name = name, title = name, enabled = true, installed = true,
                           info = "no update entry"}
        end
    end
    return found
end

function zmod.set(name, enable)
    local ok, err = helix.gcode((enable and "ENABLE_PLUGIN" or "DISABLE_PLUGIN") .. " NAME=" .. name)
    if not ok then return nil, err end
    return (enable and " turned on" or " turned off") .. ". Klipper restarts."
end

function zmod.visible(p)
    return show_ghzserg ~= false or not p.zmod_own or p.enabled
end

-- ---------- FLSUN_Updater ----------

local flsun = {
    label = "FLSUN_Updater",
    restarts_klipper = false,
    hint = "Tap a plugin to install or remove it. FLSUN_Updater does it in the background, after any print.",
}

function flsun.load()
    local res, err = rpc("server.flsun_plugins.list")
    if not res then
        return nil, "FLSUN_Updater too old for this screen, update it (" .. tostring(err) .. ")"
    end
    if not res.ready then return nil, "FLSUN_Updater is still setting up; try again in a minute" end
    local found = {}
    for _, p in ipairs(res.plugins or {}) do
        if type(p.name) == "string" then
            found[p.name] = {name = p.name, title = p.title or p.name,
                             enabled = p.enabled == true, installed = p.installed == true,
                             info = p.updates == false and "updates off" or ""}
        end
    end
    return found
end

function flsun.set(name, enable)
    local res, err = rpc("server.flsun_plugins.set", {name = name, enabled = enable})
    if not res then return nil, err end
    return enable and " will be installed" or " will be removed"
end

function flsun.visible(p) return true end

-- ---------- Snapmaker U1 (Firmware Config) ----------

local OFF_VALUES = {["false"] = true, none = true, disabled = true}

local paxx = {
    label = "Firmware Config",
    restarts_klipper = true,
    hint = "Tap a setting to pick another option. The change runs in the background and may restart Klipper or Moonraker.",
    job = {},
}

function paxx.load()
    local res, err = rpc("server.paxx_settings.list")
    if not res then return nil, err end
    paxx.job = type(res.job) == "table" and res.job or {}
    local found = {}
    for _, it in ipairs(res.items or {}) do
        if type(it.id) == "string" and type(it.options) == "table" then
            local current = tostring(it.current or "")
            local cur_label = current
            for _, o in ipairs(it.options) do
                if o.value == current then cur_label = o.label or current end
            end
            found[it.id] = {name = it.id, title = it.label or it.id, enabled = not OFF_VALUES[current],
                            installed = not OFF_VALUES[current], info = it.group_label or "",
                            current = current, current_label = cur_label,
                            description = it.description or "", options = it.options}
        end
    end
    -- A change this screen started has ended: say how.
    local j = paxx.job
    if my_job and j.id == my_job.id and j.value == my_job.value and j.running == false then
        if j.result == "ok" then
            helix.ui.toast((j.label or j.id) .. ": " .. (j.option or j.value) .. " done", "success")
        else
            helix.ui.toast((j.label or j.id) .. ": failed: " .. tostring(j.error), "error")
        end
        my_job = nil
    end
    return found
end

function paxx.set(name, value)
    local res, err = rpc("server.paxx_settings.set", {id = name, value = value})
    if not res then return nil, err end
    if res.changed == false then return " already set" end
    my_job = {id = name, value = value}
    return " is changing in the background"
end

function paxx.visible(p) return true end

function paxx.state(p)
    local j = paxx.job
    if j.running and j.id == p.name then return "Changing..." end
    return p.current_label
end

function paxx.pending() return paxx.job.running == true end

-- ---------- detection ----------

-- Returns the backend (or "kiln"), or nil and what each check answered.
local function detect()
    -- printer.objects.query answers {eventtime=, status={<object>=...}}
    local q, qerr = query({ad5x_plugins = {"api_version"}})
    -- Klipper answers an object it doesn't have with an empty table.
    local k = q and q.status and q.status.ad5x_plugins
    if type(k) == "table" and k.api_version ~= nil then return "kiln" end
    -- Asking FLSUN_Updater itself also proves its endpoints are there.
    local f, ferr = rpc("server.flsun_plugins.list")
    if f then return flsun end
    local z, zerr = helix.moonraker.download("config", ZMOD_PLUGINS_CFG)
    if z then return zmod end
    local p, perr = rpc("server.paxx_settings.list")
    if p then return paxx end
    local why = string.format("kiln: %s; flsun: %s; zmod: %s; u1: %s",
        q and "no ad5x_plugins" or tostring(qerr), tostring(ferr), tostring(zerr), tostring(perr))
    helix.log.info("no plugin manager found: " .. why)
    return nil, why
end

-- ---------- the list ----------

local function state_text(p)
    if busy == p.name then return "Working..." end
    if backend and backend.state then return backend.state(p) end
    if p.name == SELF and p.enabled and p.installed then return "On (this screen)" end
    if p.enabled and not p.installed then return "Installing..." end
    if not p.enabled and p.installed then return "Removing..." end
    return p.enabled and "On" or "Off"
end

local function pending()
    if backend and backend.pending then return backend.pending() end
    for _, p in pairs(plugins) do
        if p.enabled ~= p.installed then return true end
    end
    return false
end

local function render()
    local names = {}
    for name, p in pairs(plugins) do
        if backend and backend.visible(p) then names[#names + 1] = name end
    end
    table.sort(names, function(a, b)
        local pa, pb = plugins[a], plugins[b]
        if pa.enabled ~= pb.enabled then return pa.enabled end
        return pa.title:lower() < pb.title:lower()
    end)
    local rows = {}
    for _, name in ipairs(names) do
        local p = plugins[name]
        rows[#rows + 1] = {key = name, p.title, state_text(p), p.info or ""}
    end
    list:set_rows(rows)
    local on, total = 0, 0
    for _, p in pairs(plugins) do
        total = total + 1
        if p.enabled then on = on + 1 end
    end
    tile_counts.on, tile_counts.total = on, total
    set_tile()
    return on, total
end

local load
local load_updates
local screen_entries  -- update entries the HelixScreen tab lists (defined below)

local function update_poll()
    -- FLSUN_Updater works in the background: follow it while the page is open.
    -- Firmware Config (U1) too, while a change runs, and a plugin update.
    local list_pending = (backend == flsun or backend == paxx) and pending()
    local want = page ~= nil and (list_pending or upd_job.running == true or my_update ~= nil)
    if want and not poll then
        poll = helix.timer.every(POLL_MS, function()
            if (backend == flsun or backend == paxx) and pending() then load() end
            if backend == paxx and (upd_job.running or my_update) then load_updates() end
        end)
    elseif not want and poll then
        poll:cancel()
        poll = nil
    end
end

load = function()
    if loading then return end
    if not helix.printer.get("connected") then
        status:set("Not connected to Moonraker")
        return
    end
    loading = true
    local why = nil
    if not backend then
        local found
        found, why = detect()
        if found == "kiln" then
            -- Kiln switches its plugins in its own panel (no plugin call opens
            -- it), so there is no Software tab: the page is the HelixScreen tab.
            loading = false
            on_kiln = true
            plugins = {}
            render()
            show_tabs:set(1)
            has_u1_tab:set(0)
            has_tab0:set(0)
            tab0_label:set("Software")
            tab:set(2)
            status:set("Kiln OS: switch plugins in Settings > Printer > Plugins")
            hint:set("The HelixScreen tab updates HelixScreen's own plugins.")
            return
        end
        backend = found
    end
    if not backend then
        loading = false
        plugins = {}
        render()
        status:set("No plugin manager found (Zmod, FLSUN_Updater or Snapmaker U1 Extended Firmware)")
        hint:set(why and why:sub(1, 300) or "")
        return
    end
    hint:set(backend.hint)
    show_tabs:set(1)
    has_tab0:set(1)
    zmod_btn:set(backend == zmod and 1 or 0)
    has_u1_tab:set(backend == paxx and 1 or 0)
    tab0_label:set(backend == paxx and "System" or "Software")
    if backend ~= paxx and tab:get() == 1 then tab:set(0) end
    local found, err = backend.load()
    if not found then
        loading = false
        plugins = {}
        render()
        status:set(backend.label .. ": " .. tostring(err))
        update_poll()
        return
    end
    for name in pairs(found) do
        if protected(name) then found[name] = nil end
    end
    -- A HelixScreen plugin is listed once, in the HelixScreen tab (this
    -- plugin excepted: it shows here as "On (this screen)").
    if backend ~= paxx then
        local cands, by_entry = {}, {}
        for name, p in pairs(found) do
            local entry = p.entry or name
            by_entry[entry] = name
            cands[#cands + 1] = {name = entry, repo = p.repo}
        end
        for entry in pairs(screen_entries(cands, true)) do
            local name = by_entry[entry]
            if name and name ~= SELF and entry ~= SELF then found[name] = nil end
        end
    end
    loading = false
    plugins = found
    local on, total = render()
    status:set(string.format("%s: %d %s, %d on%s", backend.label, total,
                             backend == paxx and "settings" or "plugins", on,
                             pending() and ", changes in progress" or ""))
    update_poll()
end

-- ---------- switching ----------

local function refuse_reason()
    if busy then return busy .. " is still being switched" end
    if not backend.restarts_klipper then return nil end
    -- Zmod's macros need Klipper; Firmware Config's scripts don't.
    if backend == zmod and helix.printer.get("klippy_state") ~= "ready" then
        return "Klipper is not ready"
    end
    local ps = helix.printer.get("print_state")
    if ps == "printing" or ps == "paused" then
        return "Not while a print is running: the change restarts Klipper"
    end
    if backend == paxx and paxx.job.running then
        return "Another Firmware Config change is still running"
    end
    return nil
end

local function switch(name, enable)
    -- last check before sending
    if protected(name) or not backend or (name == SELF and not enable) then return end
    busy = name
    render()
    if backend == paxx then
        status:set("Changing " .. name .. " to " .. tostring(enable) .. "...")
    else
        status:set((enable and "Turning on " or "Turning off ") .. name .. "...")
    end
    local msg, err = backend.set(name, enable)
    busy = nil
    if not msg then
        helix.ui.toast(name .. ": " .. tostring(err), "error")
    else
        helix.ui.toast(name .. msg, "success")
    end
    load()
end

function ask_toggle(name)
    local p = plugins[name]
    if not p or not backend then return end
    if protected(name) then
        helix.ui.toast(name .. " can't be switched from this screen: use the web UI instead", "warning")
        return
    end
    if not (name:match(NAME_PATTERN) and #name <= NAME_MAX) then
        helix.ui.toast("Unusual plugin name, not sent: " .. name, "error")
        return
    end
    local why = refuse_reason()
    if why then
        helix.ui.toast(why, "warning")
        return
    end
    if backend == paxx then
        open_chooser(p)
        return
    end
    local enable = not p.enabled
    if name == SELF and not enable then
        helix.ui.toast("This is the Printer Plugins screen itself: turn it off in the web UI's PLUGINS window", "warning")
        return
    end
    local msg
    if backend == zmod then
        msg = enable
            and "Zmod turns the plugin on (downloading it first if needed), runs its install script and restarts Klipper."
            or "Zmod turns the plugin off, runs its uninstall script and restarts Klipper. Its files and settings stay."
    else
        msg = enable
            and "FLSUN_Updater downloads and installs the plugin in the background, after any print. It may restart Klipper or Moonraker."
            or "FLSUN_Updater runs the plugin's uninstall script and deletes its folder, after any print. It may restart Klipper or Moonraker."
    end
    helix.ui.confirm((enable and "Turn on " or "Turn off ") .. p.title .. "?", msg, {
        severity = enable and "info" or "warning",
        confirm_text = enable and "Turn on" or "Turn off",
        on_confirm = function() switch(name, enable) end,
    })
end

-- ---------- Snapmaker U1: picking an option ----------

local options = helix.ui.table("options", {
    columns = {{title = "Option", width = 70}, {title = ""}},
    on_activate = function(value) ask_option(value) end,
})

function open_chooser(p)
    choosing = p.name
    choose_title:set(p.title)
    choose_text:set(p.description ~= "" and p.description or "Pick an option.")
    local rows = {}
    for _, o in ipairs(p.options) do
        if type(o.value) == "string" then
            rows[#rows + 1] = {key = o.value, o.label or o.value, o.value == p.current and "current" or ""}
        end
    end
    options:set_rows(rows)
    if not (chooser and chooser.is_open()) then
        chooser = helix.ui.overlay("plugin-manager__choose", {
            on_close = function() chooser = nil end,
        })
    end
end

function ask_option(value)
    local p = choosing and plugins[choosing]
    if chooser then chooser.close() end
    if not p or backend ~= paxx or protected(p.name) then return end
    local opt = nil
    for _, o in ipairs(p.options) do
        if o.value == value then opt = o end
    end
    if not opt then return end
    if value == p.current then
        helix.ui.toast(p.title .. " is already " .. (opt.label or value), "info")
        return
    end
    local why = refuse_reason()
    if why then
        helix.ui.toast(why, "warning")
        return
    end
    local msg = (opt.confirm ~= nil and opt.confirm ~= "") and opt.confirm
        or "Firmware Config runs this option's script in the background, as its web page does. It may restart Klipper or Moonraker; the screen reconnects."
    helix.ui.confirm(p.title .. ": " .. (opt.label or value) .. "?", msg, {
        severity = (opt.confirm ~= nil and opt.confirm ~= "") and "warning" or "info",
        confirm_text = "Change",
        on_confirm = function() switch(p.name, value) end,
    })
end

-- ---------- Snapmaker U1: plugin updates ----------

local upd_list = helix.ui.table("updates", {
    columns = {{title = "Plugin", width = 34}, {title = "Installed", width = 28},
               {title = "Latest", width = 16}, {title = ""}},
    on_activate = function(key) ask_update(key) end,
})

-- The update channel lives on the printer (the paxx_settings component), so
-- the U1-only choice is not a plugin setting every printer would show.
local upd_channel = "release"
local channel_label = helix.subject.string("channel_label", "Channel: release")

local function channel()
    return upd_channel
end

local function upd_state_text(u)
    local j = upd_job
    if j.running and (j.name == u.name or j.name == "all") then return "Updating..." end
    if not j.running and j.result == "error" and (j.name == u.name or j.name == "all") then
        return "Failed"
    end
    if u.installed == "" then return "Update to install" end
    if u.installed:sub(1, 5) == "main@" then return "main" end
    if u.update then return "Update" end
    if u.latest == "" then return "?" end
    return "Up to date"
end

local function render_updates()
    local names = {}
    for name in pairs(updates) do names[#names + 1] = name end
    table.sort(names, function(a, b) return updates[a].title:lower() < updates[b].title:lower() end)
    local rows, n = {}, 0
    for _, name in ipairs(names) do
        local u = updates[name]
        if u.update then n = n + 1 end
        rows[#rows + 1] = {key = name, u.title, u.installed ~= "" and u.installed or "unknown",
                           u.latest ~= "" and u.latest or "?", upd_state_text(u)}
    end
    upd_list:set_rows(rows)
    updates_tab_label:set(n > 0 and string.format("Updates (%d)", n) or "Updates")
    return n
end

load_updates = function()
    if backend ~= paxx then return end
    local res, err = rpc("server.paxx_settings.updates")
    if not res then
        updates = {}
        upd_job = {}
        upd_ready = false
        render_updates()
        upd_status:set("Updates: this needs Printer Plugins 0.3 on the printer side; run its paxx/update.sh as root ("
                       .. tostring(err) .. ")")
        update_poll()
        return
    end
    local found, cands = {}, {}
    for _, p in ipairs(res.plugins or {}) do
        if type(p.name) == "string" then
            found[p.name] = {name = p.name, title = p.title or p.name,
                             installed = tostring(p.installed or ""), latest = tostring(p.latest or ""),
                             update = p.update == true}
            cands[#cands + 1] = {name = p.name, repo = p.repo ~= "" and p.repo or nil}
        end
    end
    -- A HelixScreen plugin is listed once, in the HelixScreen tab.
    for name in pairs(screen_entries(cands, true)) do found[name] = nil end
    updates = found
    upd_job = type(res.job) == "table" and res.job or {}
    upd_ready = res.ready == true
    upd_channel = res.channel == "main" and "main" or "release"
    channel_label:set("Channel: " .. upd_channel)
    -- The update this screen started has ended: say how. A job that began
    -- before ours is not it.
    local j = upd_job
    if my_update and not j.running and j.name == my_update.name
            and (tonumber(j.started) or 0) > my_update.after then
        if j.result == "ok" then
            helix.ui.toast(my_update.title .. ": updated", "success")
        else
            helix.ui.toast(my_update.title .. ": update failed: " .. tostring(j.error or j.last_line), "error")
        end
        my_update = nil
    end
    local n = render_updates()
    local total = 0
    for _ in pairs(updates) do total = total + 1 end
    if not upd_ready then
        upd_status:set(tostring(res.why or "Firmware Config can't run updates"))
    elseif j.running then
        upd_status:set("Updating " .. tostring(j.name) .. ": " .. tostring(j.last_line or ""))
    elseif total == 0 then
        upd_status:set("No other plugins with an update.sh (HelixScreen plugins are in the HelixScreen tab)")
    else
        upd_status:set(string.format("%d %s, %d %s%s", total, total == 1 and "plugin" or "plugins",
                                     n, n == 1 and "update" or "updates",
                                     channel() == "main" and " (channel: main)" or ""))
    end
    update_poll()
end

local function upd_refuse_reason()
    if not upd_ready then return "Firmware Config can't run updates: " .. upd_status:get() end
    if upd_job.running then return "An update is still running" end
    if paxx.job.running then return "A Firmware Config change is still running" end
    local ps = helix.printer.get("print_state")
    if ps == "printing" or ps == "paused" then
        return "Not while a print is running: an update may restart Klipper"
    end
    return nil
end

local function run_update(name, title)
    local res, err = rpc("server.paxx_settings.update", {name = name, channel = channel()})
    if not res then
        helix.ui.toast(title .. ": " .. tostring(err), "error")
    else
        -- Its job is the first one that started after the last one seen.
        my_update = {name = name, title = title, after = tonumber(upd_job.started) or 0}
        helix.ui.toast(title .. ": updating in the background", "info")
    end
    load_updates()
end

function ask_update(name)
    local u = updates[name]
    if not u then return end
    local why = upd_refuse_reason()
    if why then
        helix.ui.toast(why, "warning")
        return
    end
    local target = channel() == "main" and "the newest commit on main" or (u.latest ~= "" and u.latest or "the latest release")
    local msg = "Downloads " .. target .. " from GitHub and runs its install script as root. "
        .. "It may restart Klipper or Moonraker; the screen reconnects."
    if channel() == "release" and not u.update and u.installed ~= "" and u.installed == u.latest then
        msg = "Already on " .. u.installed .. ", so this only checks GitHub again. " .. msg
    elseif channel() == "release" and u.installed:sub(1, 5) == "main@" then
        msg = "Installed from main (" .. u.installed .. "): this goes back to the release. " .. msg
    end
    helix.ui.confirm("Update " .. u.title .. "?", msg, {
        severity = "info",
        confirm_text = "Update",
        on_confirm = function() run_update(name, u.title) end,
    })
end

local function ask_update_all()
    local why = upd_refuse_reason()
    if why then
        helix.ui.toast(why, "warning")
        return
    end
    helix.ui.confirm("Update all plugins?",
        "Runs every plugin's update.sh, one after the other, as root ("
        .. (channel() == "main" and "newest commits on main" or "latest releases")
        .. "). It may restart Klipper and Moonraker; the screen reconnects.", {
        severity = "info",
        confirm_text = "Update all",
        on_confirm = function() run_update("all", "All plugins") end,
    })
end

-- ---------- screen plugins: updates ----------
--
-- The plugins in config/helixscreen/plugins/ and where their updates come
-- from:
--   Zmod, FLSUN_Updater, Kiln: the Moonraker update manager entry of the
--     clone the plugin folder links to (machine.update.*).
--   Snapmaker U1: no update manager; the Updates tab's update.sh entries.
-- The link itself can't be read through Moonraker, so an entry belongs to a
-- folder by, in order:
--   1. the plugin's own manifest.json: "updates": {"entry": "<name>",
--      "repo": "<owner>/<repo>"} (HelixScreen skips keys it doesn't know);
--   2. known_plugins.lua (others add their plugin there by pull request);
--   3. the name: the same as the folder, or with "helix"/"helixscreen" added.
-- A folder with no update entry updates from GitHub releases when its
-- repository is known (next section); with neither, it shows its manifest
-- version and "No update source".

local SCREEN_DIR = "helixscreen/plugins"
-- update entry / plugin folder name -> screen plugin id
local KNOWN = require("known_plugins")

local screen = {}         -- id -> {id, title, version, entry, installed, latest, state, can}

-- The catalog's printer-plugin names ({zmod =, flsun =, u1 =, kiln =}) for
-- a plugin id of kind "printer", or nil for a HelixScreen-only plugin.
local function printer_names(id)
    for _, k in ipairs(KNOWN) do
        if k.id == id and k.kind == "printer" and type(k.printer) == "table" then return k.printer end
    end
    return nil
end
local scr_busy = nil      -- the entry being updated
local scr_loading = false

local scr_list = helix.ui.table("screen", {
    columns = {{title = "Plugin", width = 34}, {title = "Installed", width = 28},
               {title = "Latest", width = 16}, {title = ""}},
    on_activate = function(key) ask_screen_update(key) end,
})

-- s: a screen plugin ({id, updates = manifest "updates" or nil});
-- cands: update sources, {name =, repo = "owner/name" or nil}.
local function entry_for(s, cands)
    local function by_name(n)
        for _, c in ipairs(cands) do
            if c.name == n then return c.name end
        end
    end
    local function by_repo(r)
        r = tostring(r):lower()
        for _, c in ipairs(cands) do
            if c.repo and c.repo:lower() == r then return c.name end
        end
    end
    local u = s.updates
    if type(u) == "table" then
        local n = type(u.entry) == "string" and by_name(u.entry)
            or type(u.repo) == "string" and by_repo(u.repo)
        if n then return n end
    end
    for _, k in ipairs(KNOWN) do
        if k.id == s.id then
            local n = (k.entry and by_name(k.entry)) or (k.repo and by_repo(k.repo))
            if n then return n end
        end
    end
    local id = s.id
    for _, c in ipairs(cands) do
        local n = c.name
        if n == id or n == id .. "-helixscreen" or n == "helixscreen-" .. id
                or n == "helix-" .. id or n == id .. "-helix" then
            return n
        end
    end
    return nil
end

-- Moonraker's git_repo entries as update sources.
local function moonraker_cands(info)
    local cands = {}
    for name, v in pairs(info or {}) do
        if type(v) == "table" and v.configured_type == "git_repo" then
            local repo = (type(v.owner) == "string" and type(v.repo_name) == "string")
                and (v.owner .. "/" .. v.repo_name) or nil
            cands[#cands + 1] = {name = name, repo = repo}
        end
    end
    return cands
end

-- "v0.2.1-0" -> "v0.2.1"; "v0.2.1-3" stays (commits past the tag)
local function short(v)
    v = tostring(v or "")
    return (v:gsub("%-0$", ""))
end

-- ---------- screen plugins: GitHub releases ----------
--
-- A plugin with no update entry (copied in by hand, Kiln, or listed in
-- known_plugins.lua but not installed) whose GitHub repository is known
-- (manifest "updates": {"repo": ..., "path": ...} or known_plugins.lua)
-- comes straight from that repository's latest release: the release's
-- file list (git tree), each file of the plugin's folder from
-- raw.githubusercontent.com, written into config/helixscreen/plugins/<id>
-- through Moonraker's file upload. No git, no update manager, no root.
-- Needs the http permission. GitHub allows 60 requests an hour per
-- address without a login, so the latest release is kept until Refresh.

local GH_API = "https://api.github.com/repos/"
local GH_RAW = "https://raw.githubusercontent.com/"
local GH_MAX_BYTES = 1024 * 1024  -- a plugin folder bigger than this is refused
local gh_latest = {}  -- repo -> {tag =, err =}, until Refresh
-- HelixScreen 1.1.x aborts on a plugin's HTTPS request (seen on an FLSun T1,
-- v1.1.2: the screen crashes and restarts), so GitHub is never asked there.
-- The running version comes from Moonraker's update manager when it lists
-- HelixScreen; a screen it doesn't list (Kiln OS, Snapmaker U1) is asked.
local GH_OLD_SCREEN = "needs HelixScreen 1.2 or newer (1.1 crashes on GitHub requests)"
local gh_off = nil  -- nil, or why GitHub isn't asked

-- Some builds abort on any plugin HTTPS request, whatever the version (the
-- Centauri Carbon one the FLSun T1 runs: 1.1.2 and 1.2.0-alpha.6 both). A
-- flag in Moonraker's database is set before the first request and cleared
-- once one returns; still set at the next start means the screen died
-- mid-request, so GitHub stays off until Refresh on the HelixScreen tab.
local GH_CRASHED = "a GitHub request crashed this screen last time; tap Refresh to try again"
local gh_latch = nil  -- nil (unread), "crashed", "trying" or "ok"

local function gh_latch_set(value)
    rpc("server.database.post_item", {namespace = DB_NS, key = "gh_trying", value = value})
end

local function gh_crashed()
    if gh_latch == nil then
        local res = rpc("server.database.get_item", {namespace = DB_NS, key = "gh_trying"})
        gh_latch = (type(res) == "table" and res.value == true) and "crashed" or "trying"
        if gh_latch == "crashed" then
            helix.log.info("GitHub off: the last request crashed the screen")
        end
    end
    return gh_latch == "crashed"
end

local function gh_get(url, accept)
    if gh_off then return nil, gh_off end
    if gh_crashed() then return nil, GH_CRASHED end
    if not (helix.http and helix.http.get) then
        return nil, "this HelixScreen has no helix.http"
    end
    if gh_latch == "trying" then gh_latch_set(true) end
    local r, err = helix.http.get(url, {timeout_ms = 30000,
        headers = {Accept = accept or "application/vnd.github+json"}})
    if gh_latch == "trying" then
        gh_latch = "ok"
        gh_latch_set(false)
    end
    if not r then return nil, tostring(err) end
    if r.status == 403 or r.status == 429 then
        return nil, "GitHub's rate limit (60 an hour); try again later"
    end
    if r.status == 404 then return nil, "not found on GitHub" end
    if r.status ~= 200 then return nil, "GitHub answered HTTP " .. tostring(r.status) end
    return r.body
end

-- What a failed GitHub request shows in the state column.
local function gh_err_state(err)
    if err == GH_OLD_SCREEN then return "Needs 1.2" end
    if err == GH_CRASHED then return "Crashed" end
    err = tostring(err):lower()
    if err:find("permission", 1, true) then return "Allow http" end
    if err:find("rate limit", 1, true) then return "Rate limit" end
    if err:find("not found", 1, true) then return "No release" end
    return "Offline?"
end

local function gh_err_text(err)
    if gh_err_state(err) == "Allow http" then
        return "allow Printer Plugins' http permission in Settings > Plugins to reach GitHub"
    end
    return tostring(err)
end

-- {repo =, path =} for a screen plugin, or nil.
local function gh_source(s)
    local u = s.updates
    if type(u) == "table" and type(u.repo) == "string" and u.repo:find("^[%w%-%._]+/[%w%-%._]+$") then
        return {repo = u.repo, path = type(u.path) == "string" and u.path or s.id}
    end
    for _, k in ipairs(KNOWN) do
        if k.id == s.id and k.repo then return {repo = k.repo, path = k.path or k.id} end
    end
    return nil
end

-- A failure is kept too, so a rate limit isn't asked again on every load.
local function gh_latest_tag(repo)
    local c = gh_latest[repo]
    if c then return c.tag, c.err end
    local body, err = gh_get(GH_API .. repo .. "/releases/latest")
    local tag
    if body then
        local j = helix.json.decode(body)
        tag = type(j) == "table" and type(j.tag_name) == "string" and j.tag_name ~= "" and j.tag_name or nil
        if not tag then err = "no release on GitHub" end
    end
    gh_latest[repo] = {tag = tag, err = err}
    return tag, err
end

-- "v0.3.0" vs "0.2.1": -1, 0 or 1, on the numbers only.
local function vcmp(a, b)
    local function nums(v)
        local t = {}
        local head = (tostring(v):gsub("^v", "")):match("^[%d%.]*") or ""
        for n in head:gmatch("%d+") do t[#t + 1] = tonumber(n) end
        return t
    end
    local x, y = nums(a), nums(b)
    for i = 1, math.max(#x, #y) do
        local p, q = x[i] or 0, y[i] or 0
        if p ~= q then return p < q and -1 or 1 end
    end
    return 0
end

local function url_path(p)
    return (p:gsub("[^%w%-%._~/]", function(c) return string.format("%%%02X", c:byte()) end))
end

-- Every file under config/<dir>, as paths relative to it.
local function list_files(dir, rel, out)
    local res = rpc("server.files.get_directory", {path = "config/" .. dir, extended = false})
    if not res then return out end
    for _, f in ipairs(res.files or {}) do out[#out + 1] = rel .. f.filename end
    for _, d in ipairs(res.dirs or {}) do
        list_files(dir .. "/" .. d.dirname, rel .. d.dirname .. "/", out)
    end
    return out
end

-- Writes release `tag` of src.repo's src.path folder into the plugin folder
-- `id`. Every file is downloaded before the first one is written, and
-- manifest.json is written last, so a failed download changes nothing.
local function gh_install(id, src, tag, progress)
    progress("Reading " .. src.repo .. " " .. tag .. "...")
    local body, err = gh_get(GH_API .. src.repo .. "/git/trees/" .. url_path(tag) .. "?recursive=1")
    if not body then return nil, err end
    local j = helix.json.decode(body)
    body = nil
    if type(j) ~= "table" or type(j.tree) ~= "table" then return nil, "GitHub sent no file list" end
    if j.truncated then return nil, "the repository is too big to list" end
    local prefix = (src.path == "" or src.path == ".") and "" or (src.path:gsub("/$", "") .. "/")
    local files, total, manifest = {}, 0, nil
    for _, e in ipairs(j.tree) do
        if e.type == "blob" and type(e.path) == "string" and e.path:sub(1, #prefix) == prefix then
            local rel = e.path:sub(#prefix + 1)
            if rel:find("%.%.") or rel:sub(1, 1) == "/" or rel:find("^%.") or rel:find("/%.") then
                -- skip hidden files and anything that climbs out
            else
                files[#files + 1] = {path = e.path, rel = rel, size = tonumber(e.size) or 0}
                total = total + (tonumber(e.size) or 0)
                if rel == "manifest.json" then manifest = #files end
            end
        end
    end
    j = nil
    if not manifest then return nil, src.path .. "/manifest.json is not in " .. tag end
    if total > GH_MAX_BYTES then
        return nil, string.format("%d KB is too big to install from the screen", math.floor(total / 1024))
    end
    for i, f in ipairs(files) do
        progress(string.format("Downloading %s (%d/%d)...", f.rel, i, #files))
        local data, derr = gh_get(GH_RAW .. src.repo .. "/" .. url_path(tag) .. "/" .. url_path(f.path), "*/*")
        if not data then return nil, f.rel .. ": " .. tostring(derr) end
        if #data ~= f.size then
            return nil, string.format("%s: got %d of %d bytes", f.rel, #data, f.size)
        end
        f.data = data
    end
    local dir = SCREEN_DIR .. "/" .. id
    local before = list_files(dir, "", {})
    local function put(f)
        progress("Writing " .. f.rel .. "...")
        local ok, uerr = helix.moonraker.upload("config", dir .. "/" .. f.rel, f.data)
        f.data = nil
        if not ok then return nil, "writing " .. f.rel .. ": " .. tostring(uerr) end
        return true
    end
    for i, f in ipairs(files) do
        if i ~= manifest then
            local ok, perr = put(f)
            if not ok then return nil, perr end
        end
    end
    local ok, perr = put(files[manifest])
    if not ok then return nil, perr end
    -- Files the new version no longer has.
    local keep = {}
    for _, f in ipairs(files) do keep[f.rel] = true end
    for _, rel in ipairs(before) do
        if not keep[rel] then
            rpc("server.files.delete_file", {path = "config/" .. dir .. "/" .. rel})
        end
    end
    return true
end

-- Adds GitHub sources (and the catalog's plugins that aren't installed) to
-- `found`. cands: the update entries, so a catalog plugin whose clone is
-- there but switched off says so instead of offering a second copy.
local function gh_fill(found, cands)
    for _, k in ipairs(KNOWN) do
        if k.repo and not found[k.id] then
            local s = {id = k.id, title = k.title or k.id, version = "", installed = "",
                       latest = "", state = "Install", can = false, missing = true,
                       about = type(k.about) == "string" and k.about or nil,
                       printer = k.kind == "printer" and type(k.printer) == "table" and k.printer or nil,
                       printer_repo = k.repo}
            local n = entry_for(s, cands)
            if n then
                s.state = "Off"
                s.off_entry = n
            end
            found[k.id] = s
        end
    end
    for _, s in pairs(found) do
        -- A printer plugin's screen part comes with the printer plugin: never
        -- from GitHub (its folder is a link into the printer plugin's clone).
        if not s.entry and not s.off_entry and not printer_names(s.id) then
            local src = gh_source(s)
            if src then
                s.gh = src
                scr_status:set("Checking " .. src.repo .. "...")
                local tag, err = gh_latest_tag(src.repo)
                if not tag then
                    s.gh_err = err
                    s.state = gh_err_state(err)
                else
                    s.latest = tag
                    s.can = true
                    if s.missing then
                        s.state = "Install"
                    elseif s.installed == "" or vcmp(s.installed, tag) < 0 then
                        s.state = "Update"
                    else
                        s.state = "Up to date"
                    end
                end
            elseif s.missing then
                found[s.id] = nil
            end
        end
    end
end

local function render_screen()
    local ids = {}
    for id in pairs(screen) do ids[#ids + 1] = id end
    table.sort(ids, function(a, b) return screen[a].title:lower() < screen[b].title:lower() end)
    local rows, n, installed = {}, 0, 0
    for _, id in ipairs(ids) do
        local s = screen[id]
        local state = s.state
        if scr_busy and scr_busy == (s.entry or s.id) then
            state = s.missing and "Installing..." or "Updating..."
        end
        if state == "Update" then n = n + 1 end
        if not s.missing then installed = installed + 1 end
        rows[#rows + 1] = {key = id, s.title,
                           s.installed ~= "" and s.installed or (s.missing and "-" or "?"),
                           s.latest ~= "" and s.latest or "-", state}
    end
    scr_list:set_rows(rows)
    screen_tab_label:set(n > 0 and string.format("HelixScreen (%d)", n) or "HelixScreen")
    tile_counts.updates = n
    set_tile()
    return n, installed, #ids - installed
end

-- The folders in config/helixscreen/plugins and their manifests.
local function read_screen_plugins()
    local res, err = rpc("server.files.get_directory", {path = "config/" .. SCREEN_DIR, extended = false})
    if not res then return nil, err end
    local found = {}
    for _, d in ipairs(res.dirs or {}) do
        local id = d.dirname
        if type(id) == "string" and id:sub(1, 1) ~= "." then
            local title, version, updates = id, "", nil
            local text = helix.moonraker.download("config", SCREEN_DIR .. "/" .. id .. "/manifest.json")
            local m = text and helix.json.decode(text)
            if type(m) == "table" then
                title = type(m.name) == "string" and m.name or id
                version = type(m.version) == "string" and m.version or ""
                updates = type(m.updates) == "table" and m.updates or nil
            end
            found[id] = {id = id, title = title, version = version, entry = nil, updates = updates,
                         installed = version ~= "" and ("v" .. version:gsub("^v", "")) or "",
                         latest = "", state = "No update source", can = false}
        end
    end
    return found
end

-- The update sources (by name) that belong to a screen plugin.
-- The folders change rarely and reading them costs a download per plugin:
-- kept until Refresh, a reconnect or a HelixScreen-tab load.
local screen_cache = nil

-- keep_printer: leave out printer plugins: the Software tab lists them, and
-- the HelixScreen tab doesn't (one row per plugin).
screen_entries = function(cands, keep_printer)
    local set = {}
    if not screen_cache then screen_cache = read_screen_plugins() end
    for _, s in pairs(screen_cache or {}) do
        local n = not s.missing and not (keep_printer and printer_names(s.id)) and entry_for(s, cands)
        if n then set[n] = true end
    end
    return set
end

local function load_screen(do_refresh)
    if scr_loading or not (backend or on_kiln) then return end
    scr_loading = true
    if do_refresh then gh_latest = {} end
    local found, err = read_screen_plugins()
    screen_cache = found
    if not found then
        scr_loading = false
        screen = {}
        render_screen()
        scr_status:set("Can't read " .. SCREEN_DIR .. ": " .. tostring(err))
        return
    end
    local cands = {}
    if backend == paxx then
        local res = rpc("server.paxx_settings.updates")
        local by = {}
        for _, p in ipairs(res and res.plugins or {}) do
            if type(p.name) == "string" then
                cands[#cands + 1] = {name = p.name, repo = p.repo ~= "" and p.repo or nil}
                by[p.name] = p
            end
        end
        for _, s in pairs(found) do
            local name = entry_for(s, cands)
            local p = name and by[name]
            if p then
                s.entry = name
                if p.installed and p.installed ~= "" then s.installed = p.installed end
                s.latest = tostring(p.latest or "")
                s.can = true
                if s.installed:sub(1, 5) == "main@" then s.state = "main"
                elseif p.update then s.state = "Update"
                elseif s.latest == "" then s.state = "?"
                else s.state = "Up to date" end
            end
        end
    else
        if do_refresh then
            -- Ask GitHub again, one entry at a time (a full refresh is slow
            -- and counts against GitHub's rate limit).
            local st = rpc("machine.update.status")
            local cands = moonraker_cands(st and st.version_info)
            for _, s in pairs(found) do
                local name = entry_for(s, cands)
                if name then
                    scr_status:set("Checking " .. name .. "...")
                    local ok, rerr = rpc("machine.update.refresh", {name = name})
                    if not ok then helix.log.info("refresh " .. name .. ": " .. tostring(rerr)) end
                end
            end
        end
        local st, serr = rpc("machine.update.status")
        if not st then
            scr_loading = false
            screen = found
            render_screen()
            scr_status:set("Update manager: " .. tostring(serr))
            return
        end
        local info = st.version_info or {}
        local hs = info.helixscreen
        local ver = type(hs) == "table" and tostring(hs.version or "") or ""
        gh_off = (ver:match("^v?%d") and vcmp(ver, "1.2.0") < 0) and GH_OLD_SCREEN or nil
        cands = moonraker_cands(info)
        for _, s in pairs(found) do
            local name = entry_for(s, cands)
            local v = name and info[name]
            if v then
                s.entry = name
                s.installed = short(v.version)
                s.latest = short(v.remote_version)
                if v.is_dirty or v.is_valid == false or v.corrupt then
                    s.state = v.is_dirty and "Local changes" or "Invalid"
                elseif v.version ~= v.remote_version and v.remote_version ~= "?" then
                    s.state = "Update"
                    s.can = true
                else
                    s.state = "Up to date"
                end
            end
        end
        if st.busy then scr_status:set("The update manager is busy") end
    end
    -- The rows: the folders plus the catalog's plugins not installed. The
    -- cache keeps only the folders (what the Software tab leaves out).
    local rows = {}
    for id, s in pairs(found) do rows[id] = s end
    gh_fill(rows, cands)
    -- One row per plugin: a printer plugin's screen part updates with the
    -- printer plugin, which Software lists, so it isn't listed here too.
    for id, s in pairs(rows) do
        if not s.missing and printer_names(id) then rows[id] = nil end
    end
    scr_loading = false
    screen = rows
    local n, total, more = render_screen()
    if not scr_busy then
        local line = string.format("%d HelixScreen %s, %d %s", total, total == 1 and "plugin" or "plugins",
                                   n, n == 1 and "update" or "updates")
        if more > 0 then line = line .. string.format(", %d to install", more) end
        if gh_latch == "crashed" then line = line .. "; GitHub off (crashed the screen)" end
        scr_status:set(line)
    end
end

-- The screen copies plugin files only on connect or when a file changes
-- under config/helixscreen/plugins/ (helixscreen#2254); an update changes
-- files behind the link, so make and remove an empty folder there.
local function resync_screen()
    local p = "config/" .. SCREEN_DIR .. "/.sync"
    rpc("server.files.post_directory", {path = p})
    rpc("server.files.delete_directory", {path = p, force = true})
end

local function screen_refuse_reason()
    if scr_busy then return scr_busy .. " is still updating" end
    local ps = helix.printer.get("print_state")
    if ps == "printing" or ps == "paused" then return "Not while a print is running" end
    return nil
end

local function screen_update(id)
    local s = screen[id]
    if not s then return end
    if backend == paxx then
        run_update(s.entry, s.title)
        return
    end
    scr_busy = s.entry
    render_screen()
    scr_status:set("Updating " .. s.title .. "...")
    local ok, err = rpc("machine.update.upgrade", {name = s.entry})
    scr_busy = nil
    if not ok then
        helix.ui.toast(s.title .. ": " .. tostring(err), "error")
    else
        resync_screen()
        helix.ui.toast(s.title .. " updated; the screen loads it within a minute or two", "success")
    end
    load_screen(false)
end

local function gh_update(id)
    local s = screen[id]
    if not s or not s.gh then return end
    local why = screen_refuse_reason()
    if why then
        helix.ui.toast(s.title .. ": " .. why, "warning")
        return
    end
    local verb = s.missing and "installed" or "updated"
    scr_busy = id
    render_screen()
    local ok, err = gh_install(id, s.gh, s.latest, function(text) scr_status:set(s.title .. ": " .. text) end)
    scr_busy = nil
    if not ok then
        helix.ui.toast(s.title .. ": " .. tostring(err), "error")
    else
        resync_screen()
        if s.missing then
            helix.ui.toast(s.title .. " installed; turn it on in Settings > Plugins", "success")
        else
            helix.ui.toast(s.title .. " " .. verb .. "; the screen loads it within a minute or two", "success")
        end
    end
    screen_cache = nil
    load_screen(false)
end

local function ask_gh(id)
    local s = screen[id]
    if s.state ~= "Update" and s.state ~= "Install" then
        if s.gh_err then
            helix.ui.toast(s.title .. ": " .. gh_err_text(s.gh_err), "warning")
        else
            helix.ui.toast(s.title .. " is up to date. Refresh asks GitHub again.", "info")
        end
        return
    end
    local why = screen_refuse_reason()
    if why then
        helix.ui.toast(why, "warning")
        return
    end
    local verb = s.missing and "Install" or "Update"
    local what = s.missing and (s.title .. " " .. s.latest)
        or (s.latest .. " (installed: " .. s.installed .. ")")
    helix.ui.confirm(verb .. " " .. s.title .. "?",
        (s.missing and s.about and (s.about .. " ") or "")
        .. "Downloads " .. what .. " from github.com/" .. s.gh.repo .. " into config/" .. SCREEN_DIR .. "/" .. id .. ". "
        .. (s.missing and "Then turn it on in Settings > Plugins."
            or "The screen then loads the new version; a plugin that asks for a new permission waits for you in Settings > Plugins."), {
        severity = "info",
        confirm_text = verb,
        on_confirm = function() gh_update(id) end,
    })
end

-- ---------- screen plugins: printer plugins from the catalog ----------
--
-- A catalog entry with `printer` names a printer plugin that brings its
-- HelixScreen part with it. Install installs the printer plugin with the
-- printer's own plugin system, which adds its Software Updates entry and
-- links the screen part into config/helixscreen/plugins:
--   Zmod: an [update_manager] section in mod_data/user.moonraker.conf,
--         a Moonraker restart (which clones it), then ENABLE_PLUGIN.
--   FLSUN_Updater: its registry installs it in the background.
--   Snapmaker U1: the helix-plugin-update action downloads it (only names
--         on its install list).
--   Kiln OS: needs a clone over SSH, so the dialog says how.

local ZMOD_USER_CONF = "mod_data/user.moonraker.conf"

local function zmod_section(name, repo)
    return "[update_manager " .. name .. "]\n"
        .. "type: git_repo\n"
        .. "channel: stable\n"
        .. "path: /root/printer_data/config/mod_data/plugins/" .. name .. "\n"
        .. "origin: https://github.com/" .. repo .. ".git\n"
        .. "is_system_service: False\n"
        .. "primary_branch: main\n"
end

-- The update manager's entry `name` once Moonraker answers again, or nil.
local function wait_for_entry(name, progress)
    for i = 1, 40 do
        helix.sleep(3000)
        local st = rpc("machine.update.status")
        if st and type(st.version_info) == "table" then
            local v = st.version_info[name]
            if v then return v end
            if i > 5 then return nil end  -- Moonraker is up, the entry isn't
        end
        progress(string.format("Waiting for Moonraker (%ds)...", i * 3))
    end
    return nil
end

local function zmod_install(s, name, progress)
    if not s.off_entry then
        progress("Adding the Software Updates entry...")
        local text = helix.moonraker.download("config", ZMOD_USER_CONF) or ""
        local head = "[update_manager " .. name .. "]"
        if not text:find(head, 1, true) then
            if text ~= "" and text:sub(-1) ~= "\n" then text = text .. "\n" end
            if text ~= "" then text = text .. "\n" end
            text = text .. zmod_section(name, s.printer_repo)
            local ok, err = helix.moonraker.upload("config", ZMOD_USER_CONF, text)
            if not ok then return nil, "writing " .. ZMOD_USER_CONF .. ": " .. tostring(err) end
        end
        progress("Restarting Moonraker...")
        rpc("server.restart")
        local v = wait_for_entry(name, progress)
        if not v then return nil, "Moonraker did not list " .. name .. "; check " .. ZMOD_USER_CONF end
        if v.is_valid == false or v.corrupt then
            progress("Downloading " .. s.printer_repo .. "...")
            local ok, err = rpc("machine.update.recover", {name = name, hard = true})
            if not ok then return nil, "downloading: " .. tostring(err) end
        end
    end
    progress("Turning it on...")
    local ok, err = helix.gcode("ENABLE_PLUGIN NAME=" .. name)
    if not ok then return nil, tostring(err) end
    return "is on. Klipper restarts; then turn " .. s.title .. " on in Settings > Plugins"
end

local function flsun_install(s, name)
    local res, err = rpc("server.flsun_plugins.set", {name = name, enabled = true})
    if not res then
        return nil, tostring(err) .. " (update FLSUN_Updater: older ones don't list " .. name .. ")"
    end
    return "will be installed in the background. Then turn " .. s.title .. " on in Settings > Plugins"
end

local function printer_install(id)
    local s = screen[id]
    if not s then return end
    local why = screen_refuse_reason()
    if why then
        helix.ui.toast(s.title .. ": " .. why, "warning")
        return
    end
    local names = s.printer
    if backend == paxx then
        local uwhy = upd_refuse_reason()
        if uwhy then
            helix.ui.toast(s.title .. ": " .. uwhy, "warning")
            return
        end
        run_update(names.u1, s.title)
        screen_cache = nil
        return
    end
    local name = backend == zmod and names.zmod or names.flsun
    scr_busy = s.id
    render_screen()
    local progress = function(text) scr_status:set(s.title .. ": " .. text) end
    local done, err
    if backend == zmod then
        done, err = zmod_install(s, name, progress)
    else
        done, err = flsun_install(s, name)
    end
    scr_busy = nil
    if not done then
        helix.ui.toast(s.title .. ": " .. tostring(err), "error")
    else
        helix.ui.toast(s.title .. " " .. done, "success")
    end
    screen_cache = nil
    load_screen(false)
end

local function ask_printer(id)
    local s = screen[id]
    local names = s.printer
    if on_kiln or not backend then
        local folder = names.kiln
        helix.ui.toast(s.title .. ": install it over SSH"
            .. (folder and (" into /data/ad5x/plugins/" .. folder .. ", then ENABLE_PLUGIN NAME=" .. folder .. " ROOT=1") or "")
            .. "; see github.com/" .. s.printer_repo, "info")
        return
    end
    local name = backend == zmod and names.zmod or backend == flsun and names.flsun
        or backend == paxx and names.u1
    if not name then
        helix.ui.toast(s.title .. " can't be installed from this screen on " .. backend.label, "info")
        return
    end
    local why = screen_refuse_reason()
    if why then
        helix.ui.toast(why, "warning")
        return
    end
    local how
    if backend == zmod then
        how = s.off_entry and ("Turns on the printer plugin " .. name .. " (ENABLE_PLUGIN), which links its screen part. Klipper restarts.")
            or ("Adds " .. name .. " to Software Updates (" .. ZMOD_USER_CONF .. "), restarts Moonraker so it downloads github.com/"
                .. s.printer_repo .. ", then turns it on (ENABLE_PLUGIN). Klipper restarts.")
    elseif backend == flsun then
        how = "FLSUN_Updater installs the printer plugin " .. name .. " from github.com/" .. s.printer_repo
            .. " in the background, with its Software Updates entry. Klipper restarts."
    else
        how = "Downloads the printer plugin " .. name .. " from github.com/" .. s.printer_repo
            .. " (" .. channel() .. ") and runs its install script as root. Klipper restarts."
    end
    local verb = s.off_entry and "Turn on" or "Install"
    helix.ui.confirm(verb .. " " .. s.title .. "?",
        (s.about and (s.about .. " ") or "") .. how .. " Then turn " .. s.title .. " on in Settings > Plugins.", {
        severity = "info",
        confirm_text = verb,
        on_confirm = function() printer_install(id) end,
    })
end

function ask_screen_update(id)
    local s = screen[id]
    if not s then return end
    if s.printer and s.missing then
        ask_printer(id)
        return
    end
    if s.off_entry then
        helix.ui.toast(s.title .. " is installed (" .. s.off_entry .. ") but off: turn it on in the Software tab", "info")
        return
    end
    if s.gh and not s.entry then
        ask_gh(id)
        return
    end
    if not s.entry then
        helix.ui.toast(s.title .. ": no update source (copied by hand, and its manifest names no GitHub repository)", "info")
        return
    end
    if s.state == "Local changes" or s.state == "Invalid" then
        helix.ui.toast(s.title .. ": the clone has local changes; update it from the web UI", "warning")
        return
    end
    if backend == paxx then
        ask_update(s.entry)
        return
    end
    if s.state ~= "Update" then
        helix.ui.toast(s.title .. " is up to date. Refresh asks GitHub again.", "info")
        return
    end
    local why = screen_refuse_reason()
    if why then
        helix.ui.toast(why, "warning")
        return
    end
    helix.ui.confirm("Update " .. s.title .. "?",
        "Moonraker's update manager updates " .. s.entry .. " from " .. s.installed .. " to " .. s.latest
        .. ". The screen then loads the new version; a plugin that asks for a new permission waits for you in Settings > Plugins.", {
        severity = "info",
        confirm_text = "Update",
        on_confirm = function() screen_update(id) end,
    })
end

-- ---------- scheduled update checks ----------
--
-- While the screen runs, the HelixScreen plugins are checked a few minutes
-- after start and then every 6, 12 or 24 hours (setting "update_check").
-- A new version shows on the home tile and the tab, and as one toast per
-- version (the versions already told about are kept in Moonraker's
-- database). With "auto_install" on, plugins that come from GitHub
-- releases are updated by themselves. Never during a print: a check that
-- falls in one waits until a minute after it ends, and every install
-- checks again first. The screen has no wall clock for plugins, so a
-- restart checks again (a couple of GitHub requests).

local CHECK_HOURS = {["Every 6 hours"] = 6, ["Every 12 hours"] = 12, ["Every 24 hours"] = 24}
local check_timer = nil
local after_print = false  -- a check was skipped for a print
local notified = nil       -- id -> latest version already told about

local function printing()
    local ps = helix.printer.get("print_state")
    return ps == "printing" or ps == "paused"
end

local function checks_on()
    return CHECK_HOURS[helix.settings.get("update_check")] ~= nil
end

local function auto_check()
    if helix.printer.get("connected") == false then return end
    if printing() then
        after_print = true
        return
    end
    if not (backend or on_kiln) then load() end
    if not (backend or on_kiln) or scr_busy or scr_loading then return end
    gh_latest = {}
    load_screen(false)
    if notified == nil then
        local res = rpc("server.database.get_item", {namespace = DB_NS, key = "notified"})
        notified = (type(res) == "table" and type(res.value) == "table") and res.value or {}
    end
    local new, ids = {}, {}
    for id, s in pairs(screen) do
        if s.state == "Update" and s.latest ~= "" then
            ids[#ids + 1] = id
            if notified[id] ~= s.latest then
                new[#new + 1] = s
                notified[id] = s.latest
            end
        end
    end
    if #new > 0 then
        rpc("server.database.post_item", {namespace = DB_NS, key = "notified", value = notified})
    end
    if helix.settings.get("auto_install") then
        -- This plugin last: updating it reloads it.
        table.sort(ids, function(a, b)
            if (a == "plugin-manager") ~= (b == "plugin-manager") then return b == "plugin-manager" end
            return a < b
        end)
        local left = {}
        for _, id in ipairs(ids) do
            local s = screen[id]
            if s and s.gh and not s.entry and s.state == "Update" then
                if printing() then
                    after_print = true
                    return
                end
                gh_update(id)
            elseif s then
                left[#left + 1] = s
            end
        end
        new = {}
        for _, s in ipairs(left) do
            if notified[s.id] == s.latest then new[#new + 1] = s end
        end
    end
    if #new == 1 then
        helix.ui.toast(new[1].title .. " " .. new[1].latest .. " is available: Printer Plugins > HelixScreen", "info")
    elseif #new > 1 then
        helix.ui.toast(#new .. " HelixScreen plugin updates: Printer Plugins > HelixScreen", "info")
    end
end

local function schedule()
    if check_timer then
        check_timer:cancel()
        check_timer = nil
    end
    local h = CHECK_HOURS[helix.settings.get("update_check")]
    if h then check_timer = helix.timer.every(h * 3600 * 1000, auto_check) end
end

helix.settings.on_change("update_check", function() schedule() end)
schedule()
helix.timer.after(3 * 60 * 1000, function()
    if checks_on() then auto_check() end
end)
helix.printer.watch("print_state", function(ps)
    if after_print and ps ~= "printing" and ps ~= "paused" then
        after_print = false
        helix.timer.after(60 * 1000, function()
            if checks_on() then auto_check() end
        end)
    end
end)

-- ---------- entry points ----------

local function open_page()
    if page and page.is_open() then return end
    page = helix.ui.overlay("plugin-manager__page", {
        on_close = function()
            page = nil
            update_poll()
        end,
    })
    load()
    if backend == paxx and tab:get() == 1 then load_updates() end
    if tab:get() == 2 then load_screen(false) end
end

helix.ui.on("open", function() open_page() end)
helix.ui.on("refresh", function()
    local t = tab:get()
    if t == 2 then
        local why = screen_refuse_reason()
        if why then
            helix.ui.toast(why, "warning")
        else
            scr_status:set("Checking for updates...")
            -- A tap is the one way back after a crash (see GH_CRASHED).
            if gh_latch == "crashed" then gh_latch = "trying" end
            load_screen(true)
        end
    elseif backend == paxx and t == 1 then
        screen_cache = nil
        load_updates()
    else
        screen_cache = nil
        load()
    end
end)
helix.ui.on("tab_screen", function()
    if not (backend or on_kiln) then return end
    tab:set(2)
    scr_status:set("Reading the HelixScreen plugins...")
    load_screen(false)
end)
helix.ui.on("tab_settings", function()
    if on_kiln then return end
    tab:set(0)
    load()
end)
helix.ui.on("tab_updates", function()
    if backend ~= paxx then return end
    tab:set(1)
    upd_status:set("Checking for updates...")
    load_updates()
end)
helix.ui.on("update_all", function() ask_update_all() end)

helix.ui.on("toggle_ghzserg", function()
    if backend ~= zmod then return end
    local want = not (show_ghzserg ~= false)
    local ok, err = rpc("server.database.post_item", {namespace = DB_NS, key = "show_ghzserg", value = want})
    if not ok then
        helix.ui.toast("Can't save the choice: " .. tostring(err), "error")
        return
    end
    show_ghzserg = want
    ghzserg_show_label()
    render()
end)
helix.ui.on("toggle_channel", function()
    if backend ~= paxx then return end
    local new = channel() == "main" and "release" or "main"
    local function apply()
        local res, err = rpc("server.paxx_settings.channel", {channel = new})
        if not res then
            helix.ui.toast("Channel: " .. tostring(err), "error")
        end
        load_updates()
    end
    if new == "main" then
        helix.ui.confirm("Update from main?",
            "Updates then take the newest commit on main: work that is not released yet, for trying a fix before it is tagged.", {
            severity = "warning", confirm_text = "Use main", on_confirm = apply,
        })
    else
        apply()
    end
end)

-- Klipper back after a restart (ours or anyone's): the files may have changed.
helix.printer.watch("klippy_state", function(state)
    if state == "ready" and not busy then load() end
end)
helix.printer.watch("connected", function(c)
    if c then
        backend = nil   -- a new connection may be another printer
        on_kiln = false
        screen_cache = nil
        show_ghzserg = nil
        load()
    else
        status:set("Not connected to Moonraker")
    end
end)

load()
