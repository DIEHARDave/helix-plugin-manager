-- Zmod Plugins for HelixScreen.
--
-- Lists the Zmod plugins on this printer and turns them on or off with
-- Zmod's own macros. Zmod keeps the state in files under its config folder
-- (the Moonraker "config" root, /opt/config):
--   * a plugin exists when an [update_manager <name>] section of type git_repo
--     points into mod_data/plugins/ (moonraker.conf or the mod_data includes
--     below); ENABLE_PLUGIN refuses a name without one;
--   * a plugin is on when mod_data/plugins.cfg has an
--     [include plugins/<name>/...] line.
-- ENABLE_PLUGIN NAME=<name> clones the plugin if needed, adds the include
-- and runs its install.sh; DISABLE_PLUGIN removes the include and runs its
-- uninstall.sh. Both end with a FIRMWARE_RESTART.

local CONF_FILES = {
    "moonraker.conf",
    "mod_data/extra_plugins.moonraker.conf",
    "mod_data/plugins.moonraker.conf",
    "mod_data/user.moonraker.conf",
}
local PLUGINS_CFG = "mod_data/plugins.cfg"
-- This plugin's own Zmod name: turning it off removes this screen plugin.
local SELF = "zmod_helixplugins"
-- Never offered for switching: turning these off from this screen would take
-- the screen itself away. Matched case-insensitively.
local PROTECTED = {helixscreen = true, ["helix-screen"] = true, helix = true}
local function protected(name)
    return PROTECTED[name:lower()] == true
end
-- Names that reach G-code: what Zmod's plugin folders use, nothing else.
local NAME_PATTERN = "^[%w][%w_%.%-]*$"
local NAME_MAX = 64

local status = helix.subject.string("status", "Reading the plugin list...")
local hint = helix.subject.string("hint",
    "Tap a plugin to turn it on or off. Zmod restarts Klipper after each change.")
local tile_line = helix.subject.string("tile_line", "-")

local plugins = {}   -- name -> {name, enabled, owner, known}
local loading = false
local busy = nil     -- name of the plugin being switched
local page = nil

local list = helix.ui.table("list", {
    columns = {{title = "Plugin", width = 50}, {title = "State", width = 22}, {title = "From"}},
    on_activate = function(key) ask_toggle(key) end,
})

-- ---------- reading Zmod's files ----------

local function lines(text)
    return (text .. "\n"):gmatch("([^\n]*)\n")
end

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

local function fetch(path)
    local body, err = helix.moonraker.download("config", path)
    if not body then return nil, err end
    return body
end

-- ---------- the list ----------

local function sorted_names()
    local show_zmod = helix.settings.get("show_ghzserg")
    local names = {}
    for name, p in pairs(plugins) do
        if show_zmod or p.owner ~= "ghzserg" or p.enabled then
            names[#names + 1] = name
        end
    end
    table.sort(names, function(a, b)
        local pa, pb = plugins[a], plugins[b]
        if pa.enabled ~= pb.enabled then return pa.enabled end
        return a:lower() < b:lower()
    end)
    return names
end

local function state_text(p)
    if busy == p.name then return "Working..." end
    if not p.known then return "On (no update entry)" end
    return p.enabled and "On" or "Off"
end

local function render()
    local rows = {}
    for _, name in ipairs(sorted_names()) do
        local p = plugins[name]
        rows[#rows + 1] = {key = name, name, state_text(p), p.owner == "ghzserg" and "Zmod" or p.owner}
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

local function load()
    if loading then return end
    if not helix.printer.get("connected") then
        status:set("Not connected to Moonraker")
        return
    end
    loading = true
    status:set("Reading the plugin list...")

    local cfg, err = fetch(PLUGINS_CFG)
    if not cfg then
        loading = false
        plugins = {}
        render()
        status:set("No " .. PLUGINS_CFG .. ": this printer does not run Zmod (" .. tostring(err) .. ")")
        return
    end
    local sections = {}
    for _, path in ipairs(CONF_FILES) do
        local text = fetch(path)   -- a missing include is fine
        if text then parse_sections(text, sections) end
    end
    local enabled = parse_enabled(cfg)

    local found = {}
    for name, s in pairs(sections) do
        if s.type == "git_repo" and s.path and s.path:find("/mod_data/plugins/", 1, true)
                and not protected(name) then
            found[name] = {name = name, enabled = enabled[name] == true,
                           owner = owner_of(s.origin), known = true}
        end
    end
    -- On without an update entry (installed by hand): it can still be turned off.
    for name in pairs(enabled) do
        if not found[name] and not protected(name) then
            found[name] = {name = name, enabled = true, owner = "", known = false}
        end
    end
    plugins = found
    loading = false
    local on, total = render()
    status:set(string.format("%d plugins, %d on", total, on))
end

-- ---------- switching ----------

local function refuse_reason()
    if helix.printer.get("klippy_state") ~= "ready" then
        return "Klipper is not ready"
    end
    local ps = helix.printer.get("print_state")
    if ps == "printing" or ps == "paused" then
        return "Not while a print is running: Zmod restarts Klipper after the change"
    end
    if busy then return busy .. " is still being switched" end
    return nil
end

local function switch(name, enable)
    if protected(name) then return end   -- last check before G-code
    busy = name
    render()
    local verb = enable and "ENABLE_PLUGIN" or "DISABLE_PLUGIN"
    status:set((enable and "Turning on " or "Turning off ") .. name .. "...")
    local ok, err = helix.gcode(verb .. " NAME=" .. name)
    busy = nil
    if not ok then
        helix.ui.toast(verb .. " " .. name .. ": " .. tostring(err), "error")
    else
        helix.ui.toast(name .. (enable and " turned on" or " turned off") .. ". Klipper restarts.", "success")
    end
    load()
end

function ask_toggle(name)
    local p = plugins[name]
    if not p then return end
    if protected(name) then
        helix.ui.toast(name .. " runs this screen: switch it in Zmod's PLUGINS menu instead", "warning")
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
    local msg
    if enable then
        msg = "Zmod turns the plugin on (downloading it first if needed), runs its install script and restarts Klipper."
    else
        msg = "Zmod turns the plugin off, runs its uninstall script and restarts Klipper. Its files and settings stay."
        if name == SELF then
            msg = msg .. " This removes the Zmod Plugins screen plugin too."
        end
    end
    helix.ui.confirm((enable and "Turn on " or "Turn off ") .. name .. "?", msg, {
        severity = enable and "info" or "warning",
        confirm_text = enable and "Turn on" or "Turn off",
        on_confirm = function() switch(name, enable) end,
    })
end

-- ---------- entry points ----------

local function open_page()
    if page and page.is_open() then return end
    page = helix.ui.overlay("zmod-plugins__page", {
        on_close = function() page = nil end,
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
    if c then load() else status:set("Not connected to Moonraker") end
end)

load()
