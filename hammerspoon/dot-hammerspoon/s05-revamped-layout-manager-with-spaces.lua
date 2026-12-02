-- window_layout.lua
-- Window Layout Manager: save/restore window positions per display configuration
-- Includes Spaces support via hs.spaces (private API)

local M = {}

local json = hs.json
local fs = hs.fs
local spaces = require("hs.spaces")

-- Configuration
local layoutDir = os.getenv("HOME") .. "/.hammerspoon/layouts"
local debounceDelay = 1.5

-- Internal state
local screenWatcher = nil
local debounceTimer = nil

--------------------------------------------------------------------------------
-- Utility Functions
--------------------------------------------------------------------------------

--- Ensure the layouts directory exists
local function ensureLayoutDir()
    fs.mkdir(layoutDir)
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

    local data = json.decode(content)
    return data
end

--- Save a layout table to file
local function saveLayoutFile(fingerprint, data)
    ensureLayoutDir()
    local path = layoutFilePath(fingerprint)
    local content = json.encode(data, true)

    local file = io.open(path, "w")
    if not file then
        hs.alert.show("Error: Could not write layout file")
        return false
    end

    file:write(content)
    file:close()
    return true
end

--------------------------------------------------------------------------------
-- Spaces Helpers
--------------------------------------------------------------------------------

--- Get the space ID for a given window
--- Returns the first space the window belongs to, or nil
local function getWindowSpaceID(win)
    local winID = win:id()
    if not winID then return nil end

    local ok, spaceList = pcall(spaces.windowSpaces, winID)
    if ok and spaceList and #spaceList > 0 then
        return spaceList[1]
    end
    return nil
end

--- Build a map of screen UUID -> ordered list of space IDs
--- Returns: { screenUUID = { spaceID1, spaceID2, ... }, ... }
local function getSpacesLayout()
    local ok, layout = pcall(spaces.allSpaces)
    if not ok or not layout then return {} end
    return layout
end

--- Get the space index (1-based) for a space ID within its screen
--- Returns index and screen UUID, or nil
local function getSpaceIndex(spaceID)
    local layout = getSpacesLayout()
    for screenUUID, spaceList in pairs(layout) do
        for i, sid in ipairs(spaceList) do
            if sid == spaceID then
                return i, screenUUID
            end
        end
    end
    return nil, nil
end

--- Find a space ID by screen name and space index
--- Returns spaceID or nil
local function findSpaceByScreenAndIndex(screenName, spaceIndex)
    if not screenName or not spaceIndex then return nil end

    local layout = getSpacesLayout()
    local screens = hs.screen.allScreens()

    -- Map screen name -> screen UUID
    for _, screen in ipairs(screens) do
        if screen:name() == screenName then
            local uuid = screen:getUUID()
            if uuid and layout[uuid] then
                local spaceList = layout[uuid]
                if spaceIndex <= #spaceList then
                    return spaceList[spaceIndex]
                end
            end
        end
    end
    return nil
end

--- Get the currently focused/active space
local function getActiveSpace()
    local ok, spaceID = pcall(spaces.activeSpaceOnScreen)
    if ok then return spaceID end
    return nil
end

--------------------------------------------------------------------------------
-- Window Capture & Matching
--------------------------------------------------------------------------------

--- Capture all current window positions, including Space info
--- Uses hs.window.filter to see windows across all Spaces
local function captureWindows()
    local windows = {}

    -- Use a window filter that includes windows on other spaces
    local wf = hs.window.filter.new()
    wf:setDefaultFilter({})
    -- setOverrideFilter to get windows from all spaces
    wf:setOverrideFilter({
        visible = nil,        -- include hidden/minimized
        allowOtherSpaces = true,
    })

    local allWindows = wf:getWindows()

    for _, win in ipairs(allWindows) do
        local app = win:application()
        if app then
            local frame = win:frame()
            local screen = win:screen()

            -- Get space info
            local spaceID = getWindowSpaceID(win)
            local spaceIndex, _ = nil, nil
            if spaceID then
                spaceIndex, _ = getSpaceIndex(spaceID)
            end

            local entry = {
                appName = app:name() or "",
                bundleID = app:bundleID() or "",
                title = win:title() or "",
                frame = {
                    x = frame.x,
                    y = frame.y,
                    w = frame.w,
                    h = frame.h
                },
                screenName = screen and screen:name() or "",
                spaceIndex = spaceIndex,  -- 1-based index of the Space on its screen
                isFullscreen = win:isFullScreen(),
                isMinimized = win:isMinimized()
            }
            table.insert(windows, entry)
        end
    end

    -- Clean up the filter
    wf:delete()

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
    local title = win:title() or ""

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

--- Move a window to the correct Space
--- Returns true if the window was moved (or was already there)
local function moveWindowToSpace(win, saved)
    if not saved.spaceIndex or not saved.screenName then
        return true -- no space info saved, skip
    end

    local targetSpaceID = findSpaceByScreenAndIndex(saved.screenName, saved.spaceIndex)
    if not targetSpaceID then
        return true -- target space doesn't exist (fewer spaces now), skip
    end

    -- Check if window is already on the target space
    local currentSpaceID = getWindowSpaceID(win)
    if currentSpaceID == targetSpaceID then
        return true -- already there
    end

    -- Move window to the target space
    local ok, err = pcall(spaces.moveWindowToSpace, win:id(), targetSpaceID)
    if not ok then
        -- Silently fail - the private API may not work in all cases
        return false
    end

    return true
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

    -- Move to the correct Space first
    moveWindowToSpace(win, saved)

    -- Move to the correct screen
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
    local restored = 0

    -- Use window filter to get windows across all Spaces
    local wf = hs.window.filter.new()
    wf:setOverrideFilter({
        visible = nil,
        allowOtherSpaces = true,
    })
    local availableWindows = wf:getWindows()

    -- Remember current space so we can return to it
    local originalSpace = getActiveSpace()

    for _, saved in ipairs(savedWindows) do
        local win = findBestMatch(saved, availableWindows)
        if win then
            applyWindowPosition(saved, win)
            restored = restored + 1
        end
    end

    -- Return to original space after restore
    if originalSpace then
        pcall(spaces.gotoSpace, originalSpace)
    end

    -- Clean up filter
    wf:delete()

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

        -- Count spaces per screen
        local layout = getSpacesLayout()
        local spaceCounts = {}
        for _, screen in ipairs(screens) do
            local uuid = screen:getUUID()
            if uuid and layout[uuid] then
                table.insert(spaceCounts, string.format("%s: %d spaces",
                    screen:name(), #layout[uuid]))
            end
        end

        hs.alert.show(string.format(
            "Profile: \"%s\"\nScreens: %s\n%s\nWindows saved: %d\nLast saved: %s",
            data.profileName or "Unnamed",
            table.concat(screenNames, ", "),
            table.concat(spaceCounts, ", "),
            #(data.windows or {}),
            data.savedAt or "Unknown"
        ), 5)
    else
        hs.alert.show("No profile saved for current display configuration")
    end
end

--- List all saved profiles
function M.listProfiles()
    ensureLayoutDir()

    local profiles = {}
    for file in fs.dir(layoutDir) do
        if file:match("%.json$") then
            local path = layoutDir .. "/" .. file
            local f = io.open(path, "r")
            if f then
                local content = f:read("*a")
                f:close()
                local data = json.decode(content)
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

--- Start the screen watcher for auto-restore on display changes
function M.startWatcher()
    screenWatcher = hs.screen.watcher.new(function()
        -- Debounce: wait for display configuration to settle
        if debounceTimer then
            debounceTimer:stop()
        end

        debounceTimer = hs.timer.doAfter(debounceDelay, function()
            local fingerprint = getDisplayFingerprint()
            local data = loadLayoutFile(fingerprint)

            if data then
                hs.alert.show(string.format(
                    "Display change detected. Restoring \"%s\"...",
                    data.profileName or "Unnamed"
                ))
                -- Small additional delay for windows to settle after display change
                hs.timer.doAfter(0.5, function()
                    M.restoreLayout()
                end)
            else
                hs.alert.show("Display change detected. No saved layout found.")
            end
        end)
    end)

    screenWatcher:start()
end

--- Stop the screen watcher
function M.stopWatcher()
    if screenWatcher then
        screenWatcher:stop()
        screenWatcher = nil
    end
    if debounceTimer then
        debounceTimer:stop()
        debounceTimer = nil
    end
end

return M
