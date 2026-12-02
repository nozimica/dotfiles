-- window_layout.lua
-- Window Layout Manager: save/restore window positions per display configuration

local M = {}

-- Configuration
local layoutDir = os.getenv("HOME") .. "/.hammerspoon/layouts"

-- Internal state

--------------------------------------------------------------------------------
-- Utility Functions
--------------------------------------------------------------------------------

--- Ensure the layouts directory exists
local function ensureLayoutDir()
    hs.fs.mkdir(layoutDir)
end

--- Generate a fingerprint hash for the current display configuration
--- Hashes monitor names, resolutions, and positions
local function getDisplayFingerprint()
    local screens = hs.screen.allScreens()
    local parts = {}

    for _, screen in ipairs(screens) do
        local name = screen:name() or "Unknown"
        local mode = screen:currentMode()
        local frame = screen:frame()
        local entry = string.format("%s:%dx%d@%d,%d",
            name,
            mode.w, mode.h,
            math.floor(frame.x), math.floor(frame.y)
        )
        table.insert(parts, entry)
    end

    -- Sort for consistent ordering regardless of screen enumeration order
    table.sort(parts)
    local fingerprint = table.concat(parts, "|")

    -- Use MD5 hash for a compact key
    return hs.hash.MD5(fingerprint)
end

--- Get the path to a layout file for a given fingerprint
local function layoutFilePath(fingerprint)
    return layoutDir .. "/" .. fingerprint .. ".json"
end

--- Load a layout file, returns table or nil
local function loadLayoutFile(fingerprint)
    local path = layoutFilePath(fingerprint)
    local file = io.open(path, "r")
    if not file then return nil end

    local content = file:read("*a")
    file:close()

    local data = hs.json.decode(content)
    return data
end

--- Save a layout table to file
local function saveLayoutFile(fingerprint, data)
    ensureLayoutDir()
    local path = layoutFilePath(fingerprint)
    local content = hs.json.encode(data, true)

    local file = io.open(path, "w")
    if not file then
        hs.alert.show("Error: Could not write layout file")
        return false
    end

    file:write(content)
    file:close()
    return true
end

--- Normalize a window title for saving/matching.
--- For Firefox: if the title contains a "[...]" prefix, only keep that prefix.
--- Otherwise keep the full title.
local function normalizeTitle(bundleID, title)
    if not title then return "" end

    -- Firefox bundle IDs
    if bundleID == "org.mozilla.firefox" or
       bundleID == "org.mozilla.firefoxdeveloperedition" or
       bundleID == "org.mozilla.nightly" then
        local bracket = title:match("^(%[.-%])")
        if bracket then
            return bracket
        end
    end

    return title
end

--- Capture all current window positions
local function captureWindows()
    local windows = {}
    local allWindows = hs.window.allWindows()

    for _, win in ipairs(allWindows) do
        local app = win:application()
        if app then
            local frame = win:frame()
            local screen = win:screen()
            local bundleID = app:bundleID() or ""
            local entry = {
                appName = app:name() or "",
                bundleID = bundleID,
                title = normalizeTitle(bundleID, win:title()),
                frame = {
                    x = frame.x,
                    y = frame.y,
                    w = frame.w,
                    h = frame.h
                },
                screenName = screen and screen:name() or "",
                isFullscreen = win:isFullScreen(),
                isMinimized = win:isMinimized()
            }
            table.insert(windows, entry)
        end
    end

    return windows
end

--- Score how well a saved window entry matches a current window
--- Higher score = better match
local function matchScore(saved, win)
    local app = win:application()
    if not app then return 0 end

    local score = 0
    local bundleID = app:bundleID() or ""
    local appName = app:name() or ""
    local title = normalizeTitle(bundleID, win:title())

    -- Bundle ID match (strongest signal)
    if saved.bundleID ~= "" and bundleID ~= "" and saved.bundleID == bundleID then
        score = score + 100
    end

    -- App name match
    if saved.appName ~= "" and appName ~= "" and saved.appName == appName then
        score = score + 50
    end

    -- Title match (weakest signal, titles change often)
    if saved.title ~= "" and title ~= "" then
        if saved.title == title then
            score = score + 25
        elseif string.find(title, saved.title, 1, true) or
               string.find(saved.title, title, 1, true) then
            score = score + 10
        end
    end

    return score
end

--- Find the best matching current window for a saved entry
--- Returns the window and removes it from the available pool
local function findBestMatch(saved, availableWindows)
    local bestWindow = nil
    local bestScore = 0
    local bestIndex = nil

    for i, win in ipairs(availableWindows) do
        local score = matchScore(saved, win)
        if score > bestScore then
            bestScore = score
            bestWindow = win
            bestIndex = i
        end
    end

    -- Require at least a bundle ID or app name match
    if bestScore >= 50 and bestIndex then
        table.remove(availableWindows, bestIndex)
        return bestWindow
    end

    return nil
end

--- Find a screen by name
local function findScreenByName(name)
    if not name or name == "" then return nil end

    local screens = hs.screen.allScreens()
    for _, screen in ipairs(screens) do
        if screen:name() == name then
            return screen
        end
    end

    return nil
end

--- Apply a saved window entry to a matched window
local function applyWindowPosition(saved, win)
    -- Handle minimized state
    if saved.isMinimized then
        win:minimize()
        return
    end

    -- Unminimize if needed
    if win:isMinimized() then
        win:unminimize()
    end

    -- Handle fullscreen
    if saved.isFullscreen then
        if not win:isFullScreen() then
            win:setFullScreen(true)
        end
        return
    else
        if win:isFullScreen() then
            win:setFullScreen(false)
            -- Give macOS a moment to exit fullscreen
            hs.timer.usleep(500000)
        end
    end

    -- Move to the correct screen first
    local targetScreen = findScreenByName(saved.screenName)
    if targetScreen then
        local currentScreen = win:screen()
        if currentScreen and currentScreen:name() ~= targetScreen:name() then
            win:moveToScreen(targetScreen, false, true)
        end
    end

    -- Set the frame position
    local frame = hs.geometry.rect(
        saved.frame.x,
        saved.frame.y,
        saved.frame.w,
        saved.frame.h
    )
    win:setFrame(frame)
end

--------------------------------------------------------------------------------
-- Public API
--------------------------------------------------------------------------------

--- Save the current window layout
function M.saveLayout()
    local fingerprint = getDisplayFingerprint()
    local existing = loadLayoutFile(fingerprint)
    local profileName = existing and existing.profileName or nil

    -- Prompt for a profile name
    local button, name = hs.dialog.textPrompt(
        "Save Window Layout",
        "Enter a name for this display profile:",
        profileName or "",
        "Save",
        "Cancel"
    )

    if button == "Cancel" then
        hs.alert.show("Layout save cancelled")
        return
    end

    local windows = captureWindows()
    local data = {
        profileName = name,
        fingerprint = fingerprint,
        savedAt = os.date("%Y-%m-%d %H:%M:%S"),
        screenCount = #hs.screen.allScreens(),
        windows = windows
    }

    if saveLayoutFile(fingerprint, data) then
        hs.alert.show(string.format("Layout saved: \"%s\" (%d windows)", name, #windows))
    end
end

--- Restore the window layout for the current display configuration
function M.restoreLayout()
    local fingerprint = getDisplayFingerprint()
    local data = loadLayoutFile(fingerprint)

    if not data then
        print("Trying with: " .. fingerprint)
        hs.alert.show("No saved layout for current display configuration")
        return
    end

    local savedWindows = data.windows or {}
    local availableWindows = hs.window.allWindows()
    local restored = 0

    for _, saved in ipairs(savedWindows) do
        local win = findBestMatch(saved, availableWindows)
        if win then
            applyWindowPosition(saved, win)
            restored = restored + 1
        end
    end

    hs.alert.show(string.format("Restored layout \"%s\": %d/%d windows",
        data.profileName or "Unnamed",
        restored,
        #savedWindows
    ))
end

--- Show the current display profile name
function M.showCurrentProfile()
    local fingerprint = getDisplayFingerprint()
    local data = loadLayoutFile(fingerprint)

    if data then
        local screens = hs.screen.allScreens()
        local screenNames = {}
        for _, s in ipairs(screens) do
            table.insert(screenNames, s:name() or "Unknown")
        end

        hs.alert.show(string.format(
            "Profile: \"%s\"\nScreens: %s\nWindows saved: %d\nLast saved: %s",
            data.profileName or "Unnamed",
            table.concat(screenNames, ", "),
            #(data.windows or {}),
            data.savedAt or "Unknown"
        ), 4)
    else
        hs.alert.show("No profile saved for current display configuration")
    end
end

--- List all saved profiles
function M.listProfiles()
    ensureLayoutDir()

    local profiles = {}
    for file in hs.fs.dir(layoutDir) do
        if file:match("%.json$") then
            local path = layoutDir .. "/" .. file
            local f = io.open(path, "r")
            if f then
                local content = f:read("*a")
                f:close()
                local data = hs.json.decode(content)
                if data then
                    table.insert(profiles, string.format(
                        "• %s (%d screens, %d windows)",
                        data.profileName or "Unnamed",
                        data.screenCount or 0,
                        #(data.windows or {})
                    ))
                end
            end
        end
    end

    if #profiles == 0 then
        hs.alert.show("No saved profiles")
    else
        hs.alert.show("Saved Profiles:\n" .. table.concat(profiles, "\n"), 5)
    end
end

local hyper = {"cmd", "alt", "ctrl"}
-- Bind hotkeys
hs.hotkey.bind(hyper, "a", function() M.saveLayout() end)
hs.hotkey.bind(hyper, "l", function() M.restoreLayout() end)
hs.hotkey.bind(hyper, "v", function() M.showCurrentProfile() end)
hs.hotkey.bind(hyper, "n", function() M.listProfiles() end)
hs.alert.show("Window Layout Manager loaded")

return M
