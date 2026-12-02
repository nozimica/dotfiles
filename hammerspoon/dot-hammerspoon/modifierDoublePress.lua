local alert = require("hs.alert")
local timer = require("hs.timer")
local application = require("hs.application")

local events = hs.eventtap.event.types

local extModule = {}

extModule.create = function(params)
    if not params.modsSchema["DEFAULT"] then
        print("Error in `modifierDoublePress`: `modsSchema['DEFAULT']` must exist.")
    end

    local module = {}

    -- Save this in your Hammerspoon configuration directiorn (~/.hammerspoon/) 
    -- You either override timeFrame and action here or after including this file from another, e.g.

    -- how quickly must the two single ctrl taps occur?
    module.timeFrame = params.timeFrame
    module.action = params.action
    module.modsSchema = params.modsSchema
    module.lastVisitedAppName = nil

    module.updateModifierToLookFor = function(thisAppName)
        if module.lastVisitedAppName ~= thisAppName then
            if module.modsSchema[thisAppName] then
                module.modifier = module.modsSchema[thisAppName]
            else
                module.modifier = module.modsSchema["DEFAULT"]
            end
            module.lastVisitedAppName = thisAppName
        end
    end


    -- Synopsis:

    -- what we're looking for is 4 events within a set time period and no intervening other key events:
    --  flagsChanged with only ctrl = true
    --  flagsChanged with all = false
    --  flagsChanged with only ctrl = true
    --  flagsChanged with all = false

    local timeFirstControl, firstDown, secondDown = 0, false, false

    -- verify that no keyboard flags are being pressed
    local noFlags = function(ev)
        for k,v in pairs(ev:getFlags()) do
            if v then
                return false
            end
        end
        return true
    end

    -- verify that *only* the looked after mod flag is being pressed
    local onlyLookedAfterMod = function(ev)
        local result = ev:getFlags()[module.modifier]
        for k,v in pairs(ev:getFlags()) do
            if k ~= module.modifier and v then
                result = false
                break
            end
        end
        return result
    end

    -- the actual workhorse
    module.eventWatcher = hs.eventtap.new({events.flagsChanged, events.keyDown}, function(ev)
        -- if it's been too long; previous state doesn't matter
        if (timer.secondsSinceEpoch() - timeFirstControl) > module.timeFrame then
            timeFirstControl, firstDown, secondDown = 0, false, false
        end

        local thisAppName = application.frontmostApplication():name()
        module.updateModifierToLookFor(thisAppName)
        if ev:getType() == events.flagsChanged then
            if noFlags(ev) and firstDown and secondDown then -- ctrl up and we've seen two, so do action
                if module.action then module.action(thisAppName) end
                timeFirstControl, firstDown, secondDown = 0, false, false
            elseif onlyLookedAfterMod(ev) and not firstDown then         -- ctrl down and it's a first
                firstDown = true
                timeFirstControl = timer.secondsSinceEpoch()
            elseif onlyLookedAfterMod(ev) and firstDown then             -- ctrl down and it's the second
                secondDown = true
            elseif not noFlags(ev) then                        -- otherwise reset and start over
                timeFirstControl, firstDown, secondDown = 0, false, false
            end
        else -- it was a key press, so not a lone ctrl char -- we don't care about it
            timeFirstControl, firstDown, secondDown = 0, false, false
        end
        return false
    end):start()

    return module
end

return extModule
