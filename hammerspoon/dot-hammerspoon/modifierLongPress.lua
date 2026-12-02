local timer    = require("hs.timer")
local events = hs.eventtap.event.types
local extModule = {}

extModule.create = function(params)
    if not params.modsSchema["DEFAULT"] then
        print("Error in `modifierLongPress`: `modsSchema['DEFAULT']` must exist.")
        return nil
    end
    local module = {}

    -- how long a press would be considered as a "long press"
    module.timeFrame = params.timeFrame

    -- what to do when the long press occurs
    -- module.action = function(thisAppName)
    --     hs.alert(string.format("You long pressed the modifier in '%s'!", thisAppName))
    -- end
    module.action = params.action
    module.modsSchema = params.modsSchema
    module.useTimer = params.useTimer
    module.lastVisitedAppName = nil

    local fromListToHash = function(list)
        local r = {}
        if type(list)=='string' then
            list = {list}
        end
        for i, mod_i in pairs(list) do
            r[mod_i] = false
        end
        return r
    end

    module.updateModifierToLookFor = function(thisAppName)
        if module.lastVisitedAppName ~= thisAppName then
            local thisAppKey
            if module.modsSchema[thisAppName] then
                thisAppKey = thisAppName
            else
                thisAppKey = "DEFAULT"
            end
            module.modifiers = fromListToHash(module.modsSchema[thisAppKey])
            module.lastVisitedAppName = thisAppName
        end
    end

    -- returns whether anyOther, someOfOurs is activated
    -- first two as false mean noFlags at all
    local readAndUpdateActiveFlags = function(ev)
        local activeFlags = { ["anyOther"] = false, ["someOfOurs"] = false }
        for k,v in pairs(ev:getFlags()) do
            if module.modifiers[k] ~= nil then
                module.modifiers[k] = v
                activeFlags["someOfOurs"] = true
            else
                activeFlags["anyOther"] = true
            end
        end
        return activeFlags
    end

    local allModsPressed = function(modifiers)
        for k,v in pairs(modifiers) do
            if not v then
                return false
            end
        end
        return true
    end

    module.state = {timeFirstModifier = 0, otherMod = false, actionTimer = nil}
    module.reset = function()
        -- print("resetting")
        if module.state.actionTimer then
            module.state.actionTimer:stop()
        end
        module.state = {timeFirstModifier = 0, otherMod = false, actionTimer = nil}
        for k, v in pairs(module.modifiers) do
            module.modifiers[k] = false
        end
    end

    module.readyForAction = function()
        return module.state.timeFirstModifier > 0 and not module.state.otherMod and allModsPressed(module.modifiers)
    end

    module.startTimer = function()
        if module.state.actionTimer then return end -- already running
        module.state.actionTimer = timer.doAfter(module.timeFrame, function()
            if not module.state.otherMod and allModsPressed(module.modifiers) then
                if module.action then
                    local thisAppName = hs.application.frontmostApplication():name()
                    module.action(thisAppName)
                end
            end
            module.reset()
        end)
    end
    -- the actual workhorse: what we're looking for is 2 events separated by at least 'timeFrame' and no intervening other key events:
    --  flagsChanged with only <modifier> = true
    --  flagsChanged with all = false

    -- - before state: timeFirstModifier == 0, otherMod == false
    -- - pressing mod: set timer, timeFirstModifier > 0
    -- - pressing other mod: reset timer, otherMod == true
    -- - after releasing all mods, check flags:
    -- -- run action if possible
    -- -- reset flags
    module.eventWatcher = hs.eventtap.new({events.flagsChanged, events.keyDown}, function(ev)
        -- print(hs.inspect(timer.secondsSinceEpoch()))
        -- print(hs.inspect(timeFirstModifier))
        -- if it's been too little time; previous state doesn't matter
        if not module.useTimer then
            if module.state.timeFirstModifier > 0 and (timer.secondsSinceEpoch() - module.state.timeFirstModifier) < module.timeFrame then
                module.reset()
            end
        end

        local thisAppName = hs.application.frontmostApplication():name()
        module.updateModifierToLookFor(thisAppName)
        if ev:getType() == events.flagsChanged then
            -- print(hs.inspect(ev:getFlags()))
            -- print(hs.inspect(module.state))
            local activeFlags = readAndUpdateActiveFlags(ev)
            if not activeFlags["anyOther"] and not activeFlags["someOfOurs"] then
                if not module.useTimer and module.readyForAction() then -- <modifier> down and up during at least 'timeFrame', run the action
                    -- print("noFlags and firstDown and timeFirstModifier > 0")
                    if module.action then module.action(thisAppName) end
                end
                module.reset()
            elseif not activeFlags["anyOther"] and activeFlags["someOfOurs"] then         -- <modifier> down and it's a first
                if not module.useTimer then
                    if module.state.timeFirstModifier == 0 then 
                        module.state.timeFirstModifier = timer.secondsSinceEpoch()
                    end
                else
                    if allModsPressed(module.modifiers) then
                        module.startTimer()
                    end
                end
            else                        -- otherwise reset and start over
                -- print("more flags")
                module.state.otherMod = true
            end
        else -- it was a key press, so not a lone <modifier> char -- we don't care about it
            -- print(hs.inspect(ev:getType()))
            module.reset()
        end
        return false
    end):start()

    -- module.keyprobber = hs.eventtap.new({events.keyDown, events.systemDefined}, function(event)
    --     local type = event:getType()
    --     if type == events.keyDown then
    --         print(hs.keycodes.map[event:getKeyCode()])
    --     elseif type == events.systemDefined then
    --         local t = event:systemKey()
    --         if t.down then
    --             print("System key: " .. t.key)
    --         end
    --     end
    -- end):start()

    return module
end

return extModule
