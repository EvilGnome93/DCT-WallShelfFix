-- Wall Shelf Fix: the part that does the work.
-- routes: a cable that leaves its shelf only to pass a wall at the floor gets a straight route through that wall.
-- frames: the game draws the opening from the floor up to the cable; it becomes one small opening per shelf.
-- planning: while the game plans a cable edit, walls between two shelves are open for its planner (see open_walls).
-- Apart from that split second, walls and their collision are never changed.

local M = {}

local FLOOR = 50          -- cm: corners less than this above their floor lie on the floor, higher on a shelf
local ON_FLOOR = 6        -- cm: a wall whose bottom is this close to a floor stands on it (upstairs too)
local MAX_GAP = 100       -- cm between the two sides of a detour
local MAX_THICK = 17      -- cm, the thickest wall the game lets cables through (MaxWallPassThickness)
local SHELF_REACH = 30    -- cm from the end of a shelf to the wall
local PAWN, IGNORE = 2, 0 -- ECC_Pawn (the channel the game's cable planner uses), ECR_Ignore
local PAD = 1.2           -- cm of air around a cable in an opening (WallPassPadding)
local LANE = 20           -- cm, width of a shelf lane (ShelfLaneWidth); what does not fit goes on top
local MAX_ROWS = 3        -- layers on a shelf (ShelfMaxRows)
local BUNDLE_GAP = 0.4    -- cm between cables (BundleGap)
local MAX_FIXES = 10      -- per cable per minute, then wait a minute

-- EDCTUtilityKind -> cable radius in cm (DCTCableRouteComponent)
local RADIUS = { [0] = 1.4, [1] = 3.0, [2] = 0.9, [3] = 1.6, [4] = 2.0, [5] = 2.0, [6] = 2.6 }

local DIST = { { prop = "InputCablePoints", src = "InputSource", rep = "OnRep_Input" } }
local RACK = {
  { prop = "PowerCablePoints", src = "PowerSource", rep = "OnRep_CablePoints", kind = 0 },
  { prop = "CoolingCablePoints", src = "CoolingSource", rep = "OnRep_CablePoints", kind = 1 },
  { prop = "DataCablePoints", src = "DataSource", rep = "OnRep_CablePoints", kind = 2 },
}

local function valid(o)
  if o == nil then return false end
  local ok, r = pcall(function() return o:IsValid() end)
  return ok and r == true
end
-- Sold objects stay in memory for up to a minute and IsValid still accepts them, so placed things are checked with this.
local alive = DCT.valid
local function near(a, b) return math.abs(a - b) < 1 end
local function name(o) return o:GetFName():ToString() end
local function same(a, b) return near(a.X, b.X) and near(a.Y, b.Y) and near(a.Z, b.Z) end
-- b lies on the straight, axis-aligned line from a to c
local function straight(a, b, c)
  if not (near(a.Z, b.Z) and near(b.Z, c.Z)) then return false end
  if near(a.X, b.X) and near(b.X, c.X) then return (b.Y - a.Y) * (c.Y - b.Y) >= 0 end
  if near(a.Y, b.Y) and near(b.Y, c.Y) then return (b.X - a.X) * (c.X - b.X) >= 0 end
  return false
end

-- Walls ---------------------------------------------------------------------------------------------------------

-- Does something stand on a floor at height z here? Second Floor (TheBeepBoop) puts a floor 4.25 m up, and walls
-- built on it have their bottom there (18.12.2026).
local BLACK = { R = 0, G = 0, B = 0, A = 0 }
local function floor_at(x, y, z)
  local lib, world = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"), DCT.world()
  if not valid(lib) or not world then return false end
  local hit = {}
  local from, to = { X = x, Y = y, Z = z + 30 }, { X = x, Y = y, Z = z - 30 }
  if not lib:LineTraceSingle(world, from, to, 0, false, {}, 0, hit, true, BLACK, BLACK, 0) then return false end
  local h = hit.OutHit or hit
  return h.Time ~= nil and math.abs(from.Z + h.Time * (to.Z - from.Z) - z) <= ON_FLOOR
end

-- The floor under height z: the ground (0) or the bottom of a wall that stands lower, upstairs.
local function floor_below(walls, z)
  local f = 0
  for _, w in ipairs(walls) do if w.z0 > f and w.z0 <= z + ON_FLOOR then f = w.z0 end end
  return f
end
local function low(walls, z) return z < floor_below(walls, z) + FLOOR end

-- A thin placed piece that stands on a floor: { actor, x0, x1, y0, y1, z0, z1, axis = thin direction }, or nil
local function read_wall(a)
  if not alive(a) then return nil end
  local O, E = {}, {}
  a:GetActorBounds(false, O, E, false)
  local w = { actor = a, x0 = O.X - E.X, x1 = O.X + E.X, y0 = O.Y - E.Y, y1 = O.Y + E.Y, z0 = O.Z - E.Z, z1 = O.Z + E.Z }
  local dx, dy = w.x1 - w.x0, w.y1 - w.y0
  w.axis = dx <= dy and "X" or "Y"
  if not (math.min(dx, dy) <= MAX_THICK and math.max(dx, dy) >= 20 and w.z1 - w.z0 > 60) then return nil end
  if w.z0 < 10 then return w end
  -- higher up: only on a floor of its own (a wall sign hangs, it does not stand), looked for on both sides
  local cx, cy, side = O.X, O.Y, math.min(dx, dy) / 2 + 15
  for _, d in ipairs({ -side, side }) do
    local x, y = cx, cy
    if w.axis == "X" then x = cx + d else y = cy + d end
    if floor_at(x, y, w.z0) then return w end
  end
end

-- A wall shelf: its box, with z0 as the shelf height
local function read_shelf(a)
  if not alive(a) then return nil end
  local O, E = {}, {}
  a:GetActorBounds(false, O, E, false)
  return { x0 = O.X - E.X, x1 = O.X + E.X, y0 = O.Y - E.Y, y1 = O.Y + E.Y, z0 = O.Z - E.Z }
end

-- Does a shelf run up to the wall on both sides, at the same height and place?
local function between_shelves(w, shelves)
  local lo, hi, a0, a1 = "x0", "x1", "y0", "y1"
  if w.axis == "Y" then lo, hi, a0, a1 = "y0", "y1", "x0", "x1" end
  local before, after = {}, {}
  for _, s in ipairs(shelves) do
    if s[a0] < w[a1] - 2 and s[a1] > w[a0] + 2 then
      if math.abs(s[hi] - w[lo]) <= SHELF_REACH then before[#before + 1] = s end
      if math.abs(s[lo] - w[hi]) <= SHELF_REACH then after[#after + 1] = s end
    end
  end
  for _, b in ipairs(before) do
    for _, a in ipairs(after) do
      if math.abs(a.z0 - b.z0) < 5 and a[a0] < b[a1] - 2 and a[a1] > b[a0] + 2 then return true end
    end
  end
  return false
end

-- The wall that the straight line a-b passes at height z, and the place where it does
local function wall_between(walls, a, b, z)
  for _, w in ipairs(walls) do
    if z > w.z0 - 1 and z < w.z1 then
      if w.axis == "X" and near(a.Y, b.Y) and a.Y >= w.y0 and a.Y <= w.y1
         and math.min(a.X, b.X) <= w.x0 and math.max(a.X, b.X) >= w.x1 then return w, (w.x0 + w.x1) / 2, a.Y end
      if w.axis == "Y" and near(a.X, b.X) and a.X >= w.x0 and a.X <= w.x1
         and math.min(a.Y, b.Y) <= w.y0 and math.max(a.Y, b.Y) >= w.y1 then return w, a.X, (w.y0 + w.y1) / 2 end
    end
  end
end

-- Routes --------------------------------------------------------------------------------------------------------

-- Takes every "shelf, floor under a wall, same shelf height" detour out of p. Returns the new list and the count.
local function strip(p, walls)
  local n, i = 0, 1
  while i + 3 <= #p do
    local a, b = p[i], p[i + 1]
    local cut = false
    if not low(walls, a.Z) and low(walls, b.Z) and near(a.X, b.X) and near(a.Y, b.Y) then
      local j = i + 2                                   -- last corner on the floor
      while j < #p and j < i + 4 and low(walls, p[j + 1].Z) do j = j + 1 end
      local c, d = p[j], p[j + 1]
      if d and low(walls, c.Z) and near(a.Z, d.Z) and near(c.X, d.X) and near(c.Y, d.Y)
         and (near(a.X, d.X) or near(a.Y, d.Y)) and math.abs(a.X - d.X) + math.abs(a.Y - d.Y) <= MAX_GAP then
        local first, last = i, j + 1                    -- keep p[first] and p[last] as ends of the straight piece
        -- the game sometimes steps aside along the wall first and back after it: go back to the shelf line
        local P, N = p[i - 1], p[j + 2]
        if P and N and near(P.Z, a.Z) and near(N.Z, a.Z) and near(P.X - a.X, N.X - d.X) and near(P.Y - a.Y, N.Y - d.Y)
           and not same(P, a) and wall_between(walls, P, N, a.Z) then first, last = i - 1, j + 2 end
        if wall_between(walls, p[first], p[last], a.Z) then
          for _ = 1, last - first - 1 do table.remove(p, first + 1) end
          -- drop the two ends if they are no real corners
          local q = first
          if p[q + 2] and straight(p[q], p[q + 1], p[q + 2]) then table.remove(p, q + 1) end
          if p[q - 1] and p[q + 1] and straight(p[q - 1], p[q], p[q + 1]) then table.remove(p, q) end
          n, cut = n + 1, true
        end
      end
    end
    if cut then i = math.max(1, i - 2) else i = i + 1 end
  end
  return n
end

local function read_points(o, prop)
  local p, arr = {}, o[prop]
  for i = 1, arr:GetArrayNum() do
    local v = arr[i]
    p[i] = { X = v.X, Y = v.Y, Z = v.Z }
  end
  return p
end

local function str(p)
  local s = {}
  for i, v in ipairs(p) do s[i] = string.format("(%.1f,%.1f,%.1f)", v.X, v.Y, v.Z) end
  return #p .. ": " .. table.concat(s, " ")
end

-- Frames --------------------------------------------------------------------------------------------------------

local BOX_TRIS = { 0, 1, 2, 0, 2, 3, 4, 6, 5, 4, 7, 6, 8, 10, 9, 8, 11, 10, 12, 13, 14, 12, 14, 15, 16, 17, 18, 16, 18,
                   19, 20, 22, 21, 20, 23, 22 }

local function quad(m, n, a, b, c, d)
  for _, p in ipairs({ a, b, c, d }) do
    m.v[#m.v + 1] = { X = p[1], Y = p[2], Z = p[3] }
    m.n[#m.n + 1] = { X = n[1], Y = n[2], Z = n[3] }
  end
  for _, u in ipairs({ { 0, 0 }, { 1, 0 }, { 1, 1 }, { 0, 1 } }) do m.u[#m.u + 1] = { X = u[1], Y = u[2] } end
end

local function box(m, x0, x1, y0, y1, z0, z1)
  local base = #m.v
  quad(m, { 0, 0, -1 }, { x0, y0, z0 }, { x1, y0, z0 }, { x1, y1, z0 }, { x0, y1, z0 })
  quad(m, { 0, 0, 1 }, { x0, y0, z1 }, { x1, y0, z1 }, { x1, y1, z1 }, { x0, y1, z1 })
  quad(m, { 0, -1, 0 }, { x0, y0, z0 }, { x1, y0, z0 }, { x1, y0, z1 }, { x0, y0, z1 })
  quad(m, { 0, 1, 0 }, { x0, y1, z0 }, { x1, y1, z0 }, { x1, y1, z1 }, { x0, y1, z1 })
  quad(m, { -1, 0, 0 }, { x0, y0, z0 }, { x0, y1, z0 }, { x0, y1, z1 }, { x0, y0, z1 })
  quad(m, { 1, 0, 0 }, { x1, y0, z0 }, { x1, y1, z0 }, { x1, y1, z1 }, { x1, y0, z1 })
  for _, t in ipairs(BOX_TRIS) do m.t[#m.t + 1] = base + t end
end

local function new_mesh() return { v = {}, n = {}, u = {}, t = {} } end

local function set_section(c, i, m)
  c:CreateMeshSection_LinearColor(i, m.v, m.t, m.n, m.u, {}, {}, {}, {}, {}, false, false)
end

local geo
local function section_points(c, i)
  if not valid(geo) then geo = StaticFindObject("/Script/ProceduralMeshComponent.Default__KismetProceduralMeshLibrary") end
  local V, T, N, U, G = {}, {}, {}, {}, {}
  geo:GetSectionFromProceduralMesh(c, i, V, T, N, U, G)
  local p = {}
  for k = 1, #V do
    local v = V[k]
    local ok, g = pcall(function() return v:get() end)
    if ok and g then v = g end
    p[k] = { X = v.X, Y = v.Y, Z = v.Z }
  end
  return p
end

-- Openings of a frame: the black panels of section 1, four points each, one per side of the wall
local function panels(c)
  local p, list = section_points(c, 1), {}
  for i = 1, #p - 3, 4 do
    if p[i].X > 0 then
      local r = { y0 = 1e9, y1 = -1e9, z0 = 1e9, z1 = -1e9, x = p[i].X }
      for k = i, i + 3 do
        r.y0, r.y1 = math.min(r.y0, p[k].Y), math.max(r.y1, p[k].Y)
        r.z0, r.z1 = math.min(r.z0, p[k].Z), math.max(r.z1, p[k].Z)
      end
      list[#list + 1] = r
    end
  end
  return list
end

-- Small openings above each other were drawn by an earlier run of this mod: back to the game's tall one
local function as_game(list)
  local out, by = {}, {}
  for _, r in ipairs(list) do
    local key = string.format("%.1f,%.1f", r.y0, r.y1)
    local o = by[key]
    if o then o.z0, o.z1 = math.min(o.z0, r.z0), math.max(o.z1, r.z1)
    else o = { y0 = r.y0, y1 = r.y1, z0 = r.z0, z1 = r.z1, x = r.x }; by[key] = o; out[#out + 1] = o end
  end
  for _, o in ipairs(out) do o.z0 = math.min(o.z0, 0.05) end
  return out
end

local function sig(list)
  local s = {}
  for i, r in ipairs(list) do s[i] = string.format("%.1f,%.1f,%.1f,%.1f", r.y0, r.y1, r.z0, r.z1) end
  return table.concat(s, ";")
end

-- The wall's frame component: a child of its mesh with two sections
local function frame_of(w)
  if not valid(w.actor) then return nil end
  local root = w.actor.RootComponent
  local found
  local function walk(c, depth)
    if found or depth > 3 or not valid(c) then return end
    if name(c):find("^ProceduralMeshComponent") and c:GetNumSections() == 2 then found = c; return end
    local kids = c.AttachChildren
    for i = 1, kids:GetArrayNum() do walk(kids[i], depth + 1) end
  end
  walk(root, 0)
  return found
end

-- crossings: { along = place along the wall (frame axis), h = corner height over the frame's origin, r = radius }
-- top = highest opening that still fits in the wall
local function wanted(game, crossings, top)
  local out, tall = {}, false
  for _, g in ipairs(game) do
    local levels, order = {}, {}
    if g.z1 > FLOOR then
      for _, x in ipairs(crossings) do
        if x.along > g.y0 - 12 and x.along < g.y1 + 12 and x.h + 2 * x.r < g.z1 + 4 then
          local key = math.floor(x.h + 0.5)
          local l = levels[key]
          if not l then l = { h = x.h, r = 0, n = 0, width = -BUNDLE_GAP }; levels[key] = l; order[#order + 1] = l end
          l.r, l.n, l.width = math.max(l.r, x.r), l.n + 1, l.width + 2 * x.r + BUNDLE_GAP
        end
      end
    end
    if #order == 0 then out[#out + 1] = g
    else
      tall = true
      table.sort(order, function(a, b) return a.h < b.h end)
      for i, l in ipairs(order) do
        local rows = math.min(MAX_ROWS, l.n, math.max(1, math.ceil(l.width / LANE)))
        local o = { y0 = g.y0, y1 = g.y1, z0 = l.h < 5 and 0.05 or l.h - PAD, z1 = l.h + 2 * l.r * rows + PAD }
        local above = order[i + 1]
        o.z1 = math.min(o.z1, above and above.h - PAD - 3.5 or top)
        out[#out + 1] = o
      end
    end
  end
  return out, tall
end

local function build(c, openings, dims)
  local rims, black = new_mesh(), new_mesh()
  local W = dims.rim
  for _, o in ipairs(openings) do
    local floor = o.z0 < 1
    local zb = floor and 0 or o.z0 - W
    for _, s in ipairs({ { dims.x0, dims.x1 }, { -dims.x1, -dims.x0 } }) do
      box(rims, s[1], s[2], o.y0 - W, o.y0, zb, o.z1 + W)
      box(rims, s[1], s[2], o.y1, o.y1 + W, zb, o.z1 + W)
      box(rims, s[1], s[2], o.y0, o.y1, o.z1, o.z1 + W)
      if not floor then box(rims, s[1], s[2], o.y0, o.y1, zb, o.z0) end
    end
    local x, b = dims.px, #black.v
    quad(black, { 1, 0, 0 }, { x, o.y0, o.z0 }, { x, o.y1, o.z0 }, { x, o.y1, o.z1 }, { x, o.y0, o.z1 })
    quad(black, { -1, 0, 0 }, { -x, o.y0, o.z0 }, { -x, o.y1, o.z0 }, { -x, o.y1, o.z1 }, { -x, o.y0, o.z1 })
    for _, t in ipairs({ 0, 2, 1, 0, 3, 2, 4, 5, 6, 4, 6, 7 }) do black.t[#black.t + 1] = b + t end
  end
  set_section(c, 0, rims)
  set_section(c, 1, black)
end

-- The worker ----------------------------------------------------------------------------------------------------

-- opt: log(fmt, ...), detail(fmt, ...) or nil, dry = only report, authority() -> may this PC change routes
-- A pass goes: walls (every few seconds), cables, frames. tick() does one small part, so the game never waits long.
-- No coroutines: UE4SS refuses its functions inside them.
function M.new(opt)
  local S = { fixes = {}, frames = {}, cables = {}, walls = {}, walls_at = -1e9, walls_sig = "", openable = {},
              fixed = 0, drawn = 0, passes = 0 }
  local detail = opt.detail or function() end
  local phase, list, at, pass                           -- what tick() is doing now
  local opened = {}                                     -- walls that are open for the planner right now

  -- The game plans an edit inside one call. close_walls runs right after it, in the same frame, so nobody can walk
  -- through. tick() closes them too, in case the second hook never came.
  function S.open_walls()
    S.close_walls()
    for _, a in ipairs(S.openable) do
      local m = valid(a) and a.ArtMesh
      if m and valid(m) then
        local was = m:GetCollisionResponseToChannel(PAWN)
        if was ~= IGNORE then
          opened[#opened + 1] = { m, was }
          m:SetCollisionResponseToChannel(PAWN, IGNORE)
        end
      end
    end
    return #opened
  end

  function S.close_walls()
    local list_now = opened
    opened = {}
    for _, o in ipairs(list_now) do
      if valid(o[1]) then o[1]:SetCollisionResponseToChannel(PAWN, o[2]) end
    end
  end

  -- For a new world: forget every object of the old one
  function S.reset()
    S.close_walls()
    S.fixes, S.frames, S.cables, S.walls, S.walls_at, S.walls_sig, S.openable = {}, {}, {}, {}, -1e9, "", {}
    phase = nil
  end

  local function may_fix(key, now)
    local t = S.fixes[key] or {}
    S.fixes[key] = t
    while t[1] and now - t[1] > 60 do table.remove(t, 1) end
    if #t >= MAX_FIXES then
      if not t.told then t.told = true; opt.log("%s: the game keeps changing this cable, waiting a minute", key) end
      return false
    end
    t.told = nil
    t[#t + 1] = now
    return true
  end

  local function unchanged(p, q)
    if #p ~= #q then return false end
    for i, v in ipairs(p) do
      local w = q[i]
      if v.X ~= w.X or v.Y ~= w.Y or v.Z ~= w.Z then return false end
    end
    return true
  end

  local function add_crossing(x)
    local c = pass.cross[x.wall]
    if not c then c = { high = false }; pass.cross[x.wall] = c end
    c[#c + 1] = x
    if not low(S.walls, x.z) then c.high = true end
  end

  -- One cable: straighten it if needed, and note where it passes walls. Known cables are only looked at again if
  -- they or the walls changed.
  local function do_cable(o, l)
    local p = read_points(o, l.prop)
    if #p == 0 then return end
    local key = name(o) .. "." .. l.prop
    local known = S.cables[key]
    pass.seen[key] = true
    if known and unchanged(p, known.points) then
      for _, x in ipairs(known.cross) do add_crossing(x) end
      return
    end
    local blocked, high = false, false
    for _, v in ipairs(p) do if not low(S.walls, v.Z) then high = true; break end end
    if high and pass.lead then
      local before = str(p)
      local n = strip(p, S.walls)
      if n > 0 then
        if opt.dry then detail("DRY %s: %d\n    was %s\n    new %s", key, n, before, str(p))
        elseif may_fix(key, os.time()) then
          o[l.prop] = p
          o[l.rep](o)
          p = read_points(o, l.prop)
          S.fixed = S.fixed + n
          detail("fixed %s: %d\n    was %s\n    new %s", key, n, before, str(p))
        else p, blocked = read_points(o, l.prop), true end
      end
    end
    local r = RADIUS[l.kind or tonumber(o.Kind) or 0] or 2
    local mine = {}
    for i = 1, #p - 1 do
      local a, b = p[i], p[i + 1]
      if near(a.Z, b.Z) and (near(a.X, b.X) or near(a.Y, b.Y)) then
        for _, w in ipairs(S.walls) do
          local hit, x, y = wall_between({ w }, a, b, a.Z)
          if hit then
            mine[#mine + 1] = { wall = w, x = x, y = y, z = a.Z, r = r }
            add_crossing(mine[#mine])
          end
        end
      end
    end
    if not blocked then S.cables[key] = { points = p, cross = mine } end
  end

  -- One wall with a cable at shelf height: give its frame small openings
  local function do_frame(w, crossings)
    local c = frame_of(w)
    if not c then return end
    local L, yaw = c:K2_GetComponentLocation(), math.rad(c:K2_GetComponentRotation().Yaw)
    local lx, ly, lz = L.X, L.Y, L.Z
    for _, x in ipairs(crossings) do
      x.along = (x.x - lx) * -math.sin(yaw) + (x.y - ly) * math.cos(yaw)
      x.h = x.z - lz
    end
    local key = name(c)
    local cur = panels(c)
    if #cur == 0 then return end
    local f = S.frames[key]
    if not f or sig(cur) ~= f.sig then                  -- new, or drawn again by the game
      f = { game = as_game(cur) }
      S.frames[key] = f
    end
    local want, tall = wanted(f.game, crossings, w.z1 - lz - 2)
    if not tall or sig(want) == f.sig then return end
    if not f.dims then
      local x0, x1, top, zi = 1e9, 0, 0, 0
      for _, q in ipairs(section_points(c, 0)) do
        if q.X > 0 then x0, x1 = math.min(x0, q.X), math.max(x1, q.X) end
        top = math.max(top, q.Z)
      end
      for _, r in ipairs(cur) do zi = math.max(zi, r.z1) end
      f.dims = { x0 = x0, x1 = x1, px = cur[1].x, rim = top - zi }
    end
    detail("%sframe %s\n    game %s\n    want %s", opt.dry and "DRY " or "", key, sig(f.game), sig(want))
    if opt.dry then return end
    build(c, want, f.dims)
    f.sig = sig(panels(c))
    S.drawn = S.drawn + 1
  end

  local function start_cables()
    phase, at, list = "cables", 0, {}
    pass = { seen = {}, cross = {}, lead = opt.authority() }
    for _, o in pairs(FindAllOf("DCTDistributor") or {}) do list[#list + 1] = { o, DIST } end
    for _, o in pairs(FindAllOf("DCTServerRack") or {}) do list[#list + 1] = { o, RACK } end
  end

  local function part()
    if not phase then
      if os.time() - S.walls_at >= 5 then
        S.walls_at = os.time()
        phase, at, list, pass = "walls", 0, {}, { walls = {}, sig = {}, shelves = {} }
        for _, a in pairs(FindAllOf("DCTDecorActor") or {}) do list[#list + 1] = { a } end
        for _, a in pairs(FindAllOf("DCTWallShelf") or {}) do list[#list + 1] = { a, true } end
      else start_cables() end
    elseif phase == "walls" then
      for _ = 1, 15 do
        at = at + 1
        if at > #list then
          local s = table.concat(pass.sig, ";")
          if s ~= S.walls_sig then S.walls, S.walls_sig, S.cables = pass.walls, s, {} end
          S.openable = {}
          for _, w in ipairs(pass.walls) do
            if between_shelves(w, pass.shelves) then S.openable[#S.openable + 1] = w.actor end
          end
          start_cables()
          return
        end
        local a, is_shelf = list[at][1], list[at][2]
        local w = not is_shelf and read_wall(a)
        if is_shelf then pass.shelves[#pass.shelves + 1] = read_shelf(a)
        elseif w then
          pass.walls[#pass.walls + 1] = w
          pass.sig[#pass.sig + 1] = string.format("%s,%.0f,%.0f,%.0f,%.0f,%.0f", name(w.actor), w.x0, w.x1, w.y0, w.y1, w.z1)
        end
      end
    elseif phase == "cables" then
      for _ = 1, 10 do
        at = at + 1
        if at > #list then
          for key in pairs(S.cables) do if not pass.seen[key] then S.cables[key] = nil end end
          phase, at, list = "frames", 0, {}
          for w, x in pairs(pass.cross) do if x.high then list[#list + 1] = { w, x } end end
          return
        end
        local o = list[at][1]
        if alive(o) then
          for _, l in ipairs(list[at][2]) do if alive(o[l.src]) then do_cable(o, l) end end
        end
      end
    else
      at = at + 1
      if at > #list then phase, S.passes = nil, S.passes + 1; return end
      do_frame(list[at][1], list[at][2])
    end
  end

  -- Errors go to the log once, then it tries again after a few seconds
  function S.tick()
    if #opened > 0 then S.close_walls() end
    if S.wait then
      if os.time() < S.wait then return end
      S.wait = nil
    end
    local ok, err = pcall(part)
    if ok then return end
    phase, S.wait = nil, os.time() + 5
    err = tostring(err)
    if err ~= S.err then S.err = err; opt.log("error: %s", err) end
  end

  -- A whole pass at once
  function S.pass()
    local n, t = S.passes, 0
    repeat S.tick(); t = t + 1 until S.passes > n or S.wait or t > 2000
  end
  return S
end

-- Once per game start. worker() returns the running worker or nil.
-- The edit runs on the host, also for guests, so only the host opens walls.
function M.hook_edits(DCT, worker, detail)
  DCT.hook("/Script/AITycoon.DCTPlayerController:ServerEditCable", function(_, _, _, _, op)
    local S = worker()
    if not S or not DCT.has_authority() or tonumber(op:get()) == 9 then return end     -- 9 = shelf off
    local n = S.open_walls()
    if detail then detail("edit op %s: %d walls open for the planner", tostring(op:get()), n) end
  end, function()
    local S = worker()
    if S then S.close_walls() end
  end)
end

return M
