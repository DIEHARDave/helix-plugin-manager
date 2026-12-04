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

local backend = nil  -- the detected backend table, or nil
local plugins = {}   -- name -> {name, title, enabled, installed, info}
local loading = false
local busy = nil     -- name of the plugin being switched
local page = nil
local poll = nil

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
    local why = string.format("kiln: %s; flsun: %s; zmod: %s",
        q and "no ad5x_plugins" or tostring(qerr), tostring(ferr), tostring(zerr))
    helix.log.info("no plugin manager found: " .. why)
    return nil, why
end

-- ---------- the list ----------

local function state_text(p)
    if busy == p.name then return "Working..." end
    if p.name == SELF and p.enabled and p.installed then return "On (this screen)" end
    if p.enabled and not p.installed then return "Installing..." end
    if not p.enabled and p.installed then return "Removing..." end
    return p.enabled and "On" or "Off"
end

local function pending()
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

local function update_poll()
    -- FLSUN_Updater works in the background: follow it while the page is open.
    local want = page ~= nil and backend == flsun and pending()
    if want and not poll then
        poll = helix.timer.every(POLL_MS, function() load() end)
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
        status:set("No plugin manager found (Zmod or FLSUN_Updater)")
        hint:set(why and why:sub(1, 300) or "")
        return
    end
    hint:set(backend.hint)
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
    status:set(string.format("%s: %d plugins, %d on%s", backend.label, total, on,
                             pending() and ", changes in progress" or ""))
    update_poll()
end

-- ---------- switching ----------

local function refuse_reason()
    if busy then return busy .. " is still being switched" end
    if not backend.restarts_klipper then return nil end
    if helix.printer.get("klippy_state") ~= "ready" then
        return "Klipper is not ready"
    end
    local ps = helix.printer.get("print_state")
    if ps == "printing" or ps == "paused" then
        return "Not while a print is running: Zmod restarts Klipper after the change"
    end
    return nil
end

local function switch(name, enable)
    -- last check before sending
    if protected(name) or not backend or (name == SELF and not enable) then return end
    busy = name
    render()
    status:set((enable and "Turning on " or "Turning off ") .. name .. "...")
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
end

helix.ui.on("open", function() open_page() end)
helix.ui.on("refresh", function() load() end)

helix.settings.on_change("show_ghzserg", function() render() end)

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
