local timer = require("hs.timer")
local eventtap = hs.eventtap
local events = eventtap.event.types
local properties = eventtap.event.properties

local extModule = {}

extModule.create = function(params)
    if not params.keyCode then
        print("Error in `keyLongPress`: `keyCode` must be provided.")
        return nil
    end

    local module = {}

    module.keyCode = type(params.keyCode) == "string" and hs.keycodes.map[params.keyCode] or params.keyCode
    module.timeFrame = params.timeFrame
    module.action = params.action
    module.state = { actionTimer = nil }

    module.reset = function()
        if module.state.actionTimer then
            module.state.actionTimer:stop()
        end
        module.state.actionTimer = nil
    end

    module.startTimer = function()
        if module.state.actionTimer then return end
        module.state.actionTimer = timer.doAfter(module.timeFrame, function()
            if module.action then
                local thisAppName = hs.application.frontmostApplication():name()
                module.action(thisAppName)
            end
            module.state.actionTimer = nil
        end)
    end

    module.eventWatcher = eventtap.new({events.keyDown, events.keyUp}, function(ev)
        local code = ev:getKeyCode()
        if code ~= module.keyCode then
            module.reset()
            return false
        end

        if ev:getType() == events.keyDown then
            -- ignore auto-repeat events
            if ev:getProperty(properties.keyboardEventAutorepeat) ~= 0 then
                return false
            end
            module.startTimer()
        elseif ev:getType() == events.keyUp then
            module.reset()
        end

        return false
    end):start()

    return module
end

return extModule
