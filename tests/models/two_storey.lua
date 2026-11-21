-- A synthetic two-storey house for validating the EnergyPlus export:
--   ccad --save-as two_storey.ccad lua tests/models/two_storey.lua
-- Ground floor (0..12 × 0..8): living room, kitchen and bedroom. Upper
-- floor over the kitchen and bedroom (x 6..12), with an office that
-- overhangs the kitchen by 1 m (x 12..13). The living room has a roof of
-- its own. Walls run both ways round (their exterior face is not always
-- outside), the upper walls have an insulation layer without thermal
-- properties and an air gap, and the site has a location and a true north.
-- Types and levels are given by id, so the script works in any language.
local MASONRY15, MASONRY25, GYPSUM10 = 3, 4, 5
local SLAB, ROOF = 14, 47
local GROUND, UPPER = 1, 2

local function wall(a, b, ty, level, height)
  return ccad.run("wall_create", { start = a, ["end"] = b, type = ty, level = level, height = height or 3 }).id
end

-- An insulated wall type: plaster, masonry, air gap, insulation, plaster.
local insulation = ccad.run("material_create", { name = "Isolante EPS" })
ccad.run("material_set", { material = "Isolante EPS", values = { identity = { class = "Insulation" } } })
ccad.run("material_create", { name = "Câmara de ar" })
ccad.run("material_set", { material = "Câmara de ar", values = { identity = { class = "Gas" } } })
local _ = insulation
local insulated = ccad.run("type_duplicate", { type = MASONRY25, name = "Parede isolada 30 cm" }).id
local plaster = ccad.run("type_get", { type = MASONRY15 }).params.layers[1].material
local brick = ccad.run("type_get", { type = MASONRY15 }).params.layers[2].material
ccad.run("type_set", { type = insulated, params = { layers = {
  { material = plaster, thickness = 0.02, ["function"] = "Finish" },
  { material = brick, thickness = 0.14, ["function"] = "Structure" },
  { material = "Câmara de ar", thickness = 0.04, ["function"] = "Finish" },
  { material = "Isolante EPS", thickness = 0.08, ["function"] = "Finish" },
  { material = plaster, thickness = 0.02, ["function"] = "Finish" },
} } })

-- Ground floor: the outer walls counter-clockwise (exterior face inside)
-- on the south and east, clockwise on the north and west.
local g = {}
g.south = wall({ 0, 0 }, { 12, 0 }, MASONRY25, GROUND)
g.east = wall({ 12, 0 }, { 12, 8 }, MASONRY25, GROUND)
g.north = wall({ 0, 8 }, { 12, 8 }, MASONRY25, GROUND)
g.west = wall({ 0, 0 }, { 0, 8 }, MASONRY25, GROUND)
g.mid = wall({ 6, 0 }, { 6, 8 }, MASONRY15, GROUND)
g.part = wall({ 6, 4 }, { 12, 4 }, GYPSUM10, GROUND)
ccad.run("floor_create", { boundary = { { -0.125, -0.125 }, { 12.125, -0.125 }, { 12.125, 8.125 }, { -0.125, 8.125 } },
  type = SLAB, level = GROUND })
local living = ccad.run("room_create", { point = { 3, 4 }, name = "Living", number = "G1", level = GROUND, height = 3 }).id
local kitchen = ccad.run("room_create", { point = { 9, 2 }, name = "Kitchen", number = "G2", level = GROUND, height = 3 }).id
local bedroom = ccad.run("room_create", { point = { 9, 6 }, name = "Bedroom", number = "G3", level = GROUND, height = 3 }).id
ccad.run("door_create", { wall = g.south, offset = 2 })
ccad.run("door_create", { wall = g.mid, offset = 2 })
ccad.run("door_create", { wall = g.part, offset = 1.5 })
ccad.run("window_create", { wall = g.south, offset = 4.5 })
ccad.run("window_create", { wall = g.south, offset = 9 })
ccad.run("window_create", { wall = g.west, offset = 4 })
ccad.run("window_create", { wall = g.north, offset = 3 })
ccad.run("window_create", { wall = g.north, offset = 9 })
ccad.run("window_create", { wall = g.east, offset = 2 })
-- The living room's own flat roof, at the top of its walls.
ccad.run("roof_create", { boundary = { { -0.125, -0.125 }, { 6, -0.125 }, { 6, 8.125 }, { -0.125, 8.125 } },
  type = ROOF, level = GROUND, offset = 3, overhang = 0 })

-- Upper floor: the office overhangs the kitchen by 1 m to the east.
local u = {}
u.south = wall({ 6, 0 }, { 13, 0 }, insulated, UPPER, 2.8)
u.east = wall({ 13, 0 }, { 13, 4 }, insulated, UPPER, 2.8)
u.step = wall({ 13, 4 }, { 12, 4 }, insulated, UPPER, 2.8)
u.east2 = wall({ 12, 4 }, { 12, 8 }, insulated, UPPER, 2.8)
u.north = wall({ 12, 8 }, { 6, 8 }, insulated, UPPER, 2.8)
u.west = wall({ 6, 8 }, { 6, 0 }, insulated, UPPER, 2.8)
u.part = wall({ 6, 4 }, { 12, 4 }, GYPSUM10, UPPER, 2.8)
ccad.run("floor_create", { boundary = { { 6, 0 }, { 13, 0 }, { 13, 4 }, { 12, 4 }, { 12, 8 }, { 6, 8 } },
  type = SLAB, level = UPPER })
local office = ccad.run("room_create", { point = { 9, 2 }, name = "Office", number = "U1", level = UPPER, height = 2.8 }).id
local suite = ccad.run("room_create", { point = { 9, 6 }, name = "Suite", number = "U2", level = UPPER, height = 2.8 }).id
ccad.run("door_create", { wall = u.part, offset = 3 })
ccad.run("window_create", { wall = u.south, offset = 3.5 })
ccad.run("window_create", { wall = u.east, offset = 2 })
ccad.run("window_create", { wall = u.north, offset = 3 })
ccad.run("window_create", { wall = u.west, offset = 6 })
ccad.run("roof_create", { boundary = { { 5.85, -0.15 }, { 13.15, -0.15 }, { 13.15, 8.15 }, { 5.85, 8.15 } },
  type = ROOF, level = UPPER, offset = 2.8, overhang = 0 })

-- Golden, Colorado (the weather file used to validate), turned 20°.
ccad.run("site_set", { latitude = 39.74, longitude = -105.18, elevation = 1829, utc_offset = -7, true_north = 20,
  place = "Golden, CO" })

return {
  rooms = { living = living, kitchen = kitchen, bedroom = bedroom, office = office, suite = suite },
  walls = { ground = g, upper = u },
}
