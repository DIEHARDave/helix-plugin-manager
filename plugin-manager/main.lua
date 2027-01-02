-- Helix Plugins Manager for HelixScreen.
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
-- DeltaKit Updater (FLSun printers): its Moonraker component deltakit answers
--   server.deltakit.list (each plugin: chosen yes/no and installed)
--   and server.deltakit.set (server.flsun_plugins.* before v0.9.3) (writes the choice to deltakit_plugins.cfg;
--   deltakit-updater.service installs or removes it in the background, after
--   any print).
--
-- HydraKit (Sovol M1D): the same as DeltaKit Updater, at server.hydrakit.*
--   (hydrakit_plugins.cfg, hydrakit.service). Both are the backend `flsun`.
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
-- would take the screen away. Zmod's PLUGINS menu and DeltaKit Updater's
-- PLUGINS window still can.

local ZMOD_CONF_FILES = {
    "moonraker.conf",
    "mod_data/extra_plugins.moonraker.conf",
    "mod_data/plugins.moonraker.conf",
    "mod_data/user.moonraker.conf",
}
local ZMOD_PLUGINS_CFG = "mod_data/plugins.cfg"
-- This plugin's own name in Zmod and DeltaKit Updater. It is listed but never
-- turned off from here: that would remove this screen plugin while it runs.
-- The web UI's PLUGINS window (or DISABLE_PLUGIN) still can.
local SELF = "helix-plugin-manager"
-- Never listed, never switched: the screen, and the plugin managers this
-- screen works through. Matched case-insensitively.
local PROTECTED = {
    helixscreen = true, ["helix-screen"] = true, helix = true,
    flsun_updater = true, ["flsun-updater"] = true,
    deltakit_updater = true, ["deltakit-updater"] = true, hydrakit = true,
    -- Snapmaker U1 Firmware Config: the page itself, the screen, and what
    -- could lock you out (paxx_settings refuses them too)
    ["firmware-config"] = true, gui = true, ["firmware-upgrade-channel"] = true,
    ssh = true, authorization = true, vpn = true, cloud = true,
}
-- Names that reach G-code or Moonraker: what the plugin folders use.
local NAME_PATTERN = "^[%w][%w_%.%-]*$"
local NAME_MAX = 64
local POLL_MS = 3000

-- A print is running (or paused). Checked before every dialog AND again when
-- the action runs: a dialog may sit open while a print starts.
local function print_running()
    local ps = helix.printer.get("print_state")
    return ps == "printing" or ps == "paused"
end

-- "v0.2.1-0" -> "v0.2.1"; "v0.2.1-3" stays (commits past the tag)
local function short_version(v)
    v = tostring(v or "")
    return (v:gsub("%-0$", ""))
end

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
local tile_counts = {on = 0, total = 0, updates = 0, sw_updates = 0}
local function set_tile()
    local c = tile_counts
    local n = c.updates + c.sw_updates
    if n > 0 then
        tile_line:set(n == 1 and "1 update" or string.format("%d updates", n))
    elseif c.total > 0 then
        tile_line:set(string.format("%d of %d on", c.on, c.total))
    else
        tile_line:set("-")
    end
end
-- Tabs: 0 = Software (System on the U1: Firmware Config), 1 = Updates
-- (U1 only), 2 = HelixScreen (updates for its own plugins), 3 = Community
-- (the catalog: install, and remove what was installed here)
local tab = helix.subject.int("tab", 0)
local show_tabs = helix.subject.int("show_tabs", 0)
local has_u1_tab = helix.subject.int("has_u1_tab", 0)
-- 0 on Kiln OS: its plugins are switched in its own panel, so the page
-- opens on the HelixScreen tab and has no Software tab.
local has_tab0 = helix.subject.int("has_tab0", 1)
local tab0_label = helix.subject.string("tab0_label", "Software")
-- Software tab (Zmod, DeltaKit Updater): plugins with an update in Moonraker's
-- update manager; the Update all button shows while there are any.
local sw_updates = helix.subject.int("sw_updates", 0)
local screen_tab_label = helix.subject.string("screen_tab_label", "HelixScreen")
local scr_status = helix.subject.string("scr_status", "")
local scr_hint = helix.subject.string("scr_hint",
    "HelixScreen's own plugins. Refresh asks GitHub for new versions; tap a plugin to update it. The screen loads the new version within a minute or two.")
local updates_tab_label = helix.subject.string("updates_tab_label", "Updates")
local comm_status = helix.subject.string("comm_status", "")
local comm_hint = helix.subject.string("comm_hint",
    "Plugins you can install, and updates for the ones you have, however they were installed. Plugins installed here can be removed here.")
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
local choose_mode = nil  -- what the options overlay shows: "paxx" (a U1 setting), "sw" (update or switch) or "screen" (settings or update)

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
            -- the update entry may have another name (lanetag-klipper for the ff_nfc folder
            -- up to LaneTag for Klipper 0.11).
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

-- ---------- DeltaKit Updater and HydraKit ----------

-- key: its name in the catalog's `printer` and `firmware`. use_hydrakit()
-- makes it HydraKit's.
local flsun = {
    label = "DeltaKit Updater",
    key = "flsun",
    restarts_klipper = false,
    hint = "Tap a plugin to install or remove it. DeltaKit Updater does it in the background, after any print.",
}

-- The DeltaKit Updater's endpoints: server.deltakit.*, or before its v0.9.3
-- only server.flsun_plugins.*.
local dk_prefix = "server.deltakit."

local function dk_rpc(name, params)
    local res, err = rpc(dk_prefix .. name, params)
    if not res and dk_prefix == "server.deltakit."
       and tostring(err):lower():find("not found", 1, true) then
        local old, old_err = rpc("server.flsun_plugins." .. name, params)
        if old then dk_prefix = "server.flsun_plugins." end
        return old, old_err
    end
    return res, err
end

local function use_hydrakit()
    dk_prefix = "server.hydrakit."
    flsun.label = "HydraKit"
    flsun.key = "hydrakit"
    flsun.hint = "Tap a plugin to install or remove it. HydraKit does it in the background, after any print."
end

function flsun.load()
    local res, err = dk_rpc("list")
    if not res then
        return nil, flsun.label .. " too old for this screen, update it (" .. tostring(err) .. ")"
    end
    if not res.ready then return nil, flsun.label .. " is still setting up; try again in a minute" end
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
    local res, err = dk_rpc("set", {name = name, enabled = enable})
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
    -- Asking DeltaKit Updater itself also proves its endpoints are there.
    local f, ferr = dk_rpc("list")
    if f then return flsun end
    if rpc("server.hydrakit.list") then
        use_hydrakit()
        return flsun
    end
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

local function base_state(p)
    if backend and backend.state then return backend.state(p) end
    if p.name == SELF and p.enabled and p.installed then return "On (this screen)" end
    if p.enabled and not p.installed then return "Installing..." end
    if not p.enabled and p.installed then return "Removing..." end
    return p.enabled and "On" or "Off"
end

local function state_text(p)
    if busy == p.name then return p.updating and "Updating..." or "Working..." end
    local st = base_state(p)
    if p.update then st = st .. ", update" end
    return st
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
    local on, total, upd = 0, 0, 0
    for _, p in pairs(plugins) do
        total = total + 1
        if p.enabled then on = on + 1 end
        if p.update and backend and backend.visible(p) then upd = upd + 1 end
    end
    tile_counts.on, tile_counts.total, tile_counts.sw_updates = on, total, upd
    sw_updates:set(upd)
    if backend ~= paxx then
        tab0_label:set(upd > 0 and string.format("Software (%d)", upd) or "Software")
    end
    set_tile()
    return on, total
end

local load
local load_updates
local load_comm  -- the Get Plugins tab (defined below)
local screen_entries  -- update entries the HelixScreen tab lists (defined below)
local catalog_load_saved  -- the catalog kept in the database (defined below)

-- Updates one update manager entry. Moonraker 0.9 (the Sovol M1D's) has the
-- same call as "client".
local function upgrade_entry(entry)
    local res, err = rpc("machine.update.upgrade", {name = entry})
    if not res and tostring(err):lower():find("method not found", 1, true) then
        return rpc("machine.update.client", {name = entry})
    end
    return res, err
end

-- Moonraker's update manager for the Software tab's plugins (Zmod,
-- DeltaKit Updater): each plugin's entry (its [update_manager] section) gets
-- p.update = {entry, from, to} when a newer version is out, or p.upd_note
-- when its clone can't update (local changes, invalid). refresh: ask GitHub
-- again, one entry at a time (a full refresh is slow and counts against
-- GitHub's rate limit). Returns Moonraker's busy flag.
local function fill_updates(found, refresh)
    if backend ~= zmod and backend ~= flsun then return false end
    if refresh then
        for _, p in pairs(found) do
            local entry = p.entry or p.name
            status:set("Checking " .. entry .. "...")
            local ok, err = rpc("machine.update.refresh", {name = entry})
            if not ok then helix.log.info("refresh " .. entry .. ": " .. tostring(err)) end
        end
    end
    local st = rpc("machine.update.status")
    local info = st and st.version_info or {}
    for _, p in pairs(found) do
        local entry = p.entry or p.name
        local v = info[entry]
        p.update, p.upd_note = nil, nil
        if type(v) == "table" and v.configured_type == "git_repo" then
            p.entry = entry
            if v.is_dirty or v.is_valid == false or v.corrupt then
                p.upd_note = v.is_dirty and "local changes" or "invalid clone"
            elseif v.version ~= v.remote_version and v.remote_version ~= "?"
                    and (tonumber(v.commits_behind_count) or #(v.commits_behind or {})) > 0 then
                p.update = {entry = entry, from = short_version(v.version), to = short_version(v.remote_version)}
            end
        end
    end
    return st and st.busy == true
end

local function update_poll()
    -- DeltaKit Updater works in the background: follow it while the page is open.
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

load = function(refresh)
    if loading then return end
    if not helix.printer.get("connected") then
        status:set("Not connected to Moonraker")
        return
    end
    loading = true
    if catalog_load_saved then catalog_load_saved() end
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
        status:set("No plugin manager found (Zmod, DeltaKit Updater, HydraKit or Snapmaker U1 Extended Firmware)")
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
    local upd_busy = fill_updates(found, refresh)
    loading = false
    plugins = found
    local on, total = render()
    local n = sw_updates:get()
    status:set(string.format("%s: %d %s, %d on%s%s%s", backend.label, total,
                             backend == paxx and "settings" or "plugins", on,
                             n > 0 and string.format(", %d %s", n, n == 1 and "update" or "updates") or "",
                             pending() and ", changes in progress" or "",
                             upd_busy and "; the update manager is busy" or ""))
    if backend ~= paxx then
        hint:set(n > 0 and (backend.hint .. " A plugin with an update: tap it to update it.") or backend.hint)
    end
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
    if backend.restarts_klipper and print_running() then
        helix.ui.toast("Not done: a print started. The change restarts Klipper.", "warning")
        return
    end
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
    if p.update then
        open_sw_chooser(p)
        return
    end
    ask_switch(p)
end

function ask_switch(p)
    local name = p.name
    local enable = not p.enabled
    if name == SELF and not enable then
        helix.ui.toast("This is the Helix Plugins Manager screen itself: turn it off in the web UI's PLUGINS window", "warning")
        return
    end
    local msg
    if backend == zmod then
        msg = enable
            and "Zmod turns the plugin on (downloading it first if needed), runs its install script and restarts Klipper."
            or "Zmod turns the plugin off, runs its uninstall script and restarts Klipper. Its files and settings stay."
    else
        msg = enable
            and flsun.label .. " downloads and installs the plugin in the background, after any print. It may restart Klipper or Moonraker."
            or flsun.label .. " runs the plugin's uninstall script and deletes its folder, after any print. It may restart Klipper or Moonraker."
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
    choose_mode = "paxx"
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
    if chooser then chooser.close() end
    if choose_mode == "screen" then
        if value == "settings" then
            open_plugin_settings(choosing)
        elseif value == "update" then
            ask_screen_update(choosing, true)
        end
        return
    end
    local p = choosing and plugins[choosing]
    if choose_mode == "sw" then
        if not p or backend == paxx then return end
        if value == "update" then ask_sw_update(p.name) else ask_switch(p) end
        return
    end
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
        upd_status:set("Updates: this needs Helix Plugins Manager 0.3 on the printer side; run its paxx/update.sh as root ("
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
            helix.ui.toast(my_update.title .. ": " .. (my_update.done or "updated"), "success")
        else
            helix.ui.toast(my_update.title .. ": " .. (my_update.what or "update") .. " failed: "
                .. tostring(j.error or j.last_line), "error")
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
    if print_running() then
        helix.ui.toast(title .. ": not updated, a print started", "warning")
        return
    end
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
--   Zmod, DeltaKit Updater, Kiln: the Moonraker update manager entry of the
--     clone the plugin folder links to (machine.update.*).
--   Snapmaker U1: no update manager; the Updates tab's update.sh entries.
-- The link itself can't be read through Moonraker, so an entry belongs to a
-- folder by, in order:
--   1. the plugin's own manifest.json: "updates": {"entry": "<name>",
--      "repo": "<owner>/<repo>"} (HelixScreen skips keys it doesn't know);
--   2. the catalog (catalog.json; others add their plugin there by pull request);
--   3. the name: the same as the folder, or with "helix"/"helixscreen" added.
-- A folder with no update entry updates from GitHub releases when its
-- repository is known (next section); with neither, it shows its manifest
-- version and "Installed by hand". Every folder is listed: a printer
-- plugin's screen part too (it updates with the printer plugin).

local SCREEN_DIR = "helixscreen/plugins"
-- The catalog: catalog.json from GitHub, else the copy kept in Moonraker's
-- database, else the one bundled with the plugin (see "the catalog from
-- GitHub" below).
local KNOWN = require("known_plugins")
local catalog_from = "bundled"  -- "bundled", "saved" or "GitHub"

local screen = {}         -- id -> {id, title, version, entry, installed, latest, state, can}

-- The catalog's printer-plugin names ({zmod =, flsun =, hydrakit =, u1 =, kiln =}) for
-- a plugin id of kind "printer", or nil for a HelixScreen-only plugin.
local function printer_names(id)
    for _, k in ipairs(KNOWN) do
        if k.id == id and k.kind == "printer" and type(k.printer) == "table" then return k.printer end
    end
    return nil
end
-- The name of the printer plugin a screen part comes with (its catalog
-- title), or nil.
local function printer_title(id)
    for _, k in ipairs(KNOWN) do
        if k.id == id and k.kind == "printer" then return k.title or k.id end
    end
    return nil
end
local scr_busy = nil      -- the entry being updated
local scr_loading = false

local scr_list = helix.ui.table("screen", {
    columns = {{title = "Plugin", width = 34}, {title = "Installed", width = 28},
               {title = "Latest", width = 16}, {title = ""}},
    on_activate = function(key) open_screen_menu(key) end,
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
-- in the catalog but not installed) whose GitHub repository is known
-- (manifest "updates": {"repo": ..., "path": ...} or the catalog)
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

local B64 = {}
for i = 1, 64 do
    B64[("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"):byte(i)] = i - 1
end
local function b64decode(s)
    local out, n = {}, 0
    for i = 1, #s - 3, 4 do
        local a, b, c, d = s:byte(i, i + 3)
        local x = (B64[a] << 18) | (B64[b] << 12) | ((B64[c] or 0) << 6) | (B64[d] or 0)
        n = n + 1
        if d == 61 then  -- "="
            out[n] = c == 61 and string.char(x >> 16) or string.char(x >> 16, (x >> 8) & 255)
        else
            out[n] = string.char(x >> 16, (x >> 8) & 255, x & 255)
        end
    end
    return table.concat(out)
end

-- On the FLSun T1, DeltaKit Updater's Moonraker component fetches from GitHub
-- for the screen (its HelixScreen build aborts on a plugin's own request to
-- a host name). Text comes back as is, other files as base64 (decoding
-- a big file here would take longer than a plugin may run).
-- nil = not asked yet, true/false = it has the endpoint.
local gh_proxy = nil

local function gh_proxy_get(url, accept)
    local res, err = dk_rpc("github", {url = url, accept = accept})
    if not res then
        if gh_proxy == nil and tostring(err):lower():find("not found", 1, true) then
            gh_proxy = false
            return nil, nil
        end
        return nil, tostring(err)
    end
    gh_proxy = true
    local body = res.text
    if type(body) ~= "string" then body = b64decode(res.body or "") end
    return {status = tonumber(res.status) or 0, body = body}
end

local function gh_get(url, accept)
    if backend == flsun and gh_proxy ~= false then
        local r, err = gh_proxy_get(url, accept or "application/vnd.github+json")
        if r or err or gh_proxy then
            if not r then return nil, err end
            if r.status == 403 or r.status == 429 then
                return nil, "GitHub's rate limit (60 an hour); try again later"
            end
            if r.status == 404 then return nil, "not found on GitHub" end
            if r.status ~= 200 then return nil, "GitHub answered HTTP " .. tostring(r.status) end
            return r.body
        end
    end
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
        return "allow Helix Plugins Manager's http permission in Settings > Plugins to reach GitHub"
    end
    return tostring(err)
end

-- ---------- the catalog from GitHub ----------
--
-- catalog.json in this plugin's repository is the catalog. It is read from
-- the main branch, so a plugin added there shows on every screen without a
-- new release of Helix Plugins Manager. It is read when the Community or
-- HelixScreen tab loads (once per start; Refresh reads it again) and at
-- each scheduled update check. The last good copy is kept in Moonraker's
-- database for the next start; with neither, the bundled known_plugins.lua.
-- Each entry is checked before it is used, by the rules
-- tools/make_catalog.py applies: names that reach a G-code command or a
-- path must be plain names. An entry this version can't handle (a kind it
-- doesn't know, or one that "needs" a feature it lacks) is left out, so an
-- older Helix Plugins Manager never offers what it can't install.

local CATALOG_URL = GH_RAW .. "DIEHARDave/helix-plugin-manager/main/catalog.json"
local CATALOG_FORMAT = 1
local CATALOG_MAX = 256 * 1024
-- The feature names an entry's "needs" may list that this version has.
local FEATURES = {}
local catalog_read = false  -- GitHub asked since start (or since a Refresh)
local catalog_saved = false -- the database copy looked at

local function plain(v, max)
    return type(v) == "string" and #v > 0 and #v <= max and not v:find("[\r\n]")
end
local function name_ok(v)
    return type(v) == "string" and #v <= 64 and v:match("^[%w%._%-]+$") ~= nil
end
local function id_ok(v)
    return type(v) == "string" and #v <= 32 and v:match("^[a-z][a-z0-9%-]+$") ~= nil
end

-- A checked copy of one entry, or nil and why it is left out.
local function catalog_entry(e)
    if type(e) ~= "table" then return nil, "not an object" end
    if not id_ok(e.id) then return nil, "bad id" end
    local kind = e.kind == nil and "screen" or e.kind
    if kind ~= "screen" and kind ~= "printer" then
        return nil, "kind " .. tostring(kind) .. " needs a newer Helix Plugins Manager"
    end
    if e.needs ~= nil then
        if type(e.needs) ~= "table" then return nil, "bad needs" end
        for _, f in pairs(e.needs) do
            if not FEATURES[f] then return nil, "needs " .. tostring(f) .. " (a newer Helix Plugins Manager)" end
        end
    end
    if not (type(e.repo) == "string" and #e.repo <= 128 and e.repo:match("^[%w%._%-]+/[%w%._%-]+$")) then
        return nil, "bad repo"
    end
    local k = {id = e.id, kind = kind, repo = e.repo}
    if e.title ~= nil then
        if not plain(e.title, 64) then return nil, "bad title" end
        k.title = e.title
    end
    if e.about ~= nil then
        if not plain(e.about, 400) then return nil, "bad about" end
        k.about = e.about
    end
    if e.path ~= nil then
        local p = e.path
        if not (type(p) == "string" and #p <= 128 and p:match("^[%w%._%-/]+$")) then return nil, "bad path" end
        local segs = 0
        for seg in (p .. "/"):gmatch("([^/]*)/") do
            if seg == "" or seg == "." or seg == ".." then return nil, "bad path" end
            segs = segs + 1
        end
        if segs == 0 then return nil, "bad path" end
        k.path = p
    end
    if e.entry ~= nil then
        if not name_ok(e.entry) then return nil, "bad entry" end
        k.entry = e.entry
    end
    if e.printer ~= nil then
        if kind ~= "printer" or type(e.printer) ~= "table" then return nil, "bad printer" end
        k.printer = {}
        for _, key in ipairs({"zmod", "flsun", "hydrakit", "u1", "kiln"}) do
            local v = e.printer[key]
            if v ~= nil then
                if not name_ok(v) then return nil, "bad printer." .. key end
                k.printer[key] = v
            end
        end
    elseif kind == "printer" then
        return nil, "no printer names"
    end
    if e.printer_old ~= nil then
        if kind ~= "printer" or type(e.printer_old) ~= "table" then return nil, "bad printer_old" end
        k.printer_old = {}
        for _, key in ipairs({"zmod", "flsun", "hydrakit", "u1", "kiln"}) do
            local v = e.printer_old[key]
            if v ~= nil then
                if not name_ok(v) then return nil, "bad printer_old." .. key end
                k.printer_old[key] = v
            end
        end
    end
    if e.with ~= nil then
        if type(e.with) ~= "table" then return nil, "bad with" end
        k.with = {}
        for _, w in ipairs(e.with) do
            if not id_ok(w) then return nil, "bad with" end
            k.with[#k.with + 1] = w
        end
    end
    if e.channel ~= nil then
        if e.channel ~= "stable" and e.channel ~= "dev" then return nil, "bad channel" end
        k.channel = e.channel
    end
    if e.community ~= nil then
        if type(e.community) ~= "boolean" then return nil, "bad community" end
        k.community = e.community
    end
    if e.firmware ~= nil then
        -- The firmware the entry is offered on: zmod, flsun, hydrakit, u1, kiln, or
        -- klipper (any other Klipper printer). Names this version doesn't
        -- know are kept: they simply never match.
        if type(e.firmware) ~= "table" or #e.firmware == 0 then return nil, "bad firmware" end
        k.firmware = {}
        for _, f in ipairs(e.firmware) do
            if not (type(f) == "string" and f:match("^[a-z0-9_]+$") and #f <= 32) then return nil, "bad firmware" end
            k.firmware[#k.firmware + 1] = f
        end
    end
    if e.requires ~= nil then
        -- Klipper objects the printer must have for the entry to be
        -- offered: every one in "all", at least one in "any".
        if type(e.requires) ~= "table" then return nil, "bad requires" end
        k.requires = {}
        for _, key in ipairs({"all", "any"}) do
            local l = e.requires[key]
            if l ~= nil then
                if type(l) ~= "table" or #l == 0 then return nil, "bad requires." .. key end
                k.requires[key] = {}
                for _, o in ipairs(l) do
                    if not (plain(o, 64) and o:match("^[%w_%.%- ]+$")) then return nil, "bad requires." .. key end
                    k.requires[key][#k.requires[key] + 1] = o
                end
            end
        end
        for key in pairs(e.requires) do
            if key ~= "all" and key ~= "any" then return nil, "requires." .. tostring(key) .. " needs a newer Helix Plugins Manager" end
        end
    end
    if e.unless ~= nil then
        -- Klipper objects that keep the entry from being offered: a plugin
        -- that takes this one's place is on.
        if type(e.unless) ~= "table" or #e.unless == 0 then return nil, "bad unless" end
        k.unless = {}
        for _, o in ipairs(e.unless) do
            if not (plain(o, 64) and o:match("^[%w_%.%- ]+$")) then return nil, "bad unless" end
            k.unless[#k.unless + 1] = o
        end
    end
    return k
end

-- The printer's Klipper objects as a set, or nil when Klipper can't be
-- asked (then nothing is left out for want of them).
local function klipper_objects()
    local res = rpc("printer.objects.list")
    if type(res) ~= "table" or type(res.objects) ~= "table" then return nil end
    local set = {}
    for _, o in ipairs(res.objects) do set[o] = true end
    return set
end

-- This printer's firmware, as an entry's "firmware" names it.
local function firmware_id()
    if on_kiln then return "kiln" end
    if backend == zmod then return "zmod" end
    if backend == flsun then return flsun.key end
    if backend == paxx then return "u1" end
    return "klipper"
end

-- Whether the entry is offered on this printer's firmware.
local function for_firmware(k)
    if type(k.firmware) ~= "table" then return true end
    local me = firmware_id()
    for _, f in ipairs(k.firmware) do
        if f == me then return true end
    end
    return false
end

-- Whether the printer has what the entry's "requires" asks for, and nothing
-- its "unless" names.
local function has_required(k, objs)
    if not objs then return true end
    for _, o in ipairs(k.unless or {}) do
        if objs[o] then return false end
    end
    local req = k.requires
    if not req then return true end
    for _, o in ipairs(req.all or {}) do
        if not objs[o] then return false end
    end
    if req.any then
        for _, o in ipairs(req.any) do
            if objs[o] then return true end
        end
        return false
    end
    return true
end

-- A decoded catalog.json -> the list of usable entries, or nil and why.
local function catalog_check(cat)
    if type(cat) ~= "table" or cat.format ~= CATALOG_FORMAT or type(cat.plugins) ~= "table" then
        return nil, "not a format " .. CATALOG_FORMAT .. " catalog"
    end
    local list, seen = {}, {}
    for _, e in ipairs(cat.plugins) do
        local k, why = catalog_entry(e)
        if not k then
            helix.log.info("catalog: left out " .. tostring(type(e) == "table" and e.id or "?") .. ": " .. why)
        elseif not seen[k.id] then
            seen[k.id] = true
            list[#list + 1] = k
        end
    end
    if #list == 0 then return nil, "no usable entries" end
    return list
end

-- The copy kept in the database, read once per start.
catalog_load_saved = function()
    if catalog_saved then return end
    catalog_saved = true
    local res = rpc("server.database.get_item", {namespace = DB_NS, key = "catalog"})
    local list = type(res) == "table" and catalog_check(res.value) or nil
    if list and catalog_from == "bundled" then
        KNOWN = list
        catalog_from = "saved"
    end
end

-- Reads catalog.json from GitHub, once per start unless `force`. On a
-- failure the catalog in use stays.
local function catalog_fetch(force)
    catalog_load_saved()
    if catalog_read and not force then return end
    catalog_read = true
    local body, err = gh_get(CATALOG_URL, "application/json")
    if not body then
        helix.log.info("catalog: " .. tostring(err) .. "; using the " .. catalog_from .. " copy")
        return
    end
    if #body > CATALOG_MAX then
        helix.log.warn("catalog: too big; using the " .. catalog_from .. " copy")
        return
    end
    local cat, derr = helix.json.decode(body)
    local list, why = catalog_check(cat)
    if not list then
        helix.log.warn("catalog: " .. tostring(why or derr) .. "; using the " .. catalog_from .. " copy")
        return
    end
    KNOWN = list
    catalog_from = "GitHub"
    -- The document itself, so the next start checks it again.
    rpc("server.database.post_item", {namespace = DB_NS, key = "catalog", value = cat})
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

-- Adds GitHub sources to `found` (the installed folders). The catalog's
-- plugins that aren't installed are in the Community tab.
local function gh_fill(found, cands)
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
            local title, version, updates, has_settings = id, "", nil, false
            local text = helix.moonraker.download("config", SCREEN_DIR .. "/" .. id .. "/manifest.json")
            local m = text and helix.json.decode(text)
            if type(m) == "table" then
                title = type(m.name) == "string" and m.name or id
                version = type(m.version) == "string" and m.version or ""
                updates = type(m.updates) == "table" and m.updates or nil
                -- What Settings > Plugins opens for it: a settings_overlay
                -- component, else the screen generated from `settings`.
                has_settings = (type(m.settings_overlay) == "string" and m.settings_overlay ~= "")
                    or (type(m.settings) == "table" and #m.settings > 0)
            end
            found[id] = {id = id, title = title, version = version, entry = nil, updates = updates,
                         has_settings = has_settings,
                         installed = version ~= "" and ("v" .. version:gsub("^v", "")) or "",
                         latest = "", state = "Installed by hand", can = false}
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
    -- After the HelixScreen version check above: a screen that crashes on
    -- GitHub requests is never sent one.
    catalog_fetch(do_refresh)
    gh_fill(rows, cands)
    -- A printer plugin's screen part is listed too. With no update entry of
    -- its own here, it says what it comes with (it updates with that).
    for id, s in pairs(rows) do
        if not s.missing and not s.entry and printer_names(id) then s.state = "With printer plugin" end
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
    if print_running() then
        helix.ui.toast(s.title .. ": not updated, a print started", "warning")
        return
    end
    scr_busy = s.entry
    render_screen()
    scr_status:set("Updating " .. s.title .. "...")
    local ok, err = upgrade_entry(s.entry)
    scr_busy = nil
    if not ok then
        helix.ui.toast(s.title .. ": " .. tostring(err), "error")
    else
        resync_screen()
        helix.ui.toast(s.title .. " updated; the screen loads it within a minute or two", "success")
    end
    load_screen(false)
    if tab:get() == 3 then load_comm(false) end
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
    if tab:get() == 3 then load_comm(false) end
end

-- direct: the user already picked Update in the row's menu, so no second question.
local function ask_gh(id, direct)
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
    if direct then
        gh_update(id)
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

-- ---------- Community tab: the catalog ----------
--
-- Every plugin in the catalog that isn't installed, with Install, and
-- the ones this screen installed, with Remove. A plugin installed another
-- way (by hand, Zmod's or DeltaKit Updater's own menus, its own installer) is
-- not listed: it is removed the way it was installed. Once installed, a
-- plugin is listed and updated in its own tab: kind "screen" in the
-- HelixScreen tab, kind "printer" in Software (Updates on the U1).
--
-- What this screen installed is kept in Moonraker's database
-- (namespace helix_plugin_manager, key "installed": id -> {kind, backend}).
--
-- How each kind installs:
--   screen   the plugin folder from the repository's latest GitHub release
--            (as the HelixScreen tab updates it).
--   printer  with the printer's own plugin system, so it also gets its
--            Software Updates entry:
--     Zmod: an [update_manager] section in mod_data/user.moonraker.conf, a
--           Moonraker restart (which clones it), then ENABLE_PLUGIN.
--     DeltaKit Updater, HydraKit: its registry installs it in the background.
--     Snapmaker U1: the helix-plugin-update action downloads it (only
--           names on its install list).
--     Kiln OS: needs a clone over SSH, so the row says how.
--   A printer entry's `with` names screen entries that Install offers too.
--   They stay separate plugins: each is listed, updated and removed on
--   its own.

local ZMOD_USER_CONF = "mod_data/user.moonraker.conf"
local OWN_OWNER = "DIEHARDave"

local comm = {}           -- id -> row (see load_comm)
local comm_busy = nil     -- the id being installed or removed
local comm_loading = false
local records = nil       -- id -> {kind =, backend =}: what this screen installed

local comm_list = helix.ui.table("community", {
    columns = {{title = "Plugin", width = 28}, {title = "Kind", width = 22},
               {title = "From", width = 24}, {title = ""}},
    on_activate = function(key) ask_community(key) end,
})

local function kind_of(k)
    return k.kind == "printer" and "printer" or "screen"
end

local function owner_label(k)
    local owner = type(k.repo) == "string" and k.repo:match("^([^/]+)/") or "?"
    if owner == OWN_OWNER then return owner end
    return owner .. " (community)"
end

local function read_records()
    if records then return records end
    local res = rpc("server.database.get_item", {namespace = DB_NS, key = "installed"})
    records = (type(res) == "table" and type(res.value) == "table") and res.value or {}
    return records
end

local function save_records()
    rpc("server.database.post_item", {namespace = DB_NS, key = "installed", value = records or {}})
end

local function set_record(id, kind)
    read_records()
    records[id] = kind and {kind = kind, backend = on_kiln and "Kiln" or (backend and backend.label or "?")} or nil
    save_records()
end

-- The printer plugin's name on this printer, or nil; with old = true the
-- name it had before a rename (printer_old), which an install not yet moved
-- over may still have.
local function printer_name(k, old)
    local p = k[old and "printer_old" or "printer"]
    if type(p) ~= "table" then p = {} end
    if on_kiln then return p.kiln end
    if backend == zmod then return p.zmod end
    if backend == flsun then return p[flsun.key] end
    if backend == paxx then return p.u1 end
    return nil
end

-- The printer plugins installed here: name -> "on", "off", "installing" or
-- "removing"; and for DeltaKit Updater the names its registry offers.
local function printer_states()
    local set, offered = {}, nil
    if backend == zmod then
        local found, err = zmod.load()
        if not found then return nil, nil, err end
        -- Installed = its folder is there (a section alone is a half-done
        -- install, which Install finishes).
        local dirs = rpc("server.files.get_directory", {path = "config/mod_data/plugins", extended = false})
        local have = {}
        for _, d in ipairs(type(dirs) == "table" and dirs.dirs or {}) do have[d.dirname] = true end
        for name, p in pairs(found) do
            if have[name] or p.enabled then set[name] = p.enabled and "on" or "off" end
        end
    elseif backend == flsun then
        local found, err = flsun.load()
        if not found then return nil, nil, err end
        offered = {}
        for name, p in pairs(found) do
            offered[name] = true
            if p.enabled and p.installed then set[name] = "on"
            elseif p.installed then set[name] = "removing"
            elseif p.enabled then set[name] = "installing" end
        end
    elseif backend == paxx then
        local res, err = rpc("server.paxx_settings.updates")
        if not res then return nil, nil, err end
        for _, p in ipairs(res.plugins or {}) do
            if type(p.name) == "string" then set[p.name] = "on" end
        end
        upd_job = type(res.job) == "table" and res.job or upd_job
        upd_ready = res.ready == true
        if not upd_ready then upd_status:set(tostring(res.why or "Firmware Config can't run updates")) end
    else
        local st, err = rpc("machine.update.status")
        if not st then return nil, nil, err end
        for name in pairs(st.version_info or {}) do set[name] = "on" end
    end
    return set, offered
end

local comm_hidden = 0  -- catalog entries left out as not for this printer
local comm_updates = 0 -- installed catalog plugins with a newer version

local INST_TEXT = {on = "Installed", off = "Installed (off)",
                   installing = "Installing...", removing = "Removing..."}

local function render_comm()
    local ids = {}
    for id in pairs(comm) do ids[#ids + 1] = id end
    table.sort(ids, function(a, b) return comm[a].title:lower() < comm[b].title:lower() end)
    local rows, todo, mine = {}, 0, 0
    comm_updates = 0
    for _, id in ipairs(ids) do
        local r = comm[id]
        local state = r.state
        if comm_busy == id then state = r.present and "Removing..." or "Installing..." end
        if not r.present then todo = todo + 1
        elseif not r.elsewhere then mine = mine + 1 end
        if r.upd then comm_updates = comm_updates + 1 end
        rows[#rows + 1] = {key = id, r.title, r.kind == "printer" and "Printer" or "HelixScreen",
                           owner_label(r.k), state}
    end
    comm_list:set_rows(rows)
    return todo, mine
end

load_comm = function(do_refresh)
    if comm_loading or not (backend or on_kiln) then return end
    comm_loading = true
    if do_refresh then gh_latest = {} end
    comm_status:set("Reading the catalog...")
    catalog_fetch(do_refresh)
    read_records()
    local folders = read_screen_plugins() or {}
    screen_cache = folders
    local pset, offered, perr = printer_states()
    -- A U1 install runs in the background: its record stays until it ends.
    local waiting = backend == paxx and (upd_job.running or my_update ~= nil)
    local rows, dirty = {}, false
    local objs = klipper_objects()
    comm_hidden = 0
    for _, k in ipairs(KNOWN) do
        -- Kiln OS installs and updates printer plugins itself (its plugin
        -- system): only HelixScreen plugins are offered there. An entry with
        -- community = false is never offered (it is in the catalog only to
        -- be listed in the right tab).
        if k.community ~= false and not (on_kiln and kind_of(k) == "printer") then
            local kind = kind_of(k)
            local r = {k = k, id = k.id, kind = kind, title = k.title or k.id,
                       mine = records[k.id] ~= nil, can = false}
            local known_state = true
            if kind == "screen" then
                r.present = folders[k.id] ~= nil
                r.state = "Installed"
            else
                r.name = printer_name(k)
                local st = r.name and pset and pset[r.name]
                local old = printer_name(k, true)
                if not st and old and pset and pset[old] then
                    r.name, st = old, pset[old]
                end
                r.present = st ~= nil and st ~= false
                r.state = st and INST_TEXT[st] or "Installed"
                known_state = pset ~= nil
            end
            if r.present then
                -- Installed another way: listed too, but managed where it
                -- was installed (a tap says where).
                r.elsewhere = not r.mine
                -- However it was installed, a newer version is offered here
                -- too: the update its own tab runs.
                local s = kind == "screen" and screen[k.id] or nil
                local p = kind == "printer" and r.name and plugins[r.name] or nil
                if s and s.state == "Update" then
                    r.upd = "screen"
                    r.state = "Update " .. tostring(s.latest or "")
                elseif p and p.update and backend ~= paxx then
                    r.upd = "printer"
                    r.state = "Update " .. tostring(p.update.to)
                end
                rows[k.id] = r
            elseif not r.mine and (not for_firmware(k) or not has_required(k, objs)
                                   or (kind == "printer" and backend and not r.name)) then
                -- Not for this printer (it lacks what the entry requires,
                -- or there is no install of it for this firmware).
                comm_hidden = comm_hidden + 1
            else
                if r.mine and known_state and not waiting then
                    records[k.id] = nil
                    r.mine = false
                    dirty = true
                end
                r.state = "Install"
                if r.mine and waiting then
                    r.state = "Installing..."
                    r.why = "still installing; the output is in Updates"
                elseif kind == "screen" then
                    comm_status:set("Checking " .. tostring(k.repo) .. "...")
                    local tag, err = gh_latest_tag(k.repo)
                    if tag then
                        r.latest = tag
                        r.can = true
                    else
                        r.gh_err = err
                        r.state = gh_err_state(err)
                    end
                elseif not backend then
                    r.can = true  -- the dialog says how
                elseif not known_state then
                    r.state = "?"
                    r.why = tostring(perr)
                elseif not r.name then
                    r.state = "Not here"
                    r.why = r.title .. " has no install for " .. backend.label
                elseif offered and not offered[r.name] then
                    r.state = "Not listed"
                    r.why = "this " .. backend.label .. " doesn't list " .. r.name .. ": update " .. backend.label
                else
                    r.can = true
                end
                rows[k.id] = r
            end
        end
    end
    if dirty then save_records() end
    comm_loading = false
    comm = rows
    local todo, mine = render_comm()
    if not comm_busy then
        local line = string.format("%d to install", todo)
        if mine > 0 then line = line .. string.format(", %d installed here", mine) end
        if comm_updates > 0 then line = line .. string.format(", %d to update", comm_updates) end
        if comm_hidden > 0 then line = line .. string.format(", %d not for this printer", comm_hidden) end
        if catalog_from ~= "GitHub" then line = line .. " (catalog: the " .. catalog_from .. " copy)" end
        if perr then line = line .. "; printer plugins: " .. tostring(perr) end
        comm_status:set(line)
    end
end

local function comm_refuse_reason()
    if comm_busy then return comm[comm_busy] and (comm[comm_busy].title .. " is still working") or "busy" end
    return screen_refuse_reason()
end

-- ----- installing -----

local function screen_install(r, progress)
    local k = r.k
    local tag, err = gh_latest_tag(k.repo)
    if not tag then return nil, gh_err_text(err) end
    local ok, ierr = gh_install(k.id, {repo = k.repo, path = k.path or k.id}, tag, progress)
    if not ok then return nil, ierr end
    resync_screen()
    set_record(k.id, "screen")
    return "installed; turn it on in Settings > Plugins. It updates in the HelixScreen tab"
end

local function zmod_section(name, repo, chan)
    return "[update_manager " .. name .. "]\n"
        .. "type: git_repo\n"
        .. "channel: " .. (chan or "stable") .. "\n"
        .. "path: /root/printer_data/config/mod_data/plugins/" .. name .. "\n"
        .. "origin: https://github.com/" .. repo .. ".git\n"
        .. "is_system_service: False\n"
        .. "primary_branch: main\n"
end

-- Waits for Moonraker after a restart; returns its update entries, or nil.
local function wait_for_moonraker(progress)
    helix.sleep(3000)
    for i = 1, 40 do
        local st = rpc("machine.update.status")
        if st and type(st.version_info) == "table" then return st.version_info end
        progress(string.format("Waiting for Moonraker (%ds)...", i * 3))
        helix.sleep(3000)
    end
    return nil
end

local function zmod_install(r, progress)
    local name, repo = r.name, r.k.repo
    progress("Adding the Software Updates entry...")
    local text = helix.moonraker.download("config", ZMOD_USER_CONF) or ""
    if not text:find("[update_manager " .. name .. "]", 1, true) then
        if text ~= "" and text:sub(-1) ~= "\n" then text = text .. "\n" end
        if text ~= "" then text = text .. "\n" end
        text = text .. zmod_section(name, repo, r.k.channel)
        local ok, err = helix.moonraker.upload("config", ZMOD_USER_CONF, text)
        if not ok then return nil, "writing " .. ZMOD_USER_CONF .. ": " .. tostring(err) end
    end
    -- Zmod's ENABLE_PLUGIN clones it from that section (Moonraker skips an
    -- entry whose folder isn't there yet), includes it and runs install.sh.
    progress("Downloading and turning it on (ENABLE_PLUGIN)...")
    local ok, err = helix.gcode("ENABLE_PLUGIN NAME=" .. name)
    if not ok then helix.log.info("ENABLE_PLUGIN " .. name .. ": " .. tostring(err)) end
    local on = false
    for _ = 1, 60 do
        local cfg = helix.moonraker.download("config", ZMOD_PLUGINS_CFG)
        if cfg and parse_enabled(cfg)[name] then
            on = true
            break
        end
        helix.sleep(2000)
    end
    if not on then
        return nil, "ENABLE_PLUGIN did not turn it on" .. (ok and "" or (": " .. tostring(err)))
    end
    set_record(r.id, "printer")
    -- Now that the folder is there, Moonraker lists it in Software Updates.
    progress("Restarting Moonraker...")
    rpc("server.restart")
    wait_for_moonraker(progress)
    return "installed and on; Klipper restarts. It is in Software now"
end

local function printer_install(r, progress)
    if backend == zmod then return zmod_install(r, progress) end
    if backend == flsun then
        local res, err = dk_rpc("set", {name = r.name, enabled = true})
        if not res then return nil, tostring(err) end
        set_record(r.id, "printer")
        return "will be installed in the background. It is in Software now"
    end
    if backend == paxx then
        local why = upd_refuse_reason()
        if why then return nil, why end
        local res, err = rpc("server.paxx_settings.update", {name = r.name, channel = channel()})
        if not res then return nil, tostring(err) end
        set_record(r.id, "printer")
        my_update = {name = r.name, title = r.title, after = tonumber(upd_job.started) or 0,
                     done = "installed", what = "install"}
        load_updates()
        return "is installing in the background; Klipper restarts. It is in Updates once done"
    end
    return nil, "no plugin manager here"
end

local function comm_install(id, also)
    local r = comm[id]
    if not r then return end
    local why = comm_refuse_reason()
    if why then
        helix.ui.toast(r.title .. ": " .. why, "warning")
        return
    end
    comm_busy = id
    render_comm()
    -- Screen plugins first: they need no restart.
    for _, sid in ipairs(also or {}) do
        local sr = comm[sid]
        if sr and not sr.present and sr.can then
            local done, err = screen_install(sr, function(t) comm_status:set(sr.title .. ": " .. t) end)
            if done then
                helix.ui.toast(sr.title .. " " .. done, "success")
            else
                helix.ui.toast(sr.title .. ": " .. tostring(err), "error")
            end
        end
    end
    -- A printer plugin whose own installer also installs its screen plugins
    -- skips them when config/helixscreen/<id>.screen-offered exists: the
    -- Install dialog already asked about them.
    if r.kind == "printer" and r.k.with then
        local ok, merr = helix.moonraker.upload("config", "helixscreen/" .. id .. ".screen-offered",
            "Helix Plugins Manager asked about the screen plugins.\n")
        if not ok then helix.log.info("screen-offered " .. id .. ": " .. tostring(merr)) end
    end
    local progress = function(t) comm_status:set(r.title .. ": " .. t) end
    local done, err
    if r.kind == "screen" then
        done, err = screen_install(r, progress)
    else
        done, err = printer_install(r, progress)
    end
    comm_busy = nil
    if done then
        if r.kind == "printer" and r.k.path then
            done = done .. "; then turn " .. r.title .. " on in Settings > Plugins"
        end
        helix.ui.toast(r.title .. " " .. done, "success")
    else
        helix.ui.toast(r.title .. ": " .. tostring(err), "error")
    end
    screen_cache = nil
    load_comm(false)
    -- The HelixScreen tab's rows and its update count changed too.
    load_screen(false)
end

-- ----- removing (only what this screen installed) -----

local function zmod_remove(r, progress)
    local name = r.name
    progress("Turning it off...")
    local ok, err = helix.gcode("DISABLE_PLUGIN NAME=" .. name)
    if not ok then helix.log.info("DISABLE_PLUGIN " .. name .. ": " .. tostring(err)) end
    local off = false
    for _ = 1, 30 do
        helix.sleep(2000)
        local cfg = helix.moonraker.download("config", ZMOD_PLUGINS_CFG)
        if cfg and not parse_enabled(cfg)[name] then
            off = true
            break
        end
    end
    if not off then return nil, "it is still on after DISABLE_PLUGIN" end
    progress("Removing the Software Updates entry...")
    local text = helix.moonraker.download("config", ZMOD_USER_CONF) or ""
    local out, skip = {}, false
    for line in lines(text) do
        local sec = line:match("^%s*%[([^%]]+)%]")
        if sec then skip = sec == "update_manager " .. name end
        if not skip then out[#out + 1] = line end
    end
    while #out > 0 and out[#out]:match("^%s*$") do out[#out] = nil end
    local uok, uerr = helix.moonraker.upload("config", ZMOD_USER_CONF, table.concat(out, "\n") .. "\n")
    if not uok then return nil, "writing " .. ZMOD_USER_CONF .. ": " .. tostring(uerr) end
    progress("Restarting Moonraker...")
    rpc("server.restart")
    local info = wait_for_moonraker(progress)
    if not info then return nil, "Moonraker did not come back" end
    progress("Deleting the clone...")
    local dok, derr = rpc("server.files.delete_directory",
                          {path = "config/mod_data/plugins/" .. name, force = true})
    if not dok then return nil, "deleting mod_data/plugins/" .. name .. ": " .. tostring(derr) end
    set_record(r.id, nil)
    return "removed"
end

local function comm_remove(id)
    local r = comm[id]
    if not r then return end
    local why = comm_refuse_reason()
    if why then
        helix.ui.toast(r.title .. ": " .. why, "warning")
        return
    end
    comm_busy = id
    render_comm()
    local progress = function(t) comm_status:set(r.title .. ": " .. t) end
    local done, err
    if r.kind == "screen" then
        local ok, derr = rpc("server.files.delete_directory",
                             {path = "config/" .. SCREEN_DIR .. "/" .. r.id, force = true})
        if ok then
            set_record(r.id, nil)
            done = "removed"
        else
            err = derr
        end
    elseif backend == zmod then
        done, err = zmod_remove(r, progress)
    elseif backend == flsun then
        local res, serr = dk_rpc("set", {name = r.name, enabled = false})
        if res then
            set_record(r.id, nil)
            done = "will be removed in the background"
        else
            err = serr
        end
    elseif backend == paxx then
        err = upd_refuse_reason()
        if not err then
            local res, serr = rpc("server.paxx_settings.update", {name = r.name, channel = "remove"})
            if res then
                set_record(r.id, nil)
                my_update = {name = r.name, title = r.title, after = tonumber(upd_job.started) or 0,
                             done = "removed", what = "removal"}
                load_updates()
                done = "is being removed in the background; Klipper restarts"
            else
                err = serr
            end
        end
    else
        err = "can't remove it here"
    end
    comm_busy = nil
    if done then
        helix.ui.toast(r.title .. " " .. done, "success")
    else
        helix.ui.toast(r.title .. ": " .. tostring(err), "error")
    end
    screen_cache = nil
    load_comm(false)
    -- The HelixScreen tab's rows and its update count changed too.
    load_screen(false)
end

-- ----- the dialogs -----

local function with_rows(r)
    local out = {}
    for _, sid in ipairs(type(r.k.with) == "table" and r.k.with or {}) do
        local sr = comm[sid]
        if sr and not sr.present and sr.can then out[#out + 1] = sr end
    end
    return out
end

local function ask_comm_install(r)
    local k = r.k
    if r.kind == "screen" then
        helix.ui.confirm("Install " .. r.title .. "?",
            (k.about and (k.about .. " ") or "") .. "Downloads " .. r.title .. " " .. tostring(r.latest)
            .. " from github.com/" .. k.repo .. " into config/" .. SCREEN_DIR .. "/" .. k.id
            .. ". Then turn it on in Settings > Plugins. It updates in the HelixScreen tab.", {
            severity = "info",
            confirm_text = "Install",
            on_confirm = function() comm_install(r.id) end,
        })
        return
    end
    if not backend then
        helix.ui.toast(r.title .. ": install it on the printer: see github.com/" .. k.repo, "info")
        return
    end
    local how
    if backend == zmod then
        how = "Adds " .. r.name .. " to Software Updates (" .. ZMOD_USER_CONF
            .. "), restarts Moonraker so it downloads github.com/" .. k.repo
            .. ", then turns it on (ENABLE_PLUGIN). Klipper restarts."
    elseif backend == flsun then
        how = flsun.label .. " installs " .. r.name .. " from github.com/" .. k.repo
            .. " in the background, with its Software Updates entry. Klipper restarts."
    else
        how = "Downloads " .. r.name .. " from github.com/" .. k.repo .. " (" .. channel()
            .. ") and runs its install script as root. Klipper restarts."
    end
    local also = with_rows(r)
    local ids, names = {}, {}
    for _, sr in ipairs(also) do
        ids[#ids + 1] = sr.id
        names[#names + 1] = sr.title
    end
    local also_text = ""
    if #also > 0 then
        also_text = " Also installs the HelixScreen plugin " .. table.concat(names, ", ")
            .. ": a separate plugin, listed and updated in the HelixScreen tab."
    end
    helix.ui.confirm("Install " .. r.title .. "?",
        (k.about and (k.about .. " ") or "") .. how .. also_text, {
        severity = "info",
        confirm_text = "Install",
        on_confirm = function() comm_install(r.id, ids) end,
    })
end

local function ask_comm_remove(r)
    if r.id == "plugin-manager" then
        helix.ui.toast("Helix Plugins Manager can't remove itself from here", "info")
        return
    end
    local how
    if r.kind == "screen" then
        how = "Deletes config/" .. SCREEN_DIR .. "/" .. r.id .. "."
    elseif backend == zmod then
        how = "Turns it off (DISABLE_PLUGIN, which runs its uninstall), removes its Software Updates entry, restarts Moonraker and deletes mod_data/plugins/" .. r.name .. ". Klipper restarts."
    elseif backend == flsun then
        how = flsun.label .. " runs its uninstall and deletes the clone, in the background."
    else
        how = "Runs its uninstall script as root and deletes /home/lava/printer_data/" .. tostring(r.name) .. ". Klipper restarts."
    end
    helix.ui.confirm("Remove " .. r.title .. "?",
        how .. " Its settings in printer_data stay."
        .. (type(r.k.with) == "table" and #r.k.with > 0
            and " Plugins installed with it stay: remove them on their own." or ""), {
        severity = "warning",
        confirm_text = "Remove",
        on_confirm = function() comm_remove(r.id) end,
    })
end

function ask_community(id)
    local r = comm[id]
    if not r then return end
    local why = comm_refuse_reason()
    if why then
        helix.ui.toast(why, "warning")
        return
    end
    if r.upd == "screen" then
        open_screen_menu(id)
    elseif r.upd == "printer" then
        ask_sw_update(r.name)
    elseif r.elsewhere then
        local where = r.kind == "screen" and "the HelixScreen tab"
            or (backend == paxx and "the Updates tab" or "the Software tab")
        helix.ui.toast(r.title .. " was installed another way, not from this tab. It updates in " .. where
            .. "; remove it the way it was installed.", "info")
    elseif r.present then
        ask_comm_remove(r)
    elseif r.can then
        ask_comm_install(r)
    elseif r.gh_err then
        helix.ui.toast(r.title .. ": " .. gh_err_text(r.gh_err), "warning")
    else
        helix.ui.toast(r.title .. ": " .. tostring(r.why or r.state), "info")
    end
end

function ask_screen_update(id, direct)
    local s = screen[id]
    if not s then return end
    if s.off_entry then
        helix.ui.toast(s.title .. " is installed (" .. s.off_entry .. ") but off: turn it on in the Software tab", "info")
        return
    end
    if s.gh and not s.entry then
        ask_gh(id, direct)
        return
    end
    if not s.entry and printer_names(id) then
        helix.ui.toast(s.title .. " comes with the " .. printer_title(id)
            .. " printer plugin and updates with it (Software tab)", "info")
        return
    end
    if not s.entry then
        helix.ui.toast(s.title .. " was installed by hand, not from the Get Plugins tab, and names no update source,"
            .. " so it can't be updated here. Update it the way it was installed.", "info")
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
    if direct then
        screen_update(id)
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

-- Opens a screen plugin's own settings, as Settings > Plugins does.
-- helix.ui.open_settings is new in HelixScreen (prestonbrown/helixscreen,
-- feat/plugin-open-settings); an older screen gets the way there instead.
function open_plugin_settings(id)
    local s = screen[id]
    if not s then return end
    local open = helix.ui.open_settings
    if type(open) ~= "function" then
        helix.ui.toast(s.title .. ": open its settings in Settings > Plugins. This HelixScreen can't open them from here.", "info")
        return
    end
    if not open(id) then
        helix.ui.toast(s.title .. " is off: turn it on in Settings > Plugins first", "info")
    end
end

-- A tap on an installed screen plugin (HelixScreen tab, or Get Plugins when
-- it has an update): its settings, its update, or a menu with both.
function open_screen_menu(id)
    local s = screen[id]
    if not s then return end
    local settings = s.has_settings and not s.missing
    local update = s.state == "Update"
    if settings and not update then
        open_plugin_settings(id)
        return
    end
    if not settings then
        ask_screen_update(id)
        return
    end
    choose_mode = "screen"
    choosing = id
    choose_title:set(s.title)
    choose_text:set(s.installed .. " installed, " .. s.latest .. " available.")
    options:set_rows({{key = "settings", "Settings", ""},
                      {key = "update", "Update to " .. s.latest, ""}})
    if not (chooser and chooser.is_open()) then
        chooser = helix.ui.overlay("plugin-manager__choose", {
            on_close = function() chooser = nil end,
        })
    end
end

-- ---------- Software tab: plugin updates (Zmod, DeltaKit Updater) ----------
--
-- Moonraker's update manager updates the plugin's clone (machine.update.
-- upgrade). On the FLSun T1, DeltaKit Updater sets the plugin up again after
-- an update; on Zmod a plugin whose install script must run again needs
-- turning off and on (its notes say so).

function open_sw_chooser(p)
    choose_mode = "sw"
    choosing = p.name
    choose_title:set(p.title)
    choose_text:set(p.update.from .. " installed, " .. p.update.to .. " available ("
        .. p.update.entry .. " in the update manager).")
    local rows = {{key = "update", "Update to " .. p.update.to, ""}}
    if not (p.name == SELF and p.enabled) then
        rows[#rows + 1] = {key = "switch", p.enabled and "Turn off" or "Turn on", p.enabled and "now on" or "now off"}
    end
    options:set_rows(rows)
    if not (chooser and chooser.is_open()) then
        chooser = helix.ui.overlay("plugin-manager__choose", {
            on_close = function() chooser = nil end,
        })
    end
end

local function sw_refuse_reason()
    if busy then return busy .. " is still working" end
    local ps = helix.printer.get("print_state")
    if ps == "printing" or ps == "paused" then return "Not while a print is running" end
    local st = rpc("machine.update.status")
    if st and st.busy then return "The update manager is busy" end
    return nil
end

local function sw_update_msg(list)
    local after = backend == zmod
        and "Then the printer needs a reboot to load it (offered afterwards). If a plugin's notes ask for it, turn it off and on again instead, so Zmod runs its install script."
        or backend.label .. " sets each plugin up again afterwards; that may restart Klipper or Moonraker."
    return "Moonraker's update manager updates " .. list .. ". " .. after
end

-- Updates the plugins named, one after the other; returns how many failed.
local function sw_run(names)
    local failed = 0
    for _, name in ipairs(names) do
        local p = plugins[name]
        if print_running() then
            -- the rest waits for the print
            helix.ui.toast("Updates stopped: a print started", "warning")
            failed = failed + 1
            break
        end
        if p and p.update then
            busy, p.updating = name, true
            render()
            status:set("Updating " .. p.title .. " to " .. p.update.to .. "...")
            local ok, err = upgrade_entry(p.update.entry)
            busy, p.updating = nil, nil
            if not ok then
                failed = failed + 1
                helix.ui.toast(p.title .. ": " .. tostring(err), "error")
            end
        end
    end
    -- A plugin's screen part (a link into its clone) changed: have the
    -- screen read the plugin folders again.
    resync_screen()
    screen_cache = nil
    return failed
end

-- Zmod's update entries restart no service, and a Klipper RESTART does not
-- load a plugin's new Python code either: klippy restarts in the same process,
-- so modules already imported stay old. On the Creator 5 a RESTART can also
-- hang in the stock wakeup_level helper. Zmod's REBOOT macro (base.cfg) syncs
-- and reboots the printer, which loads the new code everywhere. Offer it.
local function offer_klipper_restart(what)
    if backend ~= zmod then return end
    local ps = helix.printer.get("print_state")
    if ps == "printing" or ps == "paused" then
        helix.ui.toast(what .. ": reboot the printer after the print to load the new version", "info")
        return
    end
    helix.ui.confirm("Reboot the printer now?",
        what .. " is on disk; it loads at the next printer reboot (about 1-2 minutes). "
        .. "If the plugin's notes ask for it, turn it off and on instead.", {
        severity = "info",
        confirm_text = "Reboot",
        on_confirm = function()
            if print_running() then
                helix.ui.toast("Not rebooted: a print started", "warning")
                return
            end
            local ok, err = helix.gcode("REBOOT")
            if not ok then helix.ui.toast("REBOOT: " .. tostring(err), "error") end
        end,
    })
end

function ask_sw_update(name)
    local p = plugins[name]
    if not p or not p.update then return end
    local why = sw_refuse_reason()
    if why then
        helix.ui.toast(why, "warning")
        return
    end
    helix.ui.confirm("Update " .. p.title .. "?",
        sw_update_msg(p.update.entry .. " from " .. p.update.from .. " to " .. p.update.to), {
        severity = "info",
        confirm_text = "Update",
        on_confirm = function()
            local to = p.update.to
            local failed = sw_run({name})
            load()
            if tab:get() == 3 then load_comm(false) end
            if failed == 0 then
                helix.ui.toast(p.title .. " updated to " .. to, "success")
                offer_klipper_restart(p.title .. " " .. to)
            end
        end,
    })
end

local function ask_sw_update_all()
    local names, titles = {}, {}
    for name, p in pairs(plugins) do
        if p.update and backend and backend.visible(p) then
            names[#names + 1] = name
            titles[#titles + 1] = p.title
        end
    end
    if #names == 0 then
        helix.ui.toast("No plugin updates", "info")
        return
    end
    local why = sw_refuse_reason()
    if why then
        helix.ui.toast(why, "warning")
        return
    end
    table.sort(names)
    table.sort(titles)
    helix.ui.confirm("Update " .. #names .. (#names == 1 and " plugin?" or " plugins?"),
        sw_update_msg(table.concat(titles, ", ")), {
        severity = "info",
        confirm_text = "Update all",
        on_confirm = function()
            local failed = sw_run(names)
            load()
            if failed == 0 then
                helix.ui.toast(#names == 1 and "1 plugin updated" or (#names .. " plugins updated"), "success")
            end
            if failed < #names then
                offer_klipper_restart(#names - failed == 1 and "The update" or "The updates")
            end
        end,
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
    catalog_read = false  -- each check reads the catalog again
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
        helix.ui.toast(new[1].title .. " " .. new[1].latest .. " is available: Helix Plugins Manager > HelixScreen", "info")
    elseif #new > 1 then
        helix.ui.toast(#new .. " HelixScreen plugin updates: Helix Plugins Manager > HelixScreen", "info")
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
    if tab:get() == 3 then load_comm(false) end
end

helix.ui.on("open", function() open_page() end)
helix.ui.on("refresh", function()
    local t = tab:get()
    if t == 3 then
        if comm_busy then
            helix.ui.toast(comm[comm_busy] and (comm[comm_busy].title .. " is still working") or "busy", "warning")
        else
            comm_status:set("Reading the catalog...")
            if gh_latch == "crashed" then gh_latch = "trying" end
            records = nil
            load_comm(true)
        end
    elseif t == 2 then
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
        if backend == zmod or backend == flsun then
            status:set("Checking for updates...")
            load(true)
        else
            load()
        end
    end
end)
helix.ui.on("tab_screen", function()
    if not (backend or on_kiln) then return end
    tab:set(2)
    scr_status:set("Reading the HelixScreen plugins...")
    load_screen(false)
end)
helix.ui.on("tab_community", function()
    if not (backend or on_kiln) then return end
    tab:set(3)
    comm_status:set("Reading the catalog...")
    -- Updates shown here come from the HelixScreen and Software tabs' data.
    if next(screen) == nil then load_screen(false) end
    if backend and backend ~= paxx and next(plugins) == nil then load() end
    load_comm(false)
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
helix.ui.on("sw_update_all", function() ask_sw_update_all() end)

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
