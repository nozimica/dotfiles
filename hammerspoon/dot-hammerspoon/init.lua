DEFAULT_TERMINAL_APP = "iTerm"
DEFAULT_TERMINAL_NAME = "iTerm2"
FINDER = "Finder"
INTELLIJ = "IntelliJ IDEA"
WEB_BROWSER = "Firefox"
WEB_BROWSER_LAUNCHER = "FirefoxProfileManager"
ACTIVITY_MONITOR = "Activity Monitor"
GHOSTTY = "com.mitchellh.ghostty"

-- HIDUTIL fixes
-- Remap Caps Lock to F18 using hidutil
-- local remap_output, remap_status = hs.execute [["/usr/bin/hidutil" "property" "--set" "{\"UserKeyMapping\":[{\"HIDKeyboardModifierMappingSrc\":0x700000039,\"HIDKeyboardModifierMappingDst\":0x70000006D}]}"]]

-- require 's00-remap-modifiers'
-- require 's02-caps-ctrl'

-- workplace.lua is stowed only on work machines. A missing module is expected;
-- any other error means workplace.lua itself is broken, so surface it.
-- Must load before s01-app-manager, which reads APP_MENU_EXTRA.
local workplaceOk, workplaceErr = pcall(require, 'workplace')
if not workplaceOk and not tostring(workplaceErr):find("module 'workplace' not found", 1, true) then
    print(workplaceErr)
    hs.alert.show("workplace.lua failed to load, see Console")
end

require 's01-app-manager'

-- require 's04-layout-manager'
require('s05-revamped-layout-manager')

capslockAsEscAndModifier = require('capslockAsEscAndModifier')
capslockAsEscAndModifierObj = capslockAsEscAndModifier.create({
    modsSchema = {DEFAULT = "cmd"}
})

hs.loadSpoon("hs_select_window")

-- customize bindings to your preference
local SWbindings = {
   all_windows =  { {"alt"}, "`"},
   app_windows =  { {"alt", "shift"}, "`"}
   -- all_windows =  { {}, "F18"},
   -- app_windows =  { {"shift"}, "F18"}
}
spoon.hs_select_window:bindHotkeys(SWbindings)

modifierLongPress = require('modifierLongPress')

-- BehaveLikeGnome3
modifierLongPress.create({
    -- modsSchema = {[DEFAULT_TERMINAL_NAME] = "cmd", [INTELLIJ] = "cmd", DEFAULT = "ctrl"},
    modsSchema = {[INTELLIJ] = "cmd", DEFAULT = "ctrl"},
    action = function() hs.spaces.toggleMissionControl() end,
    timeFrame = 0.05
})

-- ShowWindowsFocusedApp
modifierLongPress.create({
    -- modsSchema = {[DEFAULT_TERMINAL_NAME] = {"cmd", "shift"}, [INTELLIJ] = {"cmd", "shift"}, DEFAULT = {"ctrl", "shift"}},
    modsSchema = {[INTELLIJ] = {"cmd", "shift"}, DEFAULT = {"ctrl", "shift"}},
    action = function() hs.spaces.toggleAppExpose() end,
    timeFrame = 0.05
})

-- modifierLongPress.create({
--     modsSchema = {DEFAULT = "shift"},
--     action = function() hs.hid.capslock.toggle() end,
--     timeFrame = 2.0,
--     useTimer = true
-- })

hs.hotkey.bind({"cmd", "alt", "ctrl"}, "R", hs.reload)

-- hs.hotkey.bind({"shift", "alt"}, "z", function() hs.eventtap.keyStroke("<") end)
-- hs.hotkey.bind({"shift", "alt"}, "x", function() hs.eventtap.keyStrokes(">") end)
-- hs.hotkey.bind({"alt"}, ";", function() hs.eventtap.keyStrokes("ñ") end)
-- hs.hotkey.bind({"shift", "alt"}, ";", function() hs.eventtap.keyStrokes("Ñ") end)

-- PrntScr as Super for Thinkpad and PC keyboards
hs.hotkey.bind({}, "F13", nil, function() hs.spaces.toggleMissionControl() end)

-- Screensaver
hs.hotkey.bind({"cmd"}, "F1", nil, function() hs.caffeinate.startScreensaver() end)

-- Enable Alt-Tab: https://apple.stackexchange.com/a/402723
switcher_space = hs.window.switcher.new(hs.window.filter.new():setCurrentSpace(true):setDefaultFilter{})
hs.window.switcher.ui.showThumbnails = false
hs.window.switcher.ui.showSelectedThumbnail = false
hs.window.switcher.ui.selectedThumbnailSize = 100
hs.hotkey.bind('alt', 'tab', function()switcher_space:next()end)
hs.hotkey.bind('alt-shift', 'tab', function()switcher_space:previous()end)

local unswapModifiersInApps = require('unswapModifiersInApps')
UnswapModifiersInAppsObj = unswapModifiersInApps.create({
    bundleIds = {
        GHOSTTY,
    },
})
