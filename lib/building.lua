-- The EnergyPlus model of a building: from the plain tables lib/model.lua
-- reads (or a test builds) to a list of IDF objects, with the warnings the
-- user should see. Pure functions: no session needed.
local geom = require("lib.geom")
local idf = require("lib.idf")
local materials = require("lib.materials")

local building = {}

building.VERSION = "26.2"
-- Distance tolerance when matching room edges with walls and with each other (m).
building.TOL = 0.05
-- Shortest wall piece (m).
building.MIN_PIECE = 0.01
-- Two directions closer than this are parallel (degrees).
building.ANGLE = 2
-- Longest zone name, leaving room for the suffixes of surfaces and nodes.
building.ZONE_NAME_MAX = 70

-- The settings and their defaults (plugin.toml holds the same).
building.DEFAULT_SETTINGS = {
  occupancy_density = 25, lighting_power = 5, equipment_power = 4, infiltration_ach = 0.5,
  heating_setpoint = 20, cooling_setpoint = 25, window_u = 5.8, window_shgc = 0.82, terrain = "Suburbs",
}

-- Default constructions: { kind, thickness }, listed as ConstructCraft lists
-- a type's layers: walls exterior first, floors and roofs top first.
local DEFAULT_LAYERS = {
  wall = { { "mortar", 0.02 }, { "masonry", 0.11 }, { "mortar", 0.02 } },
  floor = { { "mortar", 0.03 }, { "concrete", 0.12 } },
  roof = { { "ceramic", 0.02 }, { "concrete", 0.10 }, { "mortar", 0.02 } },
  door = { { "wood", 0.035 } },
}

local function round(x, step) return math.floor(x / step + 0.5) * step end

-- Problems with the settings (texts); an export refuses to run with any.
function building.check_settings(s)
  local problems = {}
  for key, default in pairs(building.DEFAULT_SETTINGS) do
    local v = s[key]
    if type(default) == "number" and (type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge) then
      problems[#problems + 1] = "the setting " .. key .. " is not a number"
    end
  end
  if #problems > 0 then return problems end
  if s.heating_setpoint >= s.cooling_setpoint then
    problems[#problems + 1] = string.format(
      "the heating setpoint (%g °C) must be below the cooling setpoint (%g °C)", s.heating_setpoint, s.cooling_setpoint)
  end
  if s.window_u <= 0 or s.window_u > 7 then
    problems[#problems + 1] = "the window U-factor must be above 0 and at most 7 W/m²K"
  end
  if s.window_shgc <= 0 or s.window_shgc >= 1 then
    problems[#problems + 1] = "the window SHGC must be between 0 and 1"
  end
  if s.occupancy_density <= 0 then problems[#problems + 1] = "the occupancy density must be positive" end
  for _, key in ipairs({ "lighting_power", "equipment_power", "infiltration_ach" }) do
    if s[key] < 0 then problems[#problems + 1] = "the setting " .. key .. " must not be negative" end
  end
  local terrains = { Country = true, Suburbs = true, City = true }
  if not terrains[s.terrain] then problems[#problems + 1] = "the terrain must be Country, Suburbs or City" end
  return problems
end

-- The settings with defaults for what `s` leaves out.
function building.settings(s)
  local out = {}
  for k, v in pairs(building.DEFAULT_SETTINGS) do out[k] = v end
  for k, v in pairs(s or {}) do out[k] = v end
  return out
end

-- A straight or arc wall, prepared for matching: its centerline.
local function prepare_wall(w)
  local s, e = w.start, w["end"]
  if not s or not e or w.spline then return nil end
  local T = w.thickness or 0
  if T <= 0 then
    T = 0
    for _, l in ipairs(w.layers or {}) do T = T + (l.thickness or 0) end
  end
  -- Where the drawn line runs: from the centerline towards the exterior (left) face.
  local half = T / 2
  local core0, core1
  local acc = 0
  for _, l in ipairs(w.layers or {}) do
    if l["function"] == "Structure" then
      core0 = core0 or acc
      core1 = acc + l.thickness
    end
    acc = acc + (l.thickness or 0)
  end
  core0, core1 = core0 or 0, core1 or T
  local offsets = {
    Centerline = 0, FinishExterior = half, FinishInterior = -half,
    CoreExterior = half - core0, CoreInterior = half - core1, CoreCenter = half - (core0 + core1) / 2,
  }
  local off = offsets[w.location_line] or 0
  local chord = geom.sub(e, s)
  local length = geom.len(chord)
  if length < geom.EPS then return nil end
  local d = { chord[1] / length, chord[2] / length }
  local out = { wall = w, thickness = T, location_dir = d, location_start = s }
  local bulge = w.bulge or 0
  if math.abs(bulge) < 1e-9 then
    local shift = geom.scale(geom.left(d), -off)
    out.kind = "line"
    out.s, out.e = geom.add(s, shift), geom.add(e, shift)
    out.d, out.length = d, length
  else
    local sweep = 4 * math.atan(bulge)
    local h = (length / 2) / math.tan(sweep / 2)
    local mid = geom.scale(geom.add(s, e), 0.5)
    out.kind = "arc"
    out.center = geom.add(mid, geom.scale(geom.left(d), h))
    local R = math.abs(length / (2 * math.sin(sweep / 2)))
    out.sweep = sweep
    out.radius = R + (sweep > 0 and off or -off)
    out.start_angle = math.atan(s[2] - out.center[2], s[1] - out.center[1])
  end
  return out
end

-- Whether an arc wall's sweep holds the direction of point p from its center.
local function arc_holds(pw, p)
  local a = math.atan(p[2] - pw.center[2], p[1] - pw.center[1]) - pw.start_angle
  local sweep = pw.sweep
  if sweep < 0 then a, sweep = -a, -sweep end
  a = a % (2 * math.pi)
  local slack = 0.05
  return a <= sweep + slack or a >= 2 * math.pi - slack
end

-- The walls along a room edge: { pw, t0, t1, room_left } where room_left says
-- the room lies on the wall's left (its exterior face, the first layer).
local function walls_along(edge, pws)
  local out = {}
  local tol = building.TOL
  for _, pw in ipairs(pws) do
    if pw.kind == "line" then
      local par = geom.parallel(edge.d, pw.d, building.ANGLE)
      if par then
        local dist = geom.dot(geom.sub(pw.s, edge.a), edge.normal)
        if math.abs(dist - pw.thickness / 2) <= tol then
          local t0, t1 = geom.overlap(edge, pw.s, pw.e, building.MIN_PIECE)
          if t0 then
            local inside = geom.sub(geom.at(edge.a, edge.d, (t0 + t1) / 2), geom.scale(edge.normal, 0.01))
            local room_left = geom.cross(pw.d, geom.sub(inside, pw.s)) > 0
            out[#out + 1] = { pw = pw, t0 = t0, t1 = t1, room_left = room_left }
          end
        end
      end
    elseif pw.kind == "arc" then
      local mid = geom.at(edge.a, edge.d, edge.length / 2)
      local r = geom.dist(mid, pw.center)
      if math.abs(math.abs(r - pw.radius) - pw.thickness / 2) <= tol and arc_holds(pw, mid) then
        -- The edge must run along the arc: its direction is square to the radius.
        local radial = geom.normalize(geom.sub(mid, pw.center))
        if radial and math.abs(geom.dot(radial, edge.d)) < math.sin(math.rad(15)) then
          -- The room lies on the arc's left when it is inside a counter-clockwise arc.
          local room_left = (pw.sweep > 0) == (r < pw.radius)
          out[#out + 1] = { pw = pw, t0 = 0, t1 = edge.length, room_left = room_left }
        end
      end
    end
  end
  return out
end

function building.build(m, settings_in)
  local settings = building.settings(settings_in)
  local warnings = {}
  local function warn(code, severity, message, elements)
    warnings[#warnings + 1] = { code = code, severity = severity, message = message, elements = elements or {} }
  end
  local warned = {}
  -- One warning per key (a warning about a wall is given once, not per surface).
  local function warn_once(key, ...)
    if warned[key] then return end
    warned[key] = true
    warn(...)
  end
  local names = idf.names()
  local WINDOW_GLAZING = names.unique("Window Glazing")
  local WINDOW = names.unique("Window")

  -- Levels by elevation.
  local levels, level_by_id = {}, {}
  for _, l in ipairs(m.levels or {}) do
    local copy = { id = l.id, name = l.name, elevation = l.elevation or 0 }
    levels[#levels + 1] = copy
    level_by_id[l.id] = copy
  end
  table.sort(levels, function(a, b) return a.elevation < b.elevation end)
  for i, l in ipairs(levels) do l.index = i end
  local function elevation(level_id)
    local l = level_by_id[level_id]
    return l and l.elevation or 0
  end

  ---------------------------------------------------------------------------
  -- Materials and constructions
  ---------------------------------------------------------------------------
  local mat_objects, mat_by_key = {}, {}
  local cons_objects, cons_by_sig = {}, {}
  local resolved = {}
  local defaulted_by_material = {}
  local material_users = {}

  -- The thermal properties of a material, noting which element uses it.
  local function resolve(name, element_id)
    if element_id then
      material_users[name] = material_users[name] or {}
      material_users[name][element_id] = true
    end
    if resolved[name] then return resolved[name] end
    local info = (m.materials or {})[name] or { name = name }
    local r = materials.resolve(info)
    resolved[name] = r
    if #r.defaulted > 0 and not r.air then defaulted_by_material[name] = r end
    return r
  end

  -- The IDF name of a material layer (made on first use).
  local function material_layer(r, thickness, outer)
    local key
    if r.air then
      key = (outer and "nomass|" or "airgap|") .. r.name
    else
      key = "mat|" .. r.name .. "|" .. string.format("%.4f", thickness)
    end
    if mat_by_key[key] then return mat_by_key[key] end
    local name
    if r.air then
      name = names.unique((r.name ~= "" and r.name or "Air") .. (outer and " (no mass)" or " (air gap)"))
      if outer then
        mat_objects[#mat_objects + 1] = idf.object("Material:NoMass", {
          { name, "Name" }, { "MediumRough", "Roughness" },
          { materials.AIR_GAP_RESISTANCE, "Thermal Resistance {m2-K/W}" },
        })
      else
        mat_objects[#mat_objects + 1] = idf.object("Material:AirGap", {
          { name, "Name" }, { materials.AIR_GAP_RESISTANCE, "Thermal Resistance {m2-K/W}" },
        })
      end
    else
      local mm = round(thickness * 1000, 0.1)
      local label = (mm == math.floor(mm)) and string.format("%d", math.floor(mm)) or string.format("%.1f", mm)
      name = names.unique((r.name ~= "" and r.name or "Material") .. " " .. label .. "mm")
      mat_objects[#mat_objects + 1] = idf.object("Material", {
        { name, "Name" }, { r.roughness, "Roughness" }, { thickness, "Thickness {m}" },
        { r.k, "Conductivity {W/m-K}" }, { r.rho, "Density {kg/m3}" }, { r.c, "Specific Heat {J/kg-K}" },
        { 0.9, "Thermal Absorptance" }, { 0.7, "Solar Absorptance" }, { 0.7, "Visible Absorptance" },
      })
    end
    mat_by_key[key] = name
    return name
  end

  -- A construction from layers { r = resolved material, thickness } listed
  -- outside first; the same layers give the same construction.
  local function construction(layers, base)
    local refs = {}
    for i, l in ipairs(layers) do
      refs[i] = material_layer(l.r, l.thickness, i == 1 or i == #layers)
    end
    local sig = table.concat(refs, "\n")
    if cons_by_sig[sig] then return cons_by_sig[sig] end
    local name = names.unique(base)
    local fields = { { name, "Name" } }
    for i, ref in ipairs(refs) do
      fields[#fields + 1] = { ref, i == 1 and "Outside Layer" or ("Layer " .. i) }
    end
    cons_objects[#cons_objects + 1] = idf.object("Construction", fields)
    cons_by_sig[sig] = name
    return name
  end

  local function default_layers(kind)
    local out = {}
    for i, spec in ipairs(DEFAULT_LAYERS[kind]) do
      local d = materials.DEFAULTS[spec[1]]
      out[i] = {
        r = { name = "Default " .. spec[1], kind = spec[1], k = d.k, rho = d.rho, c = d.c, roughness = d.roughness, defaulted = {} },
        thickness = spec[2],
      }
    end
    return out
  end

  local default_names = {
    wall = "Default wall", floor = "Default floor", roof = "Default roof", door = "Default door",
  }
  -- A construction for a type's layers (top or exterior first), outside
  -- first when `reverse` is false; nil when the type has no layers.
  -- `element_id` is the element it is made for (for the warnings).
  local function type_construction(type_name, layer_list, reverse, element_id)
    if not layer_list or #layer_list == 0 then return nil end
    local layers = {}
    for _, l in ipairs(layer_list) do
      if (l.thickness or 0) > 0 then
        layers[#layers + 1] = { r = resolve(l.material, element_id), thickness = l.thickness }
      end
    end
    if #layers == 0 then return nil end
    if reverse then
      -- Layers that read the same both ways keep the type's own name.
      local same = true
      for i = 1, #layers do
        local a, b = layers[i], layers[#layers + 1 - i]
        if a.r ~= b.r or math.abs(a.thickness - b.thickness) > 1e-9 then same = false end
      end
      if same then reverse = false else layers = geom.reversed(layers) end
    end
    return construction(layers, reverse and (type_name .. " (reversed)") or type_name)
  end
  local function default_construction(kind, reverse)
    local layers = default_layers(kind)
    if reverse then layers = geom.reversed(layers) end
    local name = default_names[kind]
    -- A floor's outside is below it (its layers reversed); seen from below, as a ceiling, it is above.
    if kind == "floor" then name = reverse and "Default floor" or "Default floor (ceiling side)"
    elseif reverse then name = name .. " (reversed)" end
    return construction(layers, name)
  end

  -- The reversed twin of a construction made here.
  local function reversed_construction(name)
    for sig, n in pairs(cons_by_sig) do
      if n == name then
        local refs = {}
        for ref in (sig .. "\n"):gmatch("(.-)\n") do refs[#refs + 1] = ref end
        local rev = geom.reversed(refs)
        local rsig = table.concat(rev, "\n")
        if cons_by_sig[rsig] then return cons_by_sig[rsig] end
        local rname = names.unique(name .. " (reversed)")
        local fields = { { rname, "Name" } }
        for i, ref in ipairs(rev) do fields[#fields + 1] = { ref, i == 1 and "Outside Layer" or ("Layer " .. i) } end
        cons_objects[#cons_objects + 1] = idf.object("Construction", fields)
        cons_by_sig[rsig] = rname
        return rname
      end
    end
    return name
  end

  ---------------------------------------------------------------------------
  -- Rooms → zones
  ---------------------------------------------------------------------------
  local rooms = {}
  for _, room in ipairs(m.rooms or {}) do
    local ok = true
    if type(room.height) ~= "number" or room.height <= 0 then
      warn("room_no_height", "warning", "the room has no height; it is left out", { room.id })
      ok = false
    end
    local poly
    if ok then
      if type(room.boundary) ~= "table" or #room.boundary < 3 then
        warn("room_no_boundary", "warning", "the room is not enclosed (no boundary); it is left out", { room.id })
        ok = false
      else
        poly = geom.clean(geom.ccw(room.boundary))
        if #poly < 3 or geom.area(poly) < 0.01 then
          warn("room_no_boundary", "warning", "the room's boundary has no area; it is left out", { room.id })
          ok = false
        end
      end
    end
    if ok then
      local z0 = elevation(room.level)
      local base = room.number ~= "" and (room.number .. " " .. room.name) or room.name
      if base:match("^%s*$") then base = "Room " .. room.id end
      local r = {
        id = room.id, level = room.level, poly = poly, z0 = z0, z1 = z0 + room.height,
        area = geom.area(poly), model_area = room.area,
        name = names.unique(base, building.ZONE_NAME_MAX),
        point = geom.interior_point(poly),
      }
      r.edges = geom.edges(poly)
      rooms[#rooms + 1] = r
    end
  end
  if #rooms == 0 and #(m.rooms or {}) == 0 then
    warn("no_rooms", "warning", "the project has no rooms: place rooms to make thermal zones", {})
  end
  local function rooms_on(level_id)
    local out = {}
    for _, r in ipairs(rooms) do if r.level == level_id then out[#out + 1] = r end end
    return out
  end

  -- Rooms overlapping on a level.
  for i = 1, #rooms do
    for j = i + 1, #rooms do
      local a, b = rooms[i], rooms[j]
      if a.level == b.level and geom.polygons_overlap(a.poly, b.poly) then
        warn("rooms_overlap", "warning", "the rooms overlap: their zones would count the same space twice", { a.id, b.id })
      end
    end
  end

  ---------------------------------------------------------------------------
  -- Walls
  ---------------------------------------------------------------------------
  local pws_by_level, pw_by_id = {}, {}
  for _, w in ipairs(m.walls or {}) do
    local pw = prepare_wall(w)
    if pw then
      pws_by_level[w.level] = pws_by_level[w.level] or {}
      table.insert(pws_by_level[w.level], pw)
      pw_by_id[w.id] = pw
    end
  end

  -- How far a wall junction reaches along a room's face: the thickest wall
  -- of the level, and the tolerance.
  local junction_by_level = {}
  local function junction_length(level_id)
    if not junction_by_level[level_id] then
      local t = 0
      for _, pw in ipairs(pws_by_level[level_id] or {}) do t = math.max(t, pw.thickness) end
      junction_by_level[level_id] = t + building.TOL
    end
    return junction_by_level[level_id]
  end

  -- Each edge: the walls along it and the cuts they make.
  for _, r in ipairs(rooms) do
    for _, e in ipairs(r.edges) do
      e.room = r
      e.walls = walls_along(e, pws_by_level[r.level] or {})
      e.facing = {}
      e.own_cuts = {}
      for _, wa in ipairs(e.walls) do
        e.own_cuts[#e.own_cuts + 1] = wa.t0
        e.own_cuts[#e.own_cuts + 1] = wa.t1
      end
    end
  end

  -- Edges of rooms on a level facing each other across a wall (or a line).
  local function max_thickness(e)
    local t = 0
    for _, wa in ipairs(e.walls) do t = math.max(t, wa.pw.thickness) end
    return t
  end
  for i = 1, #rooms do
    for j = i + 1, #rooms do
      local A, B = rooms[i], rooms[j]
      if A.level == B.level then
        for _, ea in ipairs(A.edges) do
          for _, eb in ipairs(B.edges) do
            local par, cos = geom.parallel(ea.d, eb.d, building.ANGLE)
            if par and cos < 0 then
              local dist = geom.dot(geom.sub(eb.a, ea.a), ea.normal)
              local gap = math.max(max_thickness(ea), max_thickness(eb)) + building.TOL
              if dist >= -building.TOL and dist <= gap then
                local t0, t1 = geom.overlap(ea, eb.a, eb.b, building.MIN_PIECE)
                if t0 then
                  local p0, p1 = geom.at(ea.a, ea.d, t0), geom.at(ea.a, ea.d, t1)
                  local u0, u1 = geom.param(p0, eb.a, eb.d), geom.param(p1, eb.a, eb.d)
                  if u0 > u1 then u0, u1 = u1, u0 end
                  table.insert(ea.facing, { edge = eb, t0 = t0, t1 = t1 })
                  table.insert(eb.facing, { edge = ea, t0 = math.max(u0, 0), t1 = math.min(u1, eb.length) })
                  for _, c in ipairs({ t0, t1 }) do ea.own_cuts[#ea.own_cuts + 1] = c end
                  for _, c in ipairs({ u0, u1 }) do eb.own_cuts[#eb.own_cuts + 1] = c end
                end
              end
            end
          end
        end
      end
    end
  end

  ---------------------------------------------------------------------------
  -- Wall surfaces
  ---------------------------------------------------------------------------
  local surfaces = {}     -- BuildingSurface:Detailed, in order
  local pieces = {}       -- the wall pieces, for openings and interzone pairs
  local no_wall_rooms = {}
  local outdoor_interior = {}

  local function add_surface(s) surfaces[#surfaces + 1] = s; return s end

  -- The wall along most of an edge (nil when none).
  local function main_wall(e)
    local best, best_len
    for _, wa in ipairs(e.walls) do
      if not best_len or wa.t1 - wa.t0 > best_len then best, best_len = wa, wa.t1 - wa.t0 end
    end
    return best
  end

  for _, r in ipairs(rooms) do
    local wall_count = 0
    local function wall_name()
      wall_count = wall_count + 1
      return names.unique(r.name .. " Wall " .. wall_count)
    end
    local junction = junction_length(r.level)
    for ei, e in ipairs(r.edges) do
      -- Cuts: this edge's own, and those of the edges it faces inside the shared span.
      local cuts = {}
      for _, c in ipairs(e.own_cuts) do cuts[#cuts + 1] = c end
      for _, f in ipairs(e.facing) do
        for _, c in ipairs(f.edge.own_cuts) do
          local p = geom.at(f.edge.a, f.edge.d, c)
          local t = geom.param(p, e.a, e.d)
          if t > f.t0 + building.MIN_PIECE / 2 and t < f.t1 - building.MIN_PIECE / 2 then cuts[#cuts + 1] = t end
        end
      end
      -- Each span: the room it faces and the wall along it.
      local spans = {}
      for _, span in ipairs(geom.split(0, e.length, cuts, building.MIN_PIECE)) do
        local s0, s1 = span[1], span[2]
        local mid = (s0 + s1) / 2
        local facing
        for _, f in ipairs(e.facing) do
          if mid > f.t0 and mid < f.t1 then facing = f; break end
        end
        local best, best_len
        for _, wa in ipairs(e.walls) do
          local o = math.min(s1, wa.t1) - math.max(s0, wa.t0)
          if o > building.MIN_PIECE / 2 and (not best_len or o > best_len) then best, best_len = wa, o end
        end
        spans[#spans + 1] = { s0 = s0, s1 = s1, facing = facing, best = best }
      end
      -- Wall junctions: where walls meet, a room's face runs on past the end
      -- of a wall's line for about a wall's thickness. A short span without a
      -- wall takes its neighbour's; a short run of spans that face no room
      -- next to spans that do lies against the junction's solid core, so it
      -- is adiabatic rather than outside. So is a short edge with no wall
      -- along it and no room across (a notch of the boundary where walls of
      -- different thicknesses meet); it takes the wall of an edge beside it.
      if e.length <= junction and #e.walls == 0 and #e.facing == 0 then
        local n = #r.edges
        local near = main_wall(r.edges[(ei - 2) % n + 1]) or main_wall(r.edges[ei % n + 1])
        for _, sp in ipairs(spans) do
          sp.junction = true
          if near then
            -- The neighbour's wall, with the room on the same side of it.
            sp.best = { pw = near.pw, room_left = near.room_left, t0 = 0, t1 = e.length }
          end
        end
      end
      for i, sp in ipairs(spans) do
        if not sp.best and sp.s1 - sp.s0 <= junction then
          local prev, nxt = spans[i - 1], spans[i + 1]
          sp.best = (prev and prev.best) or (nxt and nxt.best)
        end
      end
      local i = 1
      while i <= #spans do
        if spans[i].facing then
          i = i + 1
        else
          local j = i
          while j + 1 <= #spans and not spans[j + 1].facing do j = j + 1 end
          local run = spans[j].s1 - spans[i].s0
          local touches = (spans[i - 1] and spans[i - 1].facing) or (spans[j + 1] and spans[j + 1].facing)
          if touches and run <= junction then
            for k = i, j do spans[k].junction = true end
          end
          i = j + 1
        end
      end
      for _, sp in ipairs(spans) do
        local s0, s1, facing, best = sp.s0, sp.s1, sp.facing, sp.best
        local cons
        if best then
          local w = best.pw.wall
          if w.curtain then
            warn_once("curtain|" .. w.id, "curtain_wall", "warning",
              "a curtain wall bounds a room: it is exported as the default opaque wall", { w.id })
          else
            cons = type_construction(w.type_name, w.layers, best.room_left, w.id)
            if not cons then
              warn_once("layers|" .. w.id, "wall_no_layers", "warning",
                "the wall's type has no layers: the default wall construction is used", { w.id })
            end
          end
        elseif not sp.junction then
          no_wall_rooms[r.id] = (no_wall_rooms[r.id] or 0) + 1
        end
        cons = cons or default_construction("wall", false)
        local a, b = geom.at(e.a, e.d, s0), geom.at(e.a, e.d, s1)
        local function piece(z0, z1, condition, other)
          local s = add_surface({
            name = wall_name(), type = "Wall", construction = cons, zone = r, condition = condition,
            vertices = geom.wall_vertices(a, b, z0, z1),
          })
          local p = {
            surface = s, room = r, edge = e, s0 = s0, s1 = s1, a = a, b = b, z0 = z0, z1 = z1,
            wall = best and best.pw or nil, facing = other, condition = condition,
          }
          s.piece = p
          pieces[#pieces + 1] = p
          return p
        end
        if facing then
          local other = facing.edge.room
          local z0, z1 = math.max(r.z0, other.z0), math.min(r.z1, other.z1)
          if z1 - z0 >= building.MIN_PIECE then
            if z0 - r.z0 >= building.MIN_PIECE then piece(r.z0, z0, "Adiabatic") end
            piece(z0, z1, "Surface", facing)
            if r.z1 - z1 >= building.MIN_PIECE then piece(z1, r.z1, "Adiabatic") end
          else
            piece(r.z0, r.z1, "Outdoors")
          end
        elseif sp.junction then
          piece(r.z0, r.z1, "Adiabatic")
        else
          piece(r.z0, r.z1, "Outdoors")
          if best and best.pw.wall["function"] == "Interior" then
            outdoor_interior[best.pw.wall.id] = outdoor_interior[best.pw.wall.id] or {}
            outdoor_interior[best.pw.wall.id][r.id] = true
          end
        end
      end
    end
  end
  for rid, n in pairs(no_wall_rooms) do
    warn("no_wall_construction", "warning",
      string.format("%d wall surface(s) of the room have no wall along them: the default wall construction is used", n), { rid })
  end
  for wid, set in pairs(outdoor_interior) do
    local ids = { wid }
    for rid in pairs(set) do ids[#ids + 1] = rid end
    warn("interior_wall_outdoors", "info",
      "an interior wall has no room on its other side: it is exported as an outside wall", ids)
  end

  -- Interzone pairs: each piece facing another room meets that room's piece
  -- over the same span; the second takes the first one's construction reversed.
  for _, p in ipairs(pieces) do
    if p.condition == "Surface" and not p.other then
      local f = p.facing
      local mid = geom.at(p.edge.a, p.edge.d, (p.s0 + p.s1) / 2)
      local match, best
      for _, q in ipairs(pieces) do
        if q ~= p and not q.other and q.condition == "Surface" and q.room == f.edge.room and q.edge == f.edge then
          local t = geom.param(mid, q.edge.a, q.edge.d)
          if t > q.s0 and t < q.s1 then
            local d = math.abs(t - (q.s0 + q.s1) / 2)
            if not best or d < best then match, best = q, d end
          end
        end
      end
      if match then
        p.other, match.other = match, p
        p.surface.other = match.surface.name
        match.surface.other = p.surface.name
        match.surface.construction = reversed_construction(p.surface.construction)
        -- The same rectangle on each side of the wall: heights and lengths agree.
        local len_p, len_q = p.s1 - p.s0, match.s1 - match.s0
        if math.abs(len_p - len_q) > building.TOL then
          warn("interzone_mismatch", "warning", "the two sides of a wall between rooms differ in length", { p.room.id, match.room.id })
        end
      end
    end
  end
  for _, p in ipairs(pieces) do
    if p.condition == "Surface" and not p.other then
      p.condition, p.surface.condition = "Adiabatic", "Adiabatic"
      warn("interzone_unmatched", "warning", "a wall piece facing another room found no matching piece: it is adiabatic", { p.room.id })
    end
  end

  ---------------------------------------------------------------------------
  -- Floors, ceilings and roofs
  ---------------------------------------------------------------------------
  local lowest_room_elevation = math.huge
  for _, r in ipairs(rooms) do lowest_room_elevation = math.min(lowest_room_elevation, r.z0) end
  local function level_next(level_id, step)
    local l = level_by_id[level_id]
    if not l then return nil end
    return levels[l.index + step]
  end
  local function element_under(list, level_id, point, field)
    for _, f in ipairs(list) do
      if f.level == level_id and geom.point_in_polygon(point, f[field]) then return f end
    end
    return nil
  end
  local no_floor, no_roof = {}, {}

  for _, r in ipairs(rooms) do
    -- Floor.
    local floor_el = element_under(m.floors or {}, r.level, r.point, "boundary")
    local floor_cons
    if floor_el then floor_cons = type_construction(floor_el.type_name, floor_el.layers, true, floor_el.id) end
    if not floor_cons then
      no_floor[#no_floor + 1] = r.id
      floor_cons = default_construction("floor", true)
    end
    local floor_condition
    if r.z0 <= lowest_room_elevation + 1e-6 then
      floor_condition = "Ground"
    else
      local below = level_next(r.level, -1)
      local polys = {}
      if below then for _, o in ipairs(rooms_on(below.id)) do polys[#polys + 1] = o.poly end end
      local c = geom.coverage(r.poly, polys)
      floor_condition = c >= 0.5 and "Adiabatic" or "Outdoors"
      if c > 0.05 and c < 0.95 then
        warn("partly_covered", "info", string.format(
          "%d%% of the room's floor lies over rooms below: the whole floor is %s", math.floor(c * 100 + 0.5),
          floor_condition == "Adiabatic" and "adiabatic" or "exposed to the outside"), { r.id })
      end
    end
    add_surface({
      name = names.unique(r.name .. " Floor"), type = "Floor", construction = floor_cons, zone = r,
      condition = floor_condition, vertices = geom.floor_vertices(r.poly, r.z0), floor = true,
    })

    -- Ceiling or roof.
    local above = level_next(r.level, 1)
    local polys = {}
    if above then for _, o in ipairs(rooms_on(above.id)) do polys[#polys + 1] = o.poly end end
    local c = geom.coverage(r.poly, polys)
    local covered = c >= 0.5
    if c > 0.05 and c < 0.95 then
      warn("partly_covered", "info", string.format(
        "%d%% of the room's ceiling lies under rooms above: the whole ceiling is %s", math.floor(c * 100 + 0.5),
        covered and "adiabatic" or "a roof"), { r.id })
    end
    local top_cons
    local slab = above and element_under(m.floors or {}, above.id, r.point, "boundary")
    if covered then
      if slab then top_cons = type_construction(slab.type_name, slab.layers, false, slab.id) end
      top_cons = top_cons or default_construction("floor", false)
      add_surface({
        name = names.unique(r.name .. " Ceiling"), type = "Ceiling", construction = top_cons, zone = r,
        condition = "Adiabatic", vertices = geom.ceiling_vertices(r.poly, r.z1),
      })
    else
      local roof
      for _, rf in ipairs(m.roofs or {}) do
        local base = elevation(rf.level) + (rf.base_offset or 0)
        if base > r.z0 + 0.5 and geom.point_in_polygon(r.point, rf.footprint) then
          if not roof or base < roof.base then roof = { el = rf, base = base } end
        end
      end
      if roof then top_cons = type_construction(roof.el.type_name, roof.el.layers, false, roof.el.id) end
      if not top_cons and slab then top_cons = type_construction(slab.type_name, slab.layers, false, slab.id) end
      if not top_cons then
        no_roof[#no_roof + 1] = r.id
        top_cons = default_construction("roof", false)
      end
      add_surface({
        name = names.unique(r.name .. " Roof"), type = "Roof", construction = top_cons, zone = r,
        condition = "Outdoors", vertices = geom.ceiling_vertices(r.poly, r.z1),
      })
    end
  end
  if #no_floor > 0 then
    warn("floor_default_construction", "warning",
      "no floor element under the room: its floor takes the default floor construction", no_floor)
  end
  if #no_roof > 0 then
    warn("roof_default_construction", "warning",
      "no roof or floor element over the room: its roof takes the default roof construction", no_roof)
  end

  ---------------------------------------------------------------------------
  -- Doors and windows
  ---------------------------------------------------------------------------
  local fenestrations = {}
  local counts = { windows = 0, doors = 0 }
  local window_cons, door_cons
  local interior = {}
  for _, o in ipairs(m.openings or {}) do
    local label = o.kind == "door" and "door" or "window"
    local pw = o.host and pw_by_id[o.host]
    if not pw then
      warn("opening_no_wall", "warning", "the " .. label .. "'s wall is not exported (missing, demolished or a spline wall)", { o.id })
    elseif pw.kind ~= "line" then
      warn("opening_arc_wall", "warning", "the " .. label .. " is in an arc wall: it is left out (v1)", { o.id, pw.wall.id })
    elseif not o.width or not o.height then
      warn("opening_size_unknown", "warning", "the " .. label .. "'s width and height are unknown (" .. tostring(o.size_error) .. ")", { o.id })
    else
      local w = pw.wall
      local u0, u1 = (o.offset or 0) - o.width / 2, (o.offset or 0) + o.width / 2
      local P0 = geom.at(pw.location_start, pw.location_dir, u0)
      local P1 = geom.at(pw.location_start, pw.location_dir, u1)
      local Pm = geom.at(pw.location_start, pw.location_dir, (u0 + u1) / 2)
      local zb = elevation(w.level) + (w.base_offset or 0)
      local w0, w1 = zb + (o.sill or 0), zb + (o.sill or 0) + o.height
      local found = {}
      for _, p in ipairs(pieces) do
        if p.wall == pw then
          local t = geom.param(Pm, p.edge.a, p.edge.d)
          if t > p.s0 and t < p.s1 and (w0 + w1) / 2 > p.z0 and (w0 + w1) / 2 < p.z1 then found[#found + 1] = p end
        end
      end
      if #found == 0 then
        warn("opening_not_placed", "warning", "no room surface along the " .. label .. "'s wall at its position: it is left out", { o.id })
      elseif #found > 1 or found[1].condition ~= "Outdoors" then
        interior[#interior + 1] = o.id
      else
        local p = found[1]
        local s0 = geom.param(P0, p.a, p.edge.d)
        local s1 = geom.param(P1, p.a, p.edge.d)
        local verts, why = geom.place_opening(p.a, p.b, p.z0, p.z1, s0, s1, w0, w1)
        if not verts then
          warn("opening_not_placed", "warning", "the " .. label .. " does not fit inside its wall surface ("
            .. tostring(why) .. "): it is left out", { o.id })
        else
          local cons
          if o.kind == "door" then
            door_cons = door_cons or default_construction("door", false)
            cons = door_cons
            counts.doors = counts.doors + 1
          else
            window_cons = window_cons or WINDOW
            cons = window_cons
            counts.windows = counts.windows + 1
          end
          local n = 1
          for _, f in ipairs(fenestrations) do if f.zone == p.room and f.kind == o.kind then n = n + 1 end end
          fenestrations[#fenestrations + 1] = {
            name = names.unique(p.room.name .. (o.kind == "door" and " Door " or " Window ") .. n),
            kind = o.kind, construction = cons, parent = p.surface.name, zone = p.room, vertices = verts, id = o.id,
          }
        end
      end
    end
  end
  if #interior > 0 then
    warn("interior_opening_skipped", "info",
      "doors and windows between two rooms are left out (v1: the wall between them is solid)", interior)
  end

  ---------------------------------------------------------------------------
  -- Site and materials warnings
  ---------------------------------------------------------------------------
  if not m.site then
    warn("no_site_location", "warning",
      "the project has no site location: EnergyPlus will take it from the weather file", {})
  end
  local defaulted_names = {}
  for name in pairs(defaulted_by_material) do defaulted_names[#defaulted_names + 1] = name end
  table.sort(defaulted_names)
  local function users(name)
    local ids = {}
    for id in pairs(material_users[name] or {}) do ids[#ids + 1] = id end
    table.sort(ids)
    return ids
  end
  local missing = {}
  for _, name in ipairs(m.missing_materials or {}) do missing[name] = true end
  for _, name in ipairs(defaulted_names) do
    local r = defaulted_by_material[name]
    if missing[name] then
      warn("material_missing", "warning", string.format(
        "a layer's material \"%s\" is not in the project: defaults for %s are used", name, r.kind), users(name))
    else
      warn("material_defaults", "warning", string.format(
        "the material \"%s\" lacks %s: defaults for %s are used", name, table.concat(r.defaulted, ", "), r.kind),
        users(name))
    end
    warnings[#warnings].material = name
  end

  ---------------------------------------------------------------------------
  -- The objects
  ---------------------------------------------------------------------------
  local O = {}
  local function add(class, fields) O[#O + 1] = idf.object(class, fields) end

  add("Version", { { building.VERSION, "Version Identifier" } })
  add("SimulationControl", {
    { "No", "Do Zone Sizing Calculation" }, { "No", "Do System Sizing Calculation" },
    { "No", "Do Plant Sizing Calculation" }, { "No", "Run Simulation for Sizing Periods" },
    { "Yes", "Run Simulation for Weather File Run Periods" },
    { "No", "Do HVAC Sizing Simulation for Sizing Periods" },
    { 1, "Maximum Number of HVAC Sizing Simulation Passes" },
  })
  local project_name = (m.project and m.project.name) or ""
  if project_name:match("^%s*$") then project_name = "Building" end
  add("Building", {
    { idf.clean_name(project_name), "Name" },
    { m.site and m.site.true_north or 0, "North Axis {deg}" },
    { settings.terrain, "Terrain" },
    { 0.04, "Loads Convergence Tolerance Value {W}" },
    { 0.4, "Temperature Convergence Tolerance Value {deltaC}" },
    { "FullExterior", "Solar Distribution" },
    { 25, "Maximum Number of Warmup Days" },
    { 6, "Minimum Number of Warmup Days" },
  })
  add("Timestep", { { 6, "Number of Timesteps per Hour" } })
  if m.site then
    local place = m.site.place ~= "" and m.site.place or project_name
    add("Site:Location", {
      { idf.clean_name(place), "Name" },
      { m.site.latitude, "Latitude {deg}" },
      { m.site.longitude, "Longitude {deg}" },
      { m.site.utc_offset, "Time Zone {hr}" },
      { m.site.elevation, "Elevation {m}" },
    })
  end
  add("RunPeriod", {
    { "Annual", "Name" }, { 1, "Begin Month" }, { 1, "Begin Day of Month" }, { nil, "Begin Year" },
    { 12, "End Month" }, { 31, "End Day of Month" }, { nil, "End Year" }, { nil, "Day of Week for Start Day" },
    { "Yes", "Use Weather File Holidays and Special Days" }, { "Yes", "Use Weather File Daylight Saving Period" },
    { "No", "Apply Weekend Holiday Rule" }, { "Yes", "Use Weather File Rain Indicators" },
    { "Yes", "Use Weather File Snow Indicators" },
  })
  add("GlobalGeometryRules", {
    { "UpperLeftCorner", "Starting Vertex Position" }, { "Counterclockwise", "Vertex Entry Direction" },
    { "Relative", "Coordinate System" }, { "Relative", "Daylighting Reference Point Coordinate System" },
    { "Relative", "Rectangular Surface Coordinate System" },
  })
  local has_ground = false
  for _, s in ipairs(surfaces) do if s.condition == "Ground" then has_ground = true end end
  if has_ground then
    local months = { "January", "February", "March", "April", "May", "June", "July", "August",
      "September", "October", "November", "December" }
    local fields = {}
    for i, mo in ipairs(months) do fields[i] = { 18, mo .. " Ground Temperature {C}" } end
    add("Site:GroundTemperature:BuildingSurface", fields)
  end

  -- Schedules.
  add("ScheduleTypeLimits", { { "Fraction", "Name" }, { 0, "Lower Limit Value" }, { 1, "Upper Limit Value" }, { "Continuous", "Numeric Type" } })
  add("ScheduleTypeLimits", { { "Any Number", "Name" } })
  add("ScheduleTypeLimits", { { "Temperature", "Name" }, { -60, "Lower Limit Value" }, { 200, "Upper Limit Value" },
    { "Continuous", "Numeric Type" }, { "Temperature", "Unit Type" } })
  add("ScheduleTypeLimits", { { "Control Type", "Name" }, { 0, "Lower Limit Value" }, { 4, "Upper Limit Value" }, { "Discrete", "Numeric Type" } })
  local function compact(name, limits, steps)
    local fields = { { name, "Name" }, { limits, "Schedule Type Limits Name" },
      { "Through: 12/31", "Field 1" }, { "For: AllDays", "Field 2" } }
    for _, st in ipairs(steps) do
      fields[#fields + 1] = { "Until: " .. st[1], "Field " .. (#fields - 1) }
      fields[#fields + 1] = { st[2], "Field " .. (#fields - 1) }
    end
    add("Schedule:Compact", fields)
  end
  compact("Always On", "Fraction", { { "24:00", 1 } })
  compact("Residential Occupancy", "Fraction",
    { { "07:00", 1 }, { "09:00", 0.5 }, { "17:00", 0.25 }, { "22:00", 0.9 }, { "24:00", 1 } })
  compact("Residential Lighting", "Fraction",
    { { "06:00", 0.05 }, { "08:00", 0.3 }, { "18:00", 0.1 }, { "23:00", 0.6 }, { "24:00", 0.1 } })
  compact("Residential Equipment", "Fraction",
    { { "07:00", 0.3 }, { "09:00", 0.6 }, { "17:00", 0.4 }, { "23:00", 0.8 }, { "24:00", 0.3 } })
  compact("Activity Level", "Any Number", { { "24:00", 120 } })
  compact("Heating Setpoint", "Temperature", { { "24:00", settings.heating_setpoint } })
  compact("Cooling Setpoint", "Temperature", { { "24:00", settings.cooling_setpoint } })
  compact("Thermostat Control Type", "Control Type", { { "24:00", 4 } })

  -- Materials and constructions (the window's and the door's too).
  if window_cons then
    add("WindowMaterial:SimpleGlazingSystem", {
      { WINDOW_GLAZING, "Name" }, { settings.window_u, "U-Factor {W/m2-K}" },
      { settings.window_shgc, "Solar Heat Gain Coefficient" },
    })
    cons_objects[#cons_objects + 1] = idf.object("Construction", { { WINDOW, "Name" }, { WINDOW_GLAZING, "Outside Layer" } })
  end
  for _, o in ipairs(mat_objects) do O[#O + 1] = o end
  for _, o in ipairs(cons_objects) do O[#O + 1] = o end

  -- Zones.
  for _, r in ipairs(rooms) do
    add("Zone", {
      { r.name, "Name" }, { 0, "Direction of Relative North {deg}" },
      { 0, "X Origin {m}" }, { 0, "Y Origin {m}" }, { 0, "Z Origin {m}" },
      { 1, "Type" }, { 1, "Multiplier" },
      { "autocalculate", "Ceiling Height {m}" }, { "autocalculate", "Volume {m3}" },
      { "autocalculate", "Floor Area {m2}" },
    })
  end

  -- Surfaces.
  for _, s in ipairs(surfaces) do
    local sun = (s.condition == "Outdoors" and not s.floor) and "SunExposed" or "NoSun"
    local wind = s.condition == "Outdoors" and "WindExposed" or "NoWind"
    local fields = {
      { s.name, "Name" }, { s.type, "Surface Type" }, { s.construction, "Construction Name" },
      { s.zone.name, "Zone Name" }, { nil, "Space Name" },
      { s.condition, "Outside Boundary Condition" },
      { s.condition == "Surface" and s.other or nil, "Outside Boundary Condition Object" },
      { sun, "Sun Exposure" }, { wind, "Wind Exposure" },
      { "autocalculate", "View Factor to Ground" }, { #s.vertices, "Number of Vertices" },
    }
    for i, v in ipairs(s.vertices) do
      fields[#fields + 1] = { v[1], "Vertex " .. i .. " X-coordinate {m}" }
      fields[#fields + 1] = { v[2], "Vertex " .. i .. " Y-coordinate {m}" }
      fields[#fields + 1] = { v[3], "Vertex " .. i .. " Z-coordinate {m}" }
    end
    add("BuildingSurface:Detailed", fields)
  end
  for _, f in ipairs(fenestrations) do
    local fields = {
      { f.name, "Name" }, { f.kind == "door" and "Door" or "Window", "Surface Type" },
      { f.construction, "Construction Name" }, { f.parent, "Building Surface Name" },
      { nil, "Outside Boundary Condition Object" }, { "autocalculate", "View Factor to Ground" },
      { nil, "Frame and Divider Name" }, { 1, "Multiplier" }, { #f.vertices, "Number of Vertices" },
    }
    for i, v in ipairs(f.vertices) do
      fields[#fields + 1] = { v[1], "Vertex " .. i .. " X-coordinate {m}" }
      fields[#fields + 1] = { v[2], "Vertex " .. i .. " Y-coordinate {m}" }
      fields[#fields + 1] = { v[3], "Vertex " .. i .. " Z-coordinate {m}" }
    end
    add("FenestrationSurface:Detailed", fields)
  end

  -- Loads, thermostats and ideal loads, zone by zone.
  if #rooms > 0 then
    add("ThermostatSetpoint:DualSetpoint", {
      { "Dual Setpoint", "Name" }, { "Heating Setpoint", "Heating Setpoint Temperature Schedule Name" },
      { "Cooling Setpoint", "Cooling Setpoint Temperature Schedule Name" },
    })
  end
  for _, r in ipairs(rooms) do
    local z = r.name
    add("People", {
      { z .. " People", "Name" }, { z, "Zone or ZoneList or Space or SpaceList Name" },
      { "Residential Occupancy", "Number of People Schedule Name" },
      { "Area/Person", "Number of People Calculation Method" }, { nil, "Number of People" },
      { nil, "People per Floor Area {person/m2}" }, { settings.occupancy_density, "Floor Area per Person {m2/person}" },
      { 0.3, "Fraction Radiant" }, { "autocalculate", "Sensible Heat Fraction" },
      { "Activity Level", "Activity Level Schedule Name" },
    })
    add("Lights", {
      { z .. " Lights", "Name" }, { z, "Zone or ZoneList or Space or SpaceList Name" },
      { "Residential Lighting", "Schedule Name" }, { "Watts/Area", "Design Level Calculation Method" },
      { nil, "Lighting Level {W}" }, { settings.lighting_power, "Watts per Floor Area {W/m2}" },
      { nil, "Watts per Person {W/person}" }, { 0, "Return Air Fraction" }, { 0.6, "Fraction Radiant" },
      { 0.2, "Fraction Visible" }, { 1, "Fraction Replaceable" }, { "Lighting", "End-Use Subcategory" },
    })
    add("ElectricEquipment", {
      { z .. " Equipment", "Name" }, { z, "Zone or ZoneList or Space or SpaceList Name" },
      { "Residential Equipment", "Schedule Name" }, { "Watts/Area", "Design Level Calculation Method" },
      { nil, "Design Level {W}" }, { settings.equipment_power, "Watts per Floor Area {W/m2}" },
      { nil, "Watts per Person {W/person}" }, { 0, "Fraction Latent" }, { 0.3, "Fraction Radiant" },
      { 0, "Fraction Lost" }, { "Equipment", "End-Use Subcategory" },
    })
    add("ZoneInfiltration:DesignFlowRate", {
      { z .. " Infiltration", "Name" }, { z, "Zone or ZoneList or Space or SpaceList Name" },
      { "Always On", "Schedule Name" }, { "AirChanges/Hour", "Design Flow Rate Calculation Method" },
      { nil, "Design Flow Rate {m3/s}" }, { nil, "Flow Rate per Floor Area {m3/s-m2}" },
      { nil, "Flow Rate per Exterior Surface Area {m3/s-m2}" }, { settings.infiltration_ach, "Air Changes per Hour {1/hr}" },
      { 1, "Constant Term Coefficient" }, { 0, "Temperature Term Coefficient" },
      { 0, "Velocity Term Coefficient" }, { 0, "Velocity Squared Term Coefficient" },
    })
    add("ZoneControl:Thermostat", {
      { z .. " Thermostat", "Name" }, { z, "Zone or ZoneList Name" },
      { "Thermostat Control Type", "Control Type Schedule Name" },
      { "ThermostatSetpoint:DualSetpoint", "Control 1 Object Type" }, { "Dual Setpoint", "Control 1 Name" },
    })
    add("ZoneHVAC:IdealLoadsAirSystem", {
      { z .. " Ideal Loads", "Name" }, { nil, "Availability Schedule Name" },
      { z .. " Supply Inlet", "Zone Supply Air Node Name" }, { nil, "Zone Exhaust Air Node Name" },
      { nil, "System Inlet Air Node Name" },
      { 50, "Maximum Heating Supply Air Temperature {C}" }, { 13, "Minimum Cooling Supply Air Temperature {C}" },
      { 0.0156, "Maximum Heating Supply Air Humidity Ratio {kgWater/kgDryAir}" },
      { 0.0077, "Minimum Cooling Supply Air Humidity Ratio {kgWater/kgDryAir}" },
      { "NoLimit", "Heating Limit" }, { nil, "Maximum Heating Air Flow Rate {m3/s}" },
      { nil, "Maximum Sensible Heating Capacity {W}" }, { "NoLimit", "Cooling Limit" },
      { nil, "Maximum Cooling Air Flow Rate {m3/s}" }, { nil, "Maximum Total Cooling Capacity {W}" },
      { nil, "Heating Availability Schedule Name" }, { nil, "Cooling Availability Schedule Name" },
      { "ConstantSensibleHeatRatio", "Dehumidification Control Type" }, { 0.7, "Cooling Sensible Heat Ratio" },
      { "None", "Humidification Control Type" },
    })
    add("NodeList", { { z .. " Inlets", "Name" }, { z .. " Supply Inlet", "Node 1 Name" } })
    add("ZoneHVAC:EquipmentList", {
      { z .. " Equipment", "Name" }, { "SequentialLoad", "Load Distribution Scheme" },
      { "ZoneHVAC:IdealLoadsAirSystem", "Zone Equipment 1 Object Type" },
      { z .. " Ideal Loads", "Zone Equipment 1 Name" },
      { 1, "Zone Equipment 1 Cooling Sequence" }, { 1, "Zone Equipment 1 Heating or No-Load Sequence" },
      { nil, "Zone Equipment 1 Sequential Cooling Fraction Schedule Name" },
      { nil, "Zone Equipment 1 Sequential Heating Fraction Schedule Name" },
    })
    add("ZoneHVAC:EquipmentConnections", {
      { z, "Zone Name" }, { z .. " Equipment", "Zone Conditioning Equipment List Name" },
      { z .. " Inlets", "Zone Air Inlet Node or NodeList Name" },
      { nil, "Zone Air Exhaust Node or NodeList Name" }, { z .. " Air Node", "Zone Air Node Name" },
      { z .. " Return Outlet", "Zone Return Air Node or NodeList Name" },
    })
  end

  -- Outputs (the next step reads them).
  for _, freq in ipairs({ "RunPeriod", "Monthly" }) do
    add("Output:Variable", { { "*", "Key Value" }, { "Zone Ideal Loads Supply Air Total Heating Energy", "Variable Name" },
      { freq, "Reporting Frequency" } })
    add("Output:Variable", { { "*", "Key Value" }, { "Zone Ideal Loads Supply Air Total Cooling Energy", "Variable Name" },
      { freq, "Reporting Frequency" } })
  end
  add("Output:Table:SummaryReports", { { "AllSummary", "Report 1 Name" } })
  add("OutputControl:Table:Style", { { "CommaAndHTML", "Column Separator" }, { "JtoKWH", "Unit Conversion" } })
  add("Output:Diagnostics", { { "DisplayExtraWarnings", "Key 1" } })

  local surface_count = #surfaces
  return {
    objects = O,
    warnings = warnings,
    zones = #rooms,
    surfaces = surface_count,
    windows = counts.windows,
    doors = counts.doors,
    rooms = rooms,
    surface_list = surfaces,
    fenestrations = fenestrations,
  }
end

return building
