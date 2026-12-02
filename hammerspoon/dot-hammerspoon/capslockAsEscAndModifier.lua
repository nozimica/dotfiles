-- =============================================================
-- Caps Lock (remapped to F18 via hidutil) - triple behavior:
--   tap        - Escape
--   double tap - toggle Caps Lock
--   hold + key - switch app (or Ctrl in Ghostty)
-- =============================================================
-- https://eshlox.net/capslock-super-key
-- =============================================================

local utils = require('utils')
local extModule = {}
extModule.create = function(params)
  if not params.modsSchema["DEFAULT"] then
    print("Error in `capslockAsEscAndModifier`: `modsSchema['DEFAULT']` argument must be provided.")
    return nil
  end
  local module = {}

  print("Caps Lock being remapped")
  -- Config
  module.modsSchema = params.modsSchema
  module.F18 = 79

  -- State (global so recovery timer and console can access them)
  module.F18Down = false
  module.ShiftDown = false
  module.UsedAsModifier = false
  module.inDebug = false

  local function logDebug(msg)
    if module.inDebug then
      print(msg)
    end
  end
  local function onlyShiftAndFnDetected(e)
    local flags = e:getFlags()
    return flags["shift"] ~= nil and flags["fn"] ~= nil and utils.tableLength(flags) == 2
  end

  -- LastTapTime = 0
  -- PendingEscape = nil

  -- Caps Lock indicator
  local function showCapsState(on)
    hs.alert.closeAll()
    hs.alert.show(on and "CAPS ON" or "caps off", 0.6)
  end

  -- Key down handler
  -- Four cases, mutually exclusive:
  -- 1. keyDown F18: remember F18 pressed (F18Down), and consume
  --   1a. with shift already down: don't toggle yet, on F18 keyUp will toggle CAPS, if it wasn't used as modifier
  --   1b. F18 alone: remember not yet being a modifier (wait for other normal key)
  -- 2. keyDown normal key with F18Down: disable CAPS toggle and remember that was used as modifier
  --     - with F18Down only, set flags CMD 
  --     - with F18Down and shift, send CMD+shift and remember that was used as modifier
  module.DownTap = hs.eventtap.new({ hs.eventtap.event.types.keyDown }, function(e)
    -- print("At beginning keyDown: ", hs.inspect(e:getKeyCode()))
    if e:getKeyCode() == module.F18 then
      if e:getProperty(hs.eventtap.event.properties.keyboardEventAutorepeat) ~= 0 then
        return true
      end
      if not module.F18Down then
        module.F18Down = true
        module.ShiftDown = onlyShiftAndFnDetected(e)
        if module.ShiftDown then
          logDebug("keyDown case 1a")
          return true
        end
        logDebug("keyDown case 1b")
        module.UsedAsModifier = false
      end
      return true
    end

    if module.F18Down then
      if not module.UsedAsModifier then
        logDebug("keyDown case 2")
        module.UsedAsModifier = true
      end
        
      local FlagsSent = e:getFlags()
      FlagsSent[module.modsSchema['DEFAULT']] = true
      e:setFlags(FlagsSent)
    end

    return false
  end)

  -- Key up handler
  -- Three cases:
  -- - keyUp F18 alone and not used as modifier: use as Esc and consume
  -- - keyUp F18 alone after used as modifier: forget about modifier and consume
  -- - keyUp F18 with shift pressed: toggle CAPS and consume
  module.UpTap = hs.eventtap.new({ hs.eventtap.event.types.keyUp }, function(e)
    if e:getKeyCode() ~= module.F18 then
      return false
    end

    -- Snapshot decision inputs, then reset all per-gesture state up front
    -- so any synthesized key event below cannot re-enter DownTap with stale flags.
    local wasModifier = module.UsedAsModifier
    local wasShift    = module.ShiftDown
    module.F18Down        = false
    module.UsedAsModifier = false
    module.ShiftDown      = false

    if wasModifier then
      logDebug("keyUp: F18 used as modifier")
    elseif wasShift then
      logDebug("keyUp: Shift+F18 with no other key: toggle Caps Lock")
      hs.hid.capslock.toggle()
      showCapsState(hs.hid.capslock.get())
    else
      logDebug("keyUp: Bare F18 tap: Escape")
      hs.timer.doAfter(0, function()
        hs.eventtap.keyStroke({}, "escape", 0)
      end)
    end

    return true
  end)

  -- Start
  module.DownTap:start()
  module.UpTap:start()

  -- ── Auto-recover eventtaps after sleep/wake ──────────────────
  local function restartTaps()
    module.DownTap:stop()
    module.UpTap:stop()
    hs.timer.doAfter(0.5, function()
      module.DownTap:start()
      module.UpTap:start()
      logDebug("Eventtaps restarted")
    end)
  end

  module.CaffeinateWatcher = hs.caffeinate.watcher.new(function(event)
    if event == hs.caffeinate.watcher.systemDidWake
        or event == hs.caffeinate.watcher.screensDidUnlock then
      logDebug("Wake/unlock detected, restarting taps...")
      hs.timer.doAfter(1, restartTaps)
    end
  end)
  module.CaffeinateWatcher:start()

  -- Safety net: unconditionally restart every 5 min
  module.RecoveryTimer = hs.timer.doEvery(300, restartTaps)

  print("Caps Lock remapped")
  return module
end

return extModule
