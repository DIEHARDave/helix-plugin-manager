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
-- Kiln OS: its own screen has Settings > Printer > Plugins; this plugin
--   only points there.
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
-- Snapmaker U1 tabs: 0 = Settings (Firmware Config), 1 = Updates
local tab = helix.subject.int("tab", 0)
local show_tabs = helix.subject.int("show_tabs", 0)
local updates_tab_label = helix.subject.string("updates_tab_label", "Updates")
local upd_status = helix.subject.string("upd_status", "")
local upd_hint = helix.subject.string("upd_hint",
    "Tap a plugin to update it. The update runs in the background and may restart Klipper or Moonraker; the screen reconnects.")

local backend = nil  -- the detected backend table, or nil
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

function zmod.load()
    local cfg, err = helix.moonraker.download("config", ZMOD_PLUGINS_CFG)
    if not cfg then return nil, err end
    local sections = {}
    for _, path in ipairs(ZMOD_CONF_FILES) do
        local text = helix.moonraker.download("config", path)   -- a missing include is fine
        if text then parse_sections(text, sections) end
    end
    local enabled = parse_enabled(cfg)
    local found = {}
    for name, s in pairs(sections) do
        if s.type == "git_repo" and s.path and s.path:find("/mod_data/plugins/", 1, true) then
            local owner = owner_of(s.origin)
            found[name] = {name = name, title = name, enabled = enabled[name] == true,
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
    return helix.settings.get("show_ghzserg") or not p.zmod_own or p.enabled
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
    tile_line:set(total > 0 and string.format("%d of %d on", on, total) or "-")
    return on, total
end

local load
local load_updates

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
            loading = false
            plugins = {}
            render()
            status:set("Kiln OS: use Settings > Printer > Plugins")
            hint:set("")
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
    show_tabs:set(backend == paxx and 1 or 0)
    if backend ~= paxx and tab:get() ~= 0 then tab:set(0) end
    local found, err = backend.load()
    loading = false
    if not found then
        plugins = {}
        render()
        status:set(backend.label .. ": " .. tostring(err))
        update_poll()
        return
    end
    for name in pairs(found) do
        if protected(name) then found[name] = nil end
    end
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
    columns = {{title = "Plugin", width = 38}, {title = "Installed", width = 22},
               {title = "Latest", width = 18}, {title = ""}},
    on_activate = function(key) ask_update(key) end,
})

local function channel()
    return helix.settings.get("u1_main") and "main" or "release"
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
    local found = {}
    for _, p in ipairs(res.plugins or {}) do
        if type(p.name) == "string" then
            found[p.name] = {name = p.name, title = p.title or p.name,
                             installed = tostring(p.installed or ""), latest = tostring(p.latest or ""),
                             update = p.update == true}
        end
    end
    updates = found
    upd_job = type(res.job) == "table" and res.job or {}
    upd_ready = res.ready == true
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
        upd_status:set("No plugins with an update.sh in /home/lava/printer_data")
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
end

helix.ui.on("open", function() open_page() end)
helix.ui.on("refresh", function()
    if backend == paxx and tab:get() == 1 then load_updates() else load() end
end)
helix.ui.on("tab_settings", function()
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

helix.settings.on_change("show_ghzserg", function() render() end)
helix.settings.on_change("u1_main", function()
    if backend == paxx then load_updates() end
end)

-- Klipper back after a restart (ours or anyone's): the files may have changed.
helix.printer.watch("klippy_state", function(state)
    if state == "ready" and not busy then load() end
end)
helix.printer.watch("connected", function(c)
    if c then
        backend = nil   -- a new connection may be another printer
        load()
    else
        status:set("Not connected to Moonraker")
    end
end)

load()
