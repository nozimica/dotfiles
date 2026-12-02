-- =============================================================
-- unswapModifiersInApps
--
-- Undo the global macOS ctrl<->cmd swap for a configurable set of
-- apps, so those apps see NATIVE modifiers while every other app
-- keeps the swap.
--
-- Context: the OS-level swap (System Settings > Keyboard > Modifier
-- Keys) is global. It hands every app swapped modifiers:
--   physical Ctrl -> cmd     physical Cmd -> ctrl
-- For a terminal running Neovim (or an IDE) you usually want the
-- native layout back: physical Ctrl = ctrl (so <C-n> reaches the app)
-- and physical Cmd = cmd (so the app's own Cmd shortcuts still fire).
-- This module swaps the modifiers back, but ONLY when one of the
-- listed apps is focused, cancelling the OS swap inside those apps.
--
-- HARD DEPENDENCY: this assumes the global OS ctrl<->cmd swap is ON.
-- If you ever turn that swap OFF, this module will INTRODUCE a swap
-- inside the listed apps (wrong direction). Disable this module too.
--
-- Detection is LIVE per keystroke via hs.window.focusedWindow():
--   :application():bundleID(). This is deliberate. A cached-boolean
-- design driven by hs.window.filter's windowFocused event does NOT
-- update when hs.window.switcher (alt+tab) raises a window via
-- AXRaise, so the un-swap silently stops after alt+tab. Live lookup
-- is correct in every focus path (click, alt+tab, Spaces).
--
-- The swap edits the RAW flag mask, not getFlags()/setFlags(). The
-- table form of setFlags() rebuilds the mask from device-independent
-- bits only and drops the left/right device bits. Ghostty needs those
-- bits for `macos-option-as-alt = left|right`; without them both
-- Option keys look identical. Events with no ctrl/cmd pass untouched.
--
-- Find an app's bundle ID by focusing it and running in the Console:
--   hs.application.frontmostApplication():bundleID()
--
-- Usage (from init.lua):
--   unswapModifiersInApps = require('unswapModifiersInApps')
--   unswapModifiersInAppsObj = unswapModifiersInApps.create({
--       bundleIds = {
--           "com.mitchellh.ghostty",
--           -- "com.jetbrains.intellij",   -- confirm the exact id first
--       },
--       -- debug = true,                            -- optional
--   })
--
-- Runtime helpers:
--   unswapModifiersInAppsObj:addBundleId("com.jetbrains.intellij")
--   unswapModifiersInAppsObj:removeBundleId("com.mitchellh.ghostty")
--   unswapModifiersInAppsObj:listBundleIds()
-- =============================================================

local extModule = {}

local M = hs.eventtap.event.rawFlagMasks

local CMD_BITS  = M.command | M.deviceLeftCommand | M.deviceRightCommand
local CTRL_BITS = M.control | M.deviceLeftControl | M.deviceRightControl

-- Each cmd bit maps to its ctrl counterpart and vice versa, per side.
local SWAP_PAIRS = {
  { M.command,            M.control },
  { M.deviceLeftCommand,  M.deviceLeftControl },
  { M.deviceRightCommand, M.deviceRightControl },
  { M.control,            M.command },
  { M.deviceLeftControl,  M.deviceLeftCommand },
  { M.deviceRightControl, M.deviceRightCommand },
}

local function swapCmdCtrl(raw)
  local out = raw & ~(CMD_BITS | CTRL_BITS)
  for _, pair in ipairs(SWAP_PAIRS) do
    if (raw & pair[1]) ~= 0 then out = out | pair[2] end
  end
  return out
end

extModule.create = function(params)
  params = params or {}

  if type(params.bundleIds) ~= "table" or #params.bundleIds == 0 then
    print("Error in `unswapModifiersInApps`: `bundleIds` must be a non-empty array of bundle-id strings.")
    return nil
  end

  local module = {}

  module.inDebug = params.debug or false

  -- Target apps kept as a set for O(1) membership tests on the hot path.
  module.targets = {}
  for _, id in ipairs(params.bundleIds) do
    module.targets[id] = true
  end

  local function logDebug(msg)
    if module.inDebug then print("[unswapModifiersInApps] " .. msg) end
  end

  -- Is the focused window's app one of our targets?
  -- Live lookup: correct after alt+tab (see AXRaise note above).
  local function focusedIsTarget()
    local win = hs.window.focusedWindow()
    local app = win and win:application()
    if not app then return false end
    return module.targets[app:bundleID()] == true
  end

  -- The single un-swap tap. Exactly ONE instance must be active;
  -- two overlapping taps would double-swap (net no-op).
  module.tap = hs.eventtap.new(
    { hs.eventtap.event.types.keyDown, hs.eventtap.event.types.keyUp },
    function(e)
      if not focusedIsTarget() then return false end

      local raw = e:rawFlags()
      if (raw & (CMD_BITS | CTRL_BITS)) == 0 then return false end

      local out = swapCmdCtrl(raw)
      if module.inDebug then
        logDebug(string.format("raw 0x%08x -> 0x%08x", raw, out))
      end
      e:rawFlags(out)
      return false  -- pass the (now un-swapped) event through
    end)

  module.tap:start()

  -- ── Runtime management helpers ───────────────────────────────
  function module:addBundleId(id)
    module.targets[id] = true
    logDebug("added " .. id)
  end

  function module:removeBundleId(id)
    module.targets[id] = nil
    logDebug("removed " .. id)
  end

  function module:listBundleIds()
    local ids = {}
    for id in pairs(module.targets) do ids[#ids + 1] = id end
    return ids
  end

  -- ── Auto-recover the tap after sleep/wake/unlock ─────────────
  -- Mirrors capslockAsEscAndModifier.lua: system events can silently
  -- disable eventtaps, so re-arm on wake and on a periodic safety net.
  local function restartTap()
    module.tap:stop()
    hs.timer.doAfter(0.5, function()
      module.tap:start()
      logDebug("tap restarted")
    end)
  end

  module.CaffeinateWatcher = hs.caffeinate.watcher.new(function(event)
    if event == hs.caffeinate.watcher.systemDidWake
        or event == hs.caffeinate.watcher.screensDidUnlock then
      logDebug("wake/unlock detected, restarting tap...")
      hs.timer.doAfter(1, restartTap)
    end
  end)
  module.CaffeinateWatcher:start()

  -- Safety net: unconditionally restart every 5 min.
  module.RecoveryTimer = hs.timer.doEvery(300, restartTap)

  print("unswapModifiersInApps active for: " .. table.concat(module:listBundleIds(), ", "))
  return module
end

return extModule
