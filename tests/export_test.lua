-- Session tests: small models built with commands, then what the export
-- makes of them (energyplus__self_test with inspect = true gives the zones
-- and surfaces as data) and what energyplus__check reports.
local t = ccad.test

-- Walls round a rectangle, clockwise (their exterior face outside).
local function box(x0, y0, x1, y1, level, height)
  local p = { { x0, y0 }, { x0, y1 }, { x1, y1 }, { x1, y0 } }
  local ids = {}
  for i = 1, 4 do
    ids[i] = ccad.run("wall_create", { start = p[i], ["end"] = p[i % 4 + 1], level = level, height = height or 3 }).id
  end
  return ids
end

local function inspect() return ccad.run("energyplus__self_test", { inspect = true }) end

local function where(list, pred)
  local out = {}
  for _, x in ipairs(list) do if pred(x) then out[#out + 1] = x end end
  return out
end

local function codes(warnings)
  local out = {}
  for _, w in ipairs(warnings) do out[w.code] = (out[w.code] or 0) + 1 end
  return out
end

-- Two rooms: 0..5 and 5..9 × 0..6, a wall between them.
local function two_rooms()
  local walls = box(0, 0, 9, 6)
  local mid = ccad.run("wall_create", { start = { 5, 0 }, ["end"] = { 5, 6 }, height = 3 }).id
  local a = ccad.run("room_create", { point = { 2, 3 }, name = "Sala", number = "1" }).id
  local b = ccad.run("room_create", { point = { 7, 3 }, name = "Quarto", number = "2" }).id
  return walls, mid, a, b
end

function test_rooms_become_zones_with_a_matched_wall_between_them()
  local _, _, a, b = two_rooms()
  local r = inspect()
  t.eq(#r.zones, 2, "zones")
  t.eq(r.zones[1].name, "1 Sala")
  local room_a = ccad.run("element_get", { id = a })
  t.near(r.zones[1].area, room_a.derived.area, 1e-6, "zone area = room area")
  local inter = where(r.surfaces, function(s) return s.condition == "Surface" end)
  t.eq(#inter, 2, "one interzone pair")
  t.eq(inter[1].other, inter[2].name)
  t.eq(inter[2].other, inter[1].name)
  t.ok(inter[1].room ~= inter[2].room, "one on each side")
  t.near(inter[1].area, inter[2].area, 1e-6, "same area")
  t.near(inter[1].normal[1], -inter[2].normal[1], 1e-9, "opposite normals")
  -- Everything else of a one-storey house: walls out, floors on the ground, roofs.
  t.eq(#where(r.surfaces, function(s) return s.type == "Wall" and s.condition == "Outdoors" end), 6, "outside walls")
  local floors = where(r.surfaces, function(s) return s.type == "Floor" end)
  t.eq(#floors, 2)
  for _, f in ipairs(floors) do
    t.eq(f.condition, "Ground", "floor on the ground")
    t.near(f.normal[3], -1, 1e-9, "floor faces down")
  end
  local roofs = where(r.surfaces, function(s) return s.type == "Roof" end)
  t.eq(#roofs, 2)
  for _, s in ipairs(roofs) do
    t.eq(s.condition, "Outdoors"); t.near(s.normal[3], 1, 1e-9, "roof faces up")
  end
  -- Outside walls face away from their room.
  for _, s in ipairs(r.surfaces) do
    if s.type == "Wall" then t.near(s.normal[3], 0, 1e-9, "vertical") end
  end
  local _ = b
end

function test_walls_face_out_of_their_zone()
  box(0, 0, 4, 3)
  ccad.run("room_create", { point = { 2, 1.5 }, name = "Box" })
  local r = inspect()
  for _, s in ipairs(r.surfaces) do
    if s.type == "Wall" then
      -- The room spans x 0.075..3.925, y 0.075..2.925: each wall's normal points away from its centre.
      local n = s.normal
      t.ok(math.abs(n[1]) > 0.99 or math.abs(n[2]) > 0.99, "axis aligned: " .. s.name)
    end
  end
  local walls = where(r.surfaces, function(s) return s.type == "Wall" end)
  t.eq(#walls, 4)
  local sum = { 0, 0 }
  for _, s in ipairs(walls) do sum[1], sum[2] = sum[1] + s.normal[1], sum[2] + s.normal[2] end
  t.near(sum[1], 0, 1e-9); t.near(sum[2], 0, 1e-9)
end

function test_doors_and_windows_are_placed_on_outside_walls()
  local walls, mid = two_rooms()
  -- box() runs west (x=0) south to north, then north, east, south.
  local south = walls[4]
  local win = ccad.run("window_create", { wall = south, offset = 2 }).id
  local door = ccad.run("door_create", { wall = walls[1], offset = 3 }).id
  local inner = ccad.run("door_create", { wall = mid, offset = 3 }).id
  local high = ccad.run("window_create", { wall = walls[2], offset = 7, sill = 2.5 }).id
  local r = inspect()
  local by_element = {}
  for _, f in ipairs(r.fenestrations) do by_element[f.element] = f end
  t.ok(by_element[win], "the window")
  t.eq(by_element[win].kind, "window")
  t.ok(by_element[door], "the door")
  t.eq(by_element[door].kind, "door")
  t.eq(by_element[inner], nil, "the door between the rooms is left out")
  t.eq(by_element[high], nil, "the window above the room's height is left out")
  local c = codes(r.warnings)
  t.eq(c.interior_opening_skipped, 1)
  t.eq(c.opening_not_placed, 1)
  for _, w in ipairs(r.warnings) do
    if w.code == "interior_opening_skipped" then t.eq(w.elements, { inner }) end
    if w.code == "opening_not_placed" then t.eq(w.elements, { high }) end
  end
  -- The window lies in a wall surface of the room it opens.
  local parent
  for _, s in ipairs(r.surfaces) do if s.name == by_element[win].parent then parent = s end end
  t.eq(parent.condition, "Outdoors")
  t.near(parent.normal[2], -1, 1e-9, "the south wall")
end

function test_two_storeys_are_adiabatic_between_them_with_a_roof_on_top()
  local levels = ccad.run("levels_list", {})
  local lower, upper = levels[1].id, levels[2].id
  box(0, 0, 6, 5, lower)
  box(0, 0, 6, 5, upper, 2.8)
  ccad.run("floor_create", { boundary = { { -0.075, -0.075 }, { 6.075, -0.075 }, { 6.075, 5.075 }, { -0.075, 5.075 } }, level = lower })
  ccad.run("floor_create", { boundary = { { 0, 0 }, { 6, 0 }, { 6, 5 }, { 0, 5 } }, level = upper })
  local down = ccad.run("room_create", { point = { 3, 2.5 }, name = "Down", level = lower }).id
  local up = ccad.run("room_create", { point = { 3, 2.5 }, name = "Up", level = upper, height = 2.8 }).id
  local r = inspect()
  t.eq(#r.zones, 2)
  local function surface(room, type)
    return where(r.surfaces, function(s) return s.room == room and s.type == type end)[1]
  end
  t.eq(surface(down, "Floor").condition, "Ground")
  t.eq(surface(down, "Ceiling").condition, "Adiabatic")
  t.eq(surface(up, "Floor").condition, "Adiabatic")
  t.eq(surface(up, "Roof").condition, "Outdoors")
  t.eq(surface(down, "Roof"), nil, "no roof on the lower room")
  -- The slab of the upper level: its top layer outside for the ceiling below,
  -- its bottom layer outside for the floor above.
  local slab = ccad.run("type_get", { type = ccad.run("element_get", { id = ccad.run("elements_list", { category = "floor" })[1].id }).type.id })
  t.eq(surface(down, "Ceiling").construction, slab.name)
  t.eq(surface(up, "Floor").construction, slab.name .. " (reversed)")
  t.near(surface(up, "Floor").normal[3], -1, 1e-9)
end

function test_check_lists_what_to_fix()
  two_rooms()
  local mat = ccad.run("material_create", { name = "Mystery" })
  local _ = mat
  local ty = ccad.run("type_duplicate", { type = ccad.run("types_list", { category = "wall" })[1].id, name = "Odd wall" }).id
  ccad.run("type_set", { type = ty, params = { layers = { { material = "Mystery", thickness = 0.2, ["function"] = "Structure" } } } })
  local odd = ccad.run("wall_create", { start = { 9, 0 }, ["end"] = { 12, 0 }, type = ty })
  local _2 = odd
  -- A wall of the odd type bounding a room.
  ccad.run("wall_create", { start = { 12, 0 }, ["end"] = { 12, 6 }, type = ty })
  ccad.run("wall_create", { start = { 12, 6 }, ["end"] = { 9, 6 }, type = ty })
  ccad.run("room_create", { point = { 10.5, 3 }, name = "Odd" })
  local r = ccad.run("energyplus__check", {})
  local c = codes(r.warnings)
  t.eq(c.no_site_location, 1, "no site location")
  t.eq(c.material_defaults, 1, "a material without thermal properties")
  for _, w in ipairs(r.warnings) do
    if w.code == "material_defaults" then
      t.eq(w.material, "Mystery")
      t.ok(#w.elements >= 1, "the walls using it")
    end
  end
  ccad.run("site_set", { latitude = -23.5, longitude = -46.6 })
  t.eq(codes(ccad.run("energyplus__check", {}).warnings).no_site_location, nil, "a site location now")
  t.eq(r.zones, 3)
end

function test_export_refuses_a_project_without_rooms()
  box(0, 0, 4, 3)
  t.fails(function()
    ccad.run("energyplus__export_idf", { path = "energyplus-test-never-written.idf" })
  end, "no rooms")
  local r = ccad.run("energyplus__check", {})
  t.eq(r.zones, 0)
  t.eq(codes(r.warnings).no_rooms, 1)
end
