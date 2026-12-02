-- Double-press modifier -> RecursiveBinder app launcher menu.
-- Generic entries live here. Work machines add entries through the global
-- APP_MENU_EXTRA, set by workplace.lua, which init.lua loads before this file.
-- Each extra entry is { key, label, appName } or { key, label, function }.
-- On a key clash the generic entry wins and the extra one is skipped.

function launchOrFocus(name)
    return function()
        hs.application.launchOrFocus(name)
    end
end

--- quick open applications
function focusOtherwiseLaunch(name)
    return function()
        hs.application.launchOrFocus(name)
    end
end

function focusOtherwiseUseAlternativeLauncher(launcher, name)
    return function()
        if hs.application.get(name) ~= nil then
            hs.application.launchOrFocus(name)
        else
            hs.application.launchOrFocus(launcher)
        end
    end
end

-- DOUBLE CTRL MENU
hs.loadSpoon("RecursiveBinder")
-- spoon.RecursiveBinder.escapeKey = {{}, 'escape'}  -- Press escape to abort
local singleKey = spoon.RecursiveBinder.singleKey

spoon.RecursiveBinder.helperFormat = {
    atScreenEdge = 2,  -- Bottom edge (default value)
    textStyle = {  -- An hs.styledtext object
        font = {
            name = "Monaco",
            size = 18
        }
    }
}

local entries = {
    { 'f', 'Finder',                    focusOtherwiseLaunch(FINDER) },
    { 'r', 'Reload Hammerspoon config', hs.reload },
    { 't', 'Terminal',                  focusOtherwiseLaunch(DEFAULT_TERMINAL_APP) },
    { 'w', 'Browser',                   focusOtherwiseUseAlternativeLauncher(WEB_BROWSER_LAUNCHER, WEB_BROWSER) },
}

local taken = {}
for _, e in ipairs(entries) do taken[e[1]] = true end

for _, e in ipairs(APP_MENU_EXTRA or {}) do
    local key, label, target = e[1], e[2], e[3]
    if taken[key] then
        print("s01-app-manager: key '" .. key .. "' already used, skipping " .. label)
    else
        local action = type(target) == "function" and target or focusOtherwiseLaunch(target)
        entries[#entries + 1] = { key, label, action }
        taken[key] = true
    end
end

local menu = {}
for _, e in ipairs(entries) do
    menu[singleKey(e[1], e[2])] = e[3]
end

modifierDoublePress = require('modifierDoublePress')
modifierDoublePress.create({
    -- modsSchema = {[DEFAULT_TERMINAL_NAME] = "ctrl", [INTELLIJ] = "ctrl", DEFAULT = "cmd"},
    modsSchema = {[INTELLIJ] = "ctrl", DEFAULT = "cmd"},
    action = spoon.RecursiveBinder.recursiveBind(menu),
    timeFrame = 0.5
})
