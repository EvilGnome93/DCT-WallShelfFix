-- Wall Shelf Fix: cables on a wall cable shelf pass straight through walls at shelf height.
-- The work is done in shelfpass.lua; this file starts it and stops it.

local VERSION = "1.0.0"
local START_DELAY = 10      -- seconds after a save has loaded; until then the game is still building its menus
local TICK = 50             -- ms; every tick does a small part of the work

local cfg = DCT.config({ enabled = true })
if cfg.enabled == false then
  DCT.on("mods_loaded", function() DCT.log("Wall Shelf Fix %s is switched off in the settings", VERSION) end)
  return
end

local shelfpass = require("shelfpass")
local worker = shelfpass.new({
  log = DCT.warn,
  authority = function() return DCT.has_authority() end,
})

local ready, load = false, 0
local function stop()
  ready, load = false, load + 1
  worker.reset()
end

DCT.on("map_loaded", stop)
DCT.on("game_ready", function()
  stop()
  local this = load
  DCT.after(START_DELAY * 1000, function()
    if this ~= load then return end           -- another world was loaded meanwhile
    ready = true
    DCT.log("started")
  end)
end)

shelfpass.hook_edits(DCT, function() return ready and worker or nil end)
DCT.every(TICK, function()
  if ready then worker.tick() end
end)

DCT.on("mods_loaded", function() DCT.log("Wall Shelf Fix %s loaded", VERSION) end)
