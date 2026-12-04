-- Unit tests of the pure modules (geometry, IDF writer, expressions,
-- materials, the building model, the simulation output parsers). `ccad
-- plugins test` scripts cannot load the plugin's modules, so these run
-- inside the plugin through the energyplus__self_test command;
-- tests/unit_test.lua calls it.
local geom = require("lib.geom")
local idf = require("lib.idf")
local expr = require("lib.expr")
local materials = require("lib.materials")
local building = require("lib.building")
local results = require("lib.results")
local heatmap = require("lib.heatmap")
local i18n = require("lib.i18n")
local report = require("lib.report")

local selftest = {}
local tests = {}
local function test(name, fn) tests[#tests + 1] = { name = name, fn = fn } end

local function show(v)
  if type(v) == "table" then
    local parts = {}
    for i, x in ipairs(v) do parts[i] = show(x) end
    return "[" .. table.concat(parts, ",") .. "]"
  end
  if type(v) == "number" then return string.format("%.9g", v) end
  return tostring(v)
end
local function eq(a, b, msg)
  local same
  if type(a) == "table" and type(b) == "table" then same = show(a) == show(b) else same = a == b end
  if not same then error((msg or "values differ") .. ": expected " .. show(b) .. ", got " .. show(a), 2) end
end
local function near(a, b, tol, msg)
  if type(a) ~= "number" or math.abs(a - b) > (tol or 1e-9) then
    error((msg or "numbers differ") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2)
  end
end
local function ok(v, msg) if not v then error(msg or "expected a true value", 2) end return v end
local function fails(fn, pattern)
  local good, err = pcall(fn)
  if good then error("expected an error", 2) end
  if pattern and not tostring(err):find(pattern, 1, true) then
    error("error '" .. tostring(err) .. "' does not hold '" .. pattern .. "'", 2)
  end
end
local function unit(v)
  local l = math.sqrt(v[1] ^ 2 + v[2] ^ 2 + v[3] ^ 2)
  return { v[1] / l, v[2] / l, v[3] / l }
end

---------------------------------------------------------------------------
-- Geometry
---------------------------------------------------------------------------
local SQUARE_CW = { { 0, 0 }, { 0, 4 }, { 4, 4 }, { 4, 0 } }
local L_SHAPE = { { 0, 0 }, { 4, 0 }, { 4, 1 }, { 1, 1 }, { 1, 4 }, { 0, 4 } }
local U_SHAPE = { { 0, 0 }, { 3, 0 }, { 3, 3 }, { 2, 3 }, { 2, 1 }, { 1, 1 }, { 1, 3 }, { 0, 3 } }

test("geom: orientation of polygons, and making them counter-clockwise", function()
  near(geom.signed_area(SQUARE_CW), -16, 1e-12, "a clockwise square")
  ok(not geom.is_ccw(SQUARE_CW), "clockwise")
  local ccw = geom.ccw(SQUARE_CW)
  ok(geom.is_ccw(ccw), "reversed")
  near(geom.signed_area(ccw), 16, 1e-12)
  eq(ccw[1], { 4, 0 }, "first point of the reversed square")
  ok(geom.is_ccw(geom.ccw(L_SHAPE)), "an already counter-clockwise polygon stays so")
  eq(geom.ccw(L_SHAPE)[2], { 4, 0 }, "and keeps its order")
end)

test("geom: cleaning drops repeated and collinear points", function()
  local poly = { { 0, 0 }, { 2, 0 }, { 2, 0.0001 }, { 4, 0 }, { 4, 3 }, { 0, 3 }, { 0, 0.001 } }
  local c = geom.clean(poly)
  eq(#c, 4, "a rectangle is left")
  near(geom.area(c), 12, 1e-6)
end)

test("geom: point in polygon (L shape)", function()
  ok(geom.point_in_polygon({ 0.5, 3 }, L_SHAPE), "in the vertical arm")
  ok(geom.point_in_polygon({ 3, 0.5 }, L_SHAPE), "in the horizontal arm")
  ok(not geom.point_in_polygon({ 3, 3 }, L_SHAPE), "in the notch")
  ok(not geom.point_in_polygon({ 5, 0.5 }, L_SHAPE), "outside")
end)

test("geom: an interior point of a U shape lies inside it", function()
  local c = geom.centroid(U_SHAPE)
  ok(not geom.point_in_polygon(c, U_SHAPE), "the centroid lies in the notch")
  ok(geom.point_in_polygon(geom.interior_point(U_SHAPE), U_SHAPE), "the interior point")
end)

test("geom: edges of a counter-clockwise polygon point their normals out", function()
  local edges = geom.edges(geom.ccw(SQUARE_CW))
  eq(#edges, 4)
  for _, e in ipairs(edges) do
    local mid = geom.at(e.a, e.d, e.length / 2)
    ok(not geom.point_in_polygon(geom.add(mid, geom.scale(e.normal, 0.1)), SQUARE_CW), "outward of edge " .. e.index)
    ok(geom.point_in_polygon(geom.sub(mid, geom.scale(e.normal, 0.1)), SQUARE_CW), "inward of edge " .. e.index)
  end
end)

test("geom: splitting a span at cuts", function()
  local parts = geom.split(0, 10, { 7, 3, -1, 12, 3.005, 9.995 }, 0.01)
  eq(#parts, 3, "cuts outside the span or too close are dropped")
  eq(parts[1], { 0, 3 })
  eq(parts[2], { 3, 7 })
  eq(parts[3], { 7, 10 })
  eq(#geom.split(0, 1, {}, 0.01), 1, "no cuts")
end)

test("geom: overlap of a segment projected on an edge", function()
  local e = geom.edges({ { 0, 0 }, { 10, 0 }, { 10, 5 }, { 0, 5 } })[1]
  local t0, t1 = geom.overlap(e, { 12, -0.2 }, { 4, -0.2 }, 0.01)
  near(t0, 4, 1e-12); near(t1, 10, 1e-12)
  ok(not geom.overlap(e, { 11, 0 }, { 13, 0 }, 0.01), "no overlap")
  local par, cos = geom.parallel({ 1, 0 }, { -1, 0.001 }, 1)
  ok(par and cos < 0, "antiparallel within a degree")
  ok(not geom.parallel({ 1, 0 }, { 0.9, 0.3 }, 1), "not parallel")
end)

test("geom: wall vertices face out of the zone, floors down, roofs up", function()
  local poly = geom.ccw(SQUARE_CW)
  for _, e in ipairs(geom.edges(poly)) do
    local n = unit(geom.newell(geom.wall_vertices(e.a, e.b, 0, 3)))
    near(n[1], e.normal[1], 1e-9, "x of wall normal"); near(n[2], e.normal[2], 1e-9, "y of wall normal")
    near(n[3], 0, 1e-9, "a vertical wall")
  end
  local v = geom.wall_vertices({ 0, 0 }, { 4, 0 }, 0, 3)
  eq(v[1], { 0, 0, 3 }, "starts at the upper left corner seen from outside")
  near(unit(geom.newell(geom.floor_vertices(poly, 0)))[3], -1, 1e-12, "floor normal")
  near(unit(geom.newell(geom.ceiling_vertices(poly, 3)))[3], 1, 1e-12, "roof normal")
  near(geom.len(geom.newell(geom.floor_vertices(poly, 0))) / 2, 0, 16 + 1e-9, "area")
end)

test("geom: placing a window and a door on a wall piece", function()
  local a, b = { 0, 0 }, { 5, 0 }
  local v = geom.place_opening(a, b, 0, 3, 1, 2.2, 1, 2.2)
  ok(v, "a window inside the wall")
  eq(v[1], { 1, 0, 2.2 }); eq(v[3], { 2.2, 0, 1 })
  local n = unit(geom.newell(v))
  near(n[2], -1, 1e-12, "same normal as the wall")
  -- A door standing on the floor is pulled 1 cm inside the wall.
  local d = geom.place_opening(a, b, 0, 3, 3, 3.8, 0, 2.1)
  ok(d, "a door on the floor")
  near(d[2][3], 0.01, 1e-12, "door bottom")
  -- Reversed order along the wall works the same.
  ok(geom.place_opening(a, b, 0, 3, 2.2, 1, 1, 2.2), "s0 > s1")
  local none, why = geom.place_opening(a, b, 0, 3, 4.5, 5.5, 1, 2)
  ok(not none, "past the end of the wall"); eq(why, "outside_horizontally")
  none, why = geom.place_opening(a, b, 0, 2.5, 1, 2, 1.5, 2.7)
  ok(not none, "above the top"); eq(why, "outside_vertically")
end)

test("geom: overlapping polygons and coverage", function()
  local A = { { 0, 0 }, { 4, 0 }, { 4, 4 }, { 0, 4 } }
  local touching = { { 4, 0 }, { 8, 0 }, { 8, 4 }, { 4, 4 } }
  local crossing = { { 3, 1 }, { 6, 1 }, { 6, 2 }, { 3, 2 } }
  local inside = { { 1, 1 }, { 2, 1 }, { 2, 2 }, { 1, 2 } }
  ok(not geom.polygons_overlap(A, touching), "sharing an edge")
  ok(geom.polygons_overlap(A, crossing), "crossing")
  ok(geom.polygons_overlap(A, inside), "one inside the other")
  near(geom.coverage(A, { { { 0, 0 }, { 2, 0 }, { 2, 4 }, { 0, 4 } } }), 0.5, 1e-9, "half covered")
  near(geom.coverage(A, {}), 0, 0, "nothing above")
  near(geom.coverage(A, { touching }), 0, 0, "beside, not above")
end)

---------------------------------------------------------------------------
-- IDF writer
---------------------------------------------------------------------------
test("idf: numbers have at most 6 decimals and are never nan or inf", function()
  eq(idf.num(1.5), "1.5"); eq(idf.num(2.0), "2"); eq(idf.num(3), "3")
  eq(idf.num(0.1 + 0.2), "0.3"); eq(idf.num(123.4567891), "123.456789")
  eq(idf.num(-0.0), "0"); eq(idf.num(-1e-9), "-1e-09"); eq(idf.num(-2.5), "-2.5")
  eq(idf.num(4.0000001), "4"); eq(idf.num(1e-5), "1e-05")
  fails(function() idf.num(0 / 0, "Thickness") end, "Thickness is not a finite number")
  fails(function() idf.num(math.huge) end, "not a finite number")
  fails(function() idf.num("x") end, "not a number")
end)

test("idf: names lose separators, comments and extra spaces", function()
  eq(idf.clean_name("Sala, estar; 1!"), "Sala- estar- 1.")
  eq(idf.clean_name("  a\tb\n  c  "), "a b c")
  local long = string.rep("é", 60)   -- 120 bytes
  local cut = idf.clean_name(long)
  ok(#cut <= 100, "at most 100 bytes")
  ok(utf8.len(cut), "cut between characters")
  eq(utf8.len(cut), 50)
end)

test("idf: unique names regardless of case", function()
  local n = idf.names()
  eq(n.unique("Sala"), "Sala"); eq(n.unique("SALA"), "SALA 2"); eq(n.unique("sala"), "sala 3")
  eq(n.unique(""), "Unnamed")
  local long = string.rep("x", 100)
  eq(n.unique(long), long); eq(#n.unique(long), 100, "the suffix fits in 100")
end)

test("idf: objects are written one field per line with comments", function()
  local text = idf.format(idf.object("Zone", { { "1 Sala", "Name" }, { 0, "Direction of Relative North {deg}" }, { nil, "X Origin {m}" } }))
  local lines = {}
  for line in text:gmatch("[^\n]+") do lines[#lines + 1] = line end
  eq(lines[1], "Zone,")
  ok(lines[2]:find("^  1 Sala,%s+!%- Name$"), lines[2])
  ok(lines[3]:find("^  0,%s+!%- Direction of Relative North {deg}$"), lines[3])
  ok(lines[4]:find("^  ;%s+!%- X Origin {m}$"), lines[4])
  fails(function() idf.format(idf.object("Zone", { { "a,b", "Name" } })) end, "separator")
  local out = idf.write({ idf.object("Version", { { "26.2", "Version Identifier" } }) }, "header")
  eq(out[1], "! header\n")
end)

---------------------------------------------------------------------------
-- Expressions and materials
---------------------------------------------------------------------------
test("expr: opening sizes from component parameters", function()
  local p = { Largura = 1.2, Altura = 2.1, ["Espaço"] = 0.1 }
  local lookup = function(n) return p[n] end
  near(expr.eval("Largura", lookup), 1.2)
  near(expr.eval("Largura / 2 - 0.05", lookup), 0.55, 1e-12)
  near(expr.eval("max(Largura, Altura) + 2 ^ 3", lookup), 10.1, 1e-12)
  near(expr.eval("-(Altura - Espaço)", lookup), -2.0, 1e-12)
  near(expr.eval("1e-3 * 1000", lookup), 1, 1e-12)
  eq(expr.eval(0.9, lookup), 0.9, "plain numbers")
  local v, err = expr.eval("Width", lookup)
  ok(not v and err:find("unknown name"), "unknown names fail")
  ok(not expr.eval("1 / 0", lookup), "division by zero fails")
  ok(not expr.eval("(1 + 2", lookup), "syntax errors fail")
end)

test("materials: defaults by class and by name", function()
  eq(materials.kind("Reboco", nil), "mortar"); eq(materials.kind("Alvenaria", nil), "masonry")
  eq(materials.kind("Câmara de ar", nil), "air"); eq(materials.kind("Anything", "Gas"), "air")
  eq(materials.kind("Air gap 20 mm", nil), "air"); eq(materials.kind("Chair fabric", nil), "fabric")
  eq(materials.kind("Steel deck", nil), "steel"); eq(materials.kind("Isolante EPS", nil), "insulation")
  eq(materials.kind("Mystery", nil), "generic"); eq(materials.kind("Mystery", "Wood"), "wood")
  local r = materials.resolve({ name = "PVC", class = "Plastic", density = 1400 })
  eq(r.defaulted, { "thermal_conductivity", "specific_heat" })
  near(r.k, 0.17); near(r.rho, 1400); near(r.c, 900)
  local full = materials.resolve({ name = "X", class = "Generic", thermal_conductivity = 1, density = 2, specific_heat = 300 })
  eq(#full.defaulted, 0)
  local bad = materials.resolve({ name = "Concreto", specific_heat = 50, thermal_conductivity = 0 })
  eq(bad.defaulted, { "thermal_conductivity", "density", "specific_heat" }, "values EnergyPlus refuses count as missing")
  ok(materials.resolve({ name = "Ar", class = "Gas" }).air, "an air gap")
end)

---------------------------------------------------------------------------
-- The building model, from plain tables
---------------------------------------------------------------------------
local BRICK = { { material = "Reboco", thickness = 0.02, ["function"] = "Finish" },
  { material = "Tijolo", thickness = 0.11, ["function"] = "Structure" } }
local MATS = {
  Reboco = { name = "Reboco", class = "Mortar", thermal_conductivity = 1.15, density = 1800, specific_heat = 1000 },
  Tijolo = { name = "Tijolo", class = "Masonry", thermal_conductivity = 0.7, density = 1600, specific_heat = 920 },
  Concreto = { name = "Concreto", class = "Concrete", thermal_conductivity = 1.75, density = 2400, specific_heat = 1000 },
}
local function wall(id, a, b, level, layers)
  return { id = id, level = level or 1, type_name = "Brick 13", start = a, ["end"] = b, bulge = 0,
    location_line = "Centerline", base_offset = 0, height = 3, thickness = 0.13, layers = layers or BRICK }
end
-- Two rooms side by side (0..4 and 4..8 × 0..3) on level 1; the boundary of
-- the second runs clockwise.
local function two_rooms()
  return {
    project = { name = "Test" },
    levels = { { id = 1, name = "L1", elevation = 0 }, { id = 2, name = "L2", elevation = 3 } },
    rooms = {
      { id = 10, level = 1, number = "1", name = "West", height = 3,
        boundary = { { 0.065, 0.065 }, { 3.935, 0.065 }, { 3.935, 2.935 }, { 0.065, 2.935 } } },
      { id = 11, level = 1, number = "2", name = "East", height = 3,
        boundary = { { 4.065, 0.065 }, { 4.065, 2.935 }, { 7.935, 2.935 }, { 7.935, 0.065 } } },
    },
    walls = {
      wall(1, { 0, 0 }, { 8, 0 }), wall(2, { 8, 0 }, { 8, 3 }), wall(3, { 0, 3 }, { 8, 3 }),
      wall(4, { 0, 3 }, { 0, 0 }), wall(5, { 4, 0 }, { 4, 3 }),
    },
    openings = {
      { id = 20, kind = "window", host = 1, offset = 2, sill = 1, width = 1.2, height = 1.2 },
      { id = 21, kind = "door", host = 5, offset = 1.5, sill = 0, width = 0.8, height = 2.1 },
      { id = 22, kind = "window", host = 3, offset = 2, sill = 2.5, width = 1, height = 1 },
    },
    floors = { { id = 30, level = 1, boundary = { { -1, -1 }, { 9, -1 }, { 9, 4 }, { -1, 4 } }, type_name = "Slab",
      layers = { { material = "Concreto", thickness = 0.12 } } } },
    roofs = {},
    materials = MATS,
  }
end
local function by(list, field, value)
  local out = {}
  for _, x in ipairs(list) do if x[field] == value then out[#out + 1] = x end end
  return out
end
local function codes(warnings)
  local out = {}
  for _, w in ipairs(warnings) do out[w.code] = (out[w.code] or 0) + 1 end
  return out
end

test("building: two rooms share a matched interzone wall", function()
  local r = building.build(two_rooms())
  eq(r.zones, 2)
  local inter = by(r.surface_list, "condition", "Surface")
  eq(#inter, 2, "one pair")
  eq(inter[1].other, inter[2].name); eq(inter[2].other, inter[1].name)
  near(math.abs(inter[1].vertices[1][1] - inter[2].vertices[1][1]), 0.13, 1e-9, "each on its own face of the wall")
  -- The layers read outside → inside from each side: reversed twins.
  ok(inter[1].construction ~= inter[2].construction, "an asymmetric wall has two constructions")
  local n1, n2 = unit(geom.newell(inter[1].vertices)), unit(geom.newell(inter[2].vertices))
  near(n1[1], -n2[1], 1e-9, "opposite normals")
  eq(#by(r.surface_list, "condition", "Outdoors"), 6 + 2, "6 outside walls and 2 roofs")
  eq(#by(r.surface_list, "condition", "Ground"), 2, "floors on the ground")
  for _, s in ipairs(r.surface_list) do
    if s.type == "Floor" then near(unit(geom.newell(s.vertices))[3], -1, 1e-9, "floor of " .. s.zone.name) end
    if s.type == "Roof" then near(unit(geom.newell(s.vertices))[3], 1, 1e-9, "roof of " .. s.zone.name) end
  end
  near(r.rooms[2].area, 3.87 * 2.87, 1e-9, "the clockwise room's area")
end)

test("building: walls take their type's layers from the side the room is on", function()
  local m = two_rooms()
  local r = building.build(m)
  -- Wall 1 runs (0,0)→(8,0): the rooms lie on its left, the exterior face,
  -- so outside (south) is its last layer: brick first, plaster inside.
  local south = nil
  for _, s in ipairs(r.surface_list) do
    if s.type == "Wall" and s.condition == "Outdoors" and math.abs(s.vertices[1][2] - 0.065) < 1e-9 then south = s end
  end
  ok(south, "the south wall of a room")
  eq(south.construction, "Brick 13 (reversed)")
  local north
  for _, s in ipairs(r.surface_list) do
    if s.type == "Wall" and s.condition == "Outdoors" and math.abs(s.vertices[1][2] - 2.935) < 1e-9 then north = s end
  end
  eq(north.construction, "Brick 13", "wall 3 runs west to east: the rooms lie on its right")
end)

test("building: windows go on outside walls, doors between rooms are left out", function()
  local r = building.build(two_rooms())
  eq(r.windows, 1, "the south window")
  eq(r.doors, 0, "the door between the rooms")
  local c = codes(r.warnings)
  eq(c.interior_opening_skipped, 1)
  eq(c.opening_not_placed, 1, "the window above the room's height")
  local f = r.fenestrations[1]
  eq(f.id, 20)
  local parent = by(r.surface_list, "name", f.parent)[1]
  ok(parent and parent.condition == "Outdoors", "on an outside wall")
  for _, v in ipairs(f.vertices) do near(v[2], 0.065, 1e-9, "on the wall's plane") end
  near(f.vertices[1][1], 1.4, 1e-9, "left edge (offset 2 - 0.6)")
  near(f.vertices[2][3], 1, 1e-9, "sill")
  near(f.vertices[1][3], 2.2, 1e-9, "head")
end)

test("building: an edge facing a shorter room is split at the overlap", function()
  local m = two_rooms()
  -- The east room shrinks to y 0..1.5 (a wall at y = 1.5 closes it).
  m.rooms[2].boundary = { { 4.065, 0.065 }, { 7.935, 0.065 }, { 7.935, 1.435 }, { 4.065, 1.435 } }
  m.walls[#m.walls + 1] = wall(6, { 4, 1.5 }, { 8, 1.5 })
  local r = building.build(m)
  local west_east_face = {}
  for _, s in ipairs(r.surface_list) do
    if s.zone.id == 10 and s.type == "Wall" and math.abs(s.vertices[1][1] - 3.935) < 1e-9 then
      west_east_face[#west_east_face + 1] = s
    end
  end
  eq(#west_east_face >= 2, true, "the west room's east face is split")
  local inter = by(west_east_face, "condition", "Surface")
  eq(#inter, 1, "one interzone piece")
  local ys = { inter[1].vertices[2][2], inter[1].vertices[3][2] }
  table.sort(ys)
  near(ys[1], 0.065, 1e-9); near(ys[2], 1.435, 1e-9)
  local partner = by(r.surface_list, "name", inter[1].other)[1]
  eq(partner.zone.id, 11)
  eq(codes(r.warnings).interzone_unmatched, nil)
end)

test("building: two levels: adiabatic between them, roof on top", function()
  local m = two_rooms()
  m.rooms[#m.rooms + 1] = { id = 12, level = 2, number = "3", name = "Upper", height = 2.8,
    boundary = { { 0.065, 0.065 }, { 7.935, 0.065 }, { 7.935, 2.935 }, { 0.065, 2.935 } } }
  for _, w in ipairs({ wall(41, { 0, 0 }, { 8, 0 }, 2), wall(42, { 8, 0 }, { 8, 3 }, 2),
    wall(43, { 8, 3 }, { 0, 3 }, 2), wall(44, { 0, 3 }, { 0, 0 }, 2) }) do m.walls[#m.walls + 1] = w end
  m.floors[#m.floors + 1] = { id = 31, level = 2, boundary = { { 0, 0 }, { 8, 0 }, { 8, 3 }, { 0, 3 } },
    type_name = "Upper slab", layers = { { material = "Reboco", thickness = 0.03 }, { material = "Concreto", thickness = 0.1 } } }
  local r = building.build(m)
  eq(r.zones, 3)
  for _, s in ipairs(r.surface_list) do
    if s.zone.id == 12 and s.type == "Floor" then
      eq(s.condition, "Adiabatic", "upper floor"); near(s.vertices[1][3], 3, 1e-12)
      eq(s.construction, "Upper slab (reversed)", "bottom layer outside")
    end
    if s.zone.id == 12 and s.type == "Roof" then eq(s.condition, "Outdoors", "upper roof"); near(s.vertices[1][3], 5.8, 1e-12) end
    if s.zone.id ~= 12 and s.type == "Ceiling" then
      eq(s.condition, "Adiabatic", "lower ceiling"); eq(s.construction, "Upper slab", "top layer outside")
    end
  end
  eq(#by(r.surface_list, "type", "Ceiling"), 2)
  eq(codes(r.warnings).roof_default_construction, 1, "no roof element over the upper room")
end)

test("building: problems become warnings with the elements to fix", function()
  local m = two_rooms()
  m.rooms[#m.rooms + 1] = { id = 13, level = 1, number = "9", name = "No height", boundary = m.rooms[1].boundary }
  m.rooms[#m.rooms + 1] = { id = 14, level = 1, number = "8", name = "No boundary", height = 3 }
  m.rooms[#m.rooms + 1] = { id = 15, level = 1, number = "7", name = "Overlap", height = 3,
    boundary = { { 1, 1 }, { 2, 1 }, { 2, 2 }, { 1, 2 } } }
  m.materials = { Reboco = MATS.Reboco, Concreto = MATS.Concreto, Tijolo = { name = "Tijolo" } }
  local r = building.build(m)
  local c = codes(r.warnings)
  eq(c.room_no_height, 1); eq(c.room_no_boundary, 1); eq(c.rooms_overlap, 1); eq(c.no_site_location, 1)
  eq(c.material_defaults, 1)
  for _, w in ipairs(r.warnings) do
    if w.code == "rooms_overlap" then eq(w.elements, { 10, 15 }) end
    if w.code == "material_defaults" then eq(w.material, "Tijolo"); eq(w.elements, { 1, 2, 3, 4, 5 }) end
  end
  m.site = { latitude = 1, longitude = 2, elevation = 3, true_north = 15, utc_offset = -3, place = "Here" }
  eq(codes(building.build(m).warnings).no_site_location, nil)
end)

test("building: settings are checked", function()
  eq(#building.check_settings(building.settings({})), 0, "the defaults")
  local bad = building.check_settings(building.settings({ heating_setpoint = 26, terrain = "Ocean", window_shgc = 1 }))
  eq(#bad, 3)
  ok(bad[1]:find("heating setpoint"), bad[1])
end)

test("building: the IDF holds every part, and names stay unique", function()
  local m = two_rooms()
  m.rooms[2].number, m.rooms[2].name = "1", "West"
  m.site = { latitude = 39.74, longitude = -105.18, elevation = 1829, true_north = 20, utc_offset = -7, place = "Golden, CO" }
  local r = building.build(m)
  local classes = {}
  for _, o in ipairs(r.objects) do classes[o.class] = (classes[o.class] or 0) + 1 end
  for _, c in ipairs({ "Version", "SimulationControl", "Building", "Timestep", "Site:Location", "RunPeriod",
    "GlobalGeometryRules", "Site:GroundTemperature:BuildingSurface", "Material", "Construction", "Zone",
    "BuildingSurface:Detailed", "FenestrationSurface:Detailed", "People", "Lights", "ElectricEquipment",
    "ZoneInfiltration:DesignFlowRate", "ZoneControl:Thermostat", "ThermostatSetpoint:DualSetpoint",
    "ZoneHVAC:IdealLoadsAirSystem", "ZoneHVAC:EquipmentConnections", "ZoneHVAC:EquipmentList", "NodeList",
    "Output:Variable", "Output:Table:SummaryReports", "OutputControl:Table:Style",
    "WindowMaterial:SimpleGlazingSystem" }) do
    ok(classes[c], "an object " .. c)
  end
  eq(classes.Zone, 2); eq(classes["Output:Variable"], 4)
  eq(r.rooms[1].name, "1 West"); eq(r.rooms[2].name, "1 West 2")
  local text = table.concat(idf.write(r.objects))
  ok(text:find("Golden- CO", 1, true), "the place's comma is gone")
  ok(text:find("  20,%s+!%- North Axis {deg}"), "true north as the north axis")
  ok(not text:find("nan") and not text:find("inf,"), "finite numbers")
end)

---------------------------------------------------------------------------
-- Simulation outputs (samples from EnergyPlus 26.2.0 runs of casa_simples.ccad with the
-- Golden, Colorado weather file; the peak tables cut to their first columns)
---------------------------------------------------------------------------
local SAMPLE_CSV = [[
Date/Time,1 SALA IDEAL LOADS:Zone Ideal Loads Supply Air Total Heating Energy [J](RunPeriod),1 SALA IDEAL LOADS:Zone Ideal Loads Supply Air Total Heating Energy [J](Monthly),1 SALA IDEAL LOADS:Zone Ideal Loads Supply Air Total Cooling Energy [J](RunPeriod),1 SALA IDEAL LOADS:Zone Ideal Loads Supply Air Total Cooling Energy [J](Monthly),2 QUARTO IDEAL LOADS:Zone Ideal Loads Supply Air Total Heating Energy [J](RunPeriod),2 QUARTO IDEAL LOADS:Zone Ideal Loads Supply Air Total Heating Energy [J](Monthly),2 QUARTO IDEAL LOADS:Zone Ideal Loads Supply Air Total Cooling Energy [J](RunPeriod),2 QUARTO IDEAL LOADS:Zone Ideal Loads Supply Air Total Cooling Energy [J](Monthly) 
January,,4367128247.794988,,0.0,,3701760671.609264,,0.0 
February,,4466900763.246286,,0.0,,3852794765.3302016,,0.0 
March,,3485610446.6647534,,3040157.88510533,,2929613029.6986246,,793963.391499346 
April,,2024332755.7886972,,8110480.890250977,,1638765453.8461998,,5276611.766927357 
May,,1205750291.5510046,,71245576.24108006,,960669300.8980893,,89447561.8353759 
June,,181187684.48383957,,138761593.1079157,,119597810.92183606,,167551485.755016 
July,,122618052.33108862,,296857065.54780054,,86514407.48314142,,400484000.77649313 
August,,47283578.87255053,,303673201.9627535,,28283931.354223095,,374644055.742122 
September,,476388757.25168633,,114962403.0581902,,353134226.70186716,,152495347.37495288 
October,,1888907101.9543498,,0.0,,1552822439.9278286,,701199.8017820577 
November,,3608696378.0058017,,0.0,,3037133913.582205,,0.0 
December,26690169280.88059,4815365222.935537,936650478.6930965,0.0,22395480139.59822,4134390188.244767,1191394226.444169,0.0 
]]
local SAMPLE_TBL = [[
REPORT:,Sensible Heat Gain Summary
FOR:,Entire Facility
Annual Building Sensible Heat Gain Components

,,HVAC Zone Eq & Other Sensible Air Heating [kWh],HVAC Zone Eq & Other Sensible Air Cooling [kWh],HVAC Terminal Unit Sensible Air Heating [kWh],HVAC Terminal Unit Sensible Air Cooling [kWh]
,1 SALA,7413.869,-242.06,0.000,0.000
,2 QUARTO,6220.921,-313.10,0.000,0.000
,Total Facility,13634.791,-555.16,0.000,0.000


Peak Cooling Sensible Heat Gain Components

,,Time of Peak {TIMESTAMP},HVAC Zone Eq & Other Sensible Air Heating [W],HVAC Zone Eq & Other Sensible Air Cooling [W],HVAC Terminal Unit Sensible Air Heating [W]
,1 SALA,13-JUL-18:00,0.00,-1374.10,0.00
,2 QUARTO,12-JUL-17:19,0.00,-1132.94,0.00
,Total Facility,12-JUL-18:10,0.00,-2453.12,0.00


Peak Heating Sensible Heat Gain Components

,,Time of Peak {TIMESTAMP},HVAC Zone Eq & Other Sensible Air Heating [W],HVAC Zone Eq & Other Sensible Air Cooling [W],HVAC Terminal Unit Sensible Air Heating [W]
,1 SALA,18-DEC-07:00,4873.56,0.00,0.00
,2 QUARTO,18-DEC-07:19,4247.02,0.00,0.00
,Total Facility,18-DEC-07:40,9085.01,0.00,0.00


]]
local SAMPLE_ERR_WARNING = [[
Program Version,EnergyPlus, Version 26.2.0-4bd7a1f26f, YMD=2026.11.21 19:01,
   ** Warning ** Weather file location will be used rather than entered (IDF) Location object.
   **   ~~~   ** ..Location object=SAO PAULO
   **   ~~~   ** ..Weather File Location=Denver Centennial  Golden   Nr CO USA TMY3 WMO#=724666
   **   ~~~   ** ..due to location differences, Latitude difference=[63.24] degrees, Longitude difference=[58.58] degrees.
   **   ~~~   ** ..Time Zone difference=[4.0] hour(s), Elevation difference=[140.66] percent, [1069.00] meters.
   ************* Testing Individual Branch Integrity
   ************* All Branches passed integrity testing
   ************* Testing Individual Supply Air Path Integrity
   ************* All Supply Air Paths passed integrity testing
   ************* Testing Individual Return Air Path Integrity
   ************* All Return Air Paths passed integrity testing
   ************* No node connection errors were found.
   ************* Beginning Simulation
   ************* Simulation Error Summary *************
   ************* EnergyPlus Warmup Error Summary. During Warmup: 0 Warning; 0 Severe Errors.
   ************* EnergyPlus Sizing Error Summary. During Sizing: 0 Warning; 0 Severe Errors.
   ************* EnergyPlus Completed Successfully-- 1 Warning; 0 Severe Errors; Elapsed Time=00hr 00min  2.37sec
]]
local SAMPLE_ERR_FATAL = [[
Program Version,EnergyPlus, Version 26.2.0-4bd7a1f26f, YMD=2026.11.21 19:01,
   **  Fatal  ** OpenWeatherFile: Unexpected End-of-File on EPW Weather file, while reading header information, looking for header=DESIGN CONDITIONS
   ...Summary of Errors that led to program termination:
   ..... Reference severe error count=0
   ..... Last severe error=
   ************* Warning:  Node connection errors not checked - most system input has not been read (see previous warning).
   ************* Fatal error -- final processing.  Program exited before simulations began.  See previous error messages.
   ************* EnergyPlus Warmup Error Summary. During Warmup: 0 Warning; 0 Severe Errors.
   ************* EnergyPlus Sizing Error Summary. During Sizing: 0 Warning; 0 Severe Errors.
   ************* EnergyPlus Terminated--Fatal Error Detected. 0 Warning; 0 Severe Errors; Elapsed Time=00hr 00min  0.09sec
]]

test("results: the version of energyplus --version", function()
  local v, short = results.parse_version("EnergyPlus, Version 26.2.0-4bd7a1f26f\n")
  eq(v, "26.2.0"); eq(short, "26.2")
  v, short = results.parse_version("EnergyPlus Starting\nEnergyPlus, Version 9.6.0-f420c06a69, YMD=2022.01.01 10:00")
  eq(v, "9.6.0"); eq(short, "9.6")
  eq(results.parse_version("energyplus: command not found"), nil)
end)

test("results: zones' heating and cooling energy in eplusout.csv", function()
  for _, text in ipairs({ SAMPLE_CSV, (SAMPLE_CSV:gsub("\n", "\r\n")) }) do
    local r = ok(results.parse_csv(text))
    local sala, quarto = ok(r["1 SALA IDEAL LOADS"], "Sala"), ok(r["2 QUARTO IDEAL LOADS"], "Quarto")
    near(sala.heating.total, 26690169280.88059, 1e-3, "annual heating")
    near(sala.cooling.total, 936650478.6930965, 1e-3, "annual cooling")
    near(quarto.cooling.total, 1191394226.444169, 1e-3)
    eq(#sala.heating.monthly, 12)
    near(sala.heating.monthly[1], 4367128247.794988, 1e-3, "January")
    near(sala.heating.monthly[12], 4815365222.935537, 1e-3, "December (on the RunPeriod row)")
    near(sala.cooling.monthly[1], 0, 0)
    local sum = 0
    for _, x in ipairs(sala.heating.monthly) do sum = sum + x end
    near(sum, sala.heating.total, 1, "the months add up to the year")
    near(sala.heating.total / results.J_PER_KWH, 7413.94, 0.01, "kWh")
  end
  local none, why = results.parse_csv("Date/Time,Site Outdoor Air Drybulb Temperature [C](Hourly)\n 01/01  01:00:00,-5\n")
  eq(none, nil); ok(why:find("no ideal loads"), why)
  eq((results.parse_csv("")), nil, "an empty file")
end)

test("results: a month without a RunPeriod column adds up to the year", function()
  local text = "Date/Time,Z:Zone Ideal Loads Supply Air Total Heating Energy [J](Monthly) \n"
    .. "January,3600000.0 \nFebruary,7200000.0 \n"
  local r = ok(results.parse_csv(text))
  near(r["Z"].heating.total, 10800000, 1e-9)
  near(r["Z"].heating.monthly[3], 0, 0)
  near(r["Z"].cooling.total, 0, 0, "no cooling column")
end)

test("results: zones' peak loads in the Sensible Heat Gain Summary", function()
  local p = ok(results.parse_peaks(SAMPLE_TBL))
  near(p["1 SALA"].heating, 4873.56, 1e-9); near(p["1 SALA"].cooling, 1374.10, 1e-9, "cooling as a positive load")
  near(p["2 QUARTO"].heating, 4247.02, 1e-9); near(p["2 QUARTO"].cooling, 1132.94, 1e-9)
  eq(p["1 SALA"].heating_time, "18-DEC-07:00"); eq(p["1 SALA"].cooling_time, "13-JUL-18:00")
  eq(p["TOTAL FACILITY"], nil, "not a zone")
  eq((results.parse_peaks("REPORT:,Zone Summary\n")), nil, "no such tables")
end)

test("results: eplusout.err of a run with a warning", function()
  local e = results.parse_err(SAMPLE_ERR_WARNING)
  eq(e.warnings, 1); eq(e.severe, 0); eq(e.fatal, 0)
  ok(e.completed, "completed")
  eq(#e.errors, 0)
end)

test("results: eplusout.err of a run that ended in a fatal error", function()
  local e = results.parse_err(SAMPLE_ERR_FATAL:gsub("\n", "\r\n"))
  eq(e.fatal, 1); eq(e.severe, 0)
  ok(not e.completed, "not completed"); ok(e.terminated, "terminated")
  eq(#e.errors, 1); eq(e.errors[1].kind, "Fatal")
  local text = results.error_text(e)
  ok(text:find("^Fatal: OpenWeatherFile: Unexpected End%-of%-File on EPW Weather file"), text)
end)

test("results: severe errors with their continuation lines, the first three kept", function()
  local lines = {}
  for i = 1, 4 do
    lines[#lines + 1] = "   ** Severe  ** GetSurfaceData: problem " .. i
    lines[#lines + 1] = "   **   ~~~   ** ...detail " .. i
  end
  lines[#lines + 1] = "   **  Fatal  ** GetSurfaceData: Errors discovered, program terminates."
  lines[#lines + 1] = "   ************* EnergyPlus Terminated--Fatal Error Detected. 0 Warning; 4 Severe Errors; Elapsed Time=00hr 00min  0.20sec"
  local e = results.parse_err(table.concat(lines, "\n"))
  eq(e.severe, 4); eq(e.fatal, 1); eq(#e.errors, 3)
  eq(e.errors[1].lines, { "GetSurfaceData: problem 1", "...detail 1" })
  eq(results.error_text(e):sub(1, 54), "Severe: GetSurfaceData: problem 1 ...detail 1 | Severe")
end)

test("results: names as EnergyPlus writes them, and rounding", function()
  eq(results.key("1 Sala Ideal Loads"), "1 SALA IDEAL LOADS")
  eq(results.key("2 Área de serviço"), "2 ÁREA DE SERVIçO", "ASCII letters only")
  eq(results.round(7413.9358), 7413.94); eq(results.round(4873.56, 1), 4873.6)
  eq(results.round(-0.001), 0.0)
end)

test("heatmap: equal classes from the lowest value to the highest", function()
  local c = heatmap.classes({ 10, 60, 35 })
  eq(c.n, 5); eq(c.breaks, { 10, 20, 30, 40, 50, 60 }); eq(c.decimals, 0)
  eq(heatmap.class_of(c, 10), 1); eq(heatmap.class_of(c, 19.9), 1); eq(heatmap.class_of(c, 35), 3)
  eq(heatmap.class_of(c, 60), 5, "the highest value falls in the last class")
  local one = heatmap.classes({ 4.2, 4.2 })
  eq(one.n, 1); eq(heatmap.class_of(one, 4.2), 1); eq(heatmap.color_index(1, 1), 3, "one class: the middle color")
  eq(heatmap.color_index(1, 5), 1); eq(heatmap.color_index(5, 5), 5)
  eq(heatmap.classes({}), nil)
  eq(heatmap.classes({ 1.5, 3 }).decimals, 1)
end)

test("heatmap: a room's value by metric, colors", function()
  local room = { heating_kwh_m2 = 12.5, cooling_kwh_m2 = 3 }
  eq(heatmap.value(room, "total"), 15.5); eq(heatmap.value(room, "heating"), 12.5); eq(heatmap.value(room, "cooling"), 3)
  eq(heatmap.value({}, "total"), nil)
  eq(heatmap.hex({ 255, 0, 16 }), "#ff0010")
  ok(heatmap.dark(heatmap.PALETTES.total[5])); ok(not heatmap.dark(heatmap.PALETTES.total[1]))
  for _, m in ipairs(heatmap.METRICS) do eq(#heatmap.PALETTES[m], heatmap.CLASSES, m) end
end)

test("i18n: numbers as each language writes them", function()
  eq(i18n.number(1234567.891, 2, "en"), "1,234,567.89")
  eq(i18n.number(1234567.891, 2, "pt-BR"), "1.234.567,89")
  eq(i18n.number(999, 0, "pt-BR"), "999"); eq(i18n.number(1000, 0, "pt-BR"), "1.000")
  eq(i18n.number(-0.001, 1, "en"), "0.0"); eq(i18n.number(-1500, 0, "en"), "-1,500")
  eq(i18n.number(nil, 0, "en"), "–")
  eq(i18n.texts("xx").title, i18n.texts("en").title, "an unknown language is English")
end)

test("i18n: every language has every text", function()
  local function keys(t, prefix, out)
    for k, v in pairs(t) do
      local name = prefix .. tostring(k)
      out[name] = true
      if type(v) == "table" then keys(v, name .. ".", out) end
    end
    return out
  end
  local en = keys(i18n.texts("en"), "", {})
  for _, lang in ipairs(i18n.LANGUAGES) do
    local other = keys(i18n.texts(lang), "", {})
    for k in pairs(en) do ok(other[k], lang .. " lacks " .. k) end
    for k in pairs(other) do ok(en[k], "en lacks " .. k .. " of " .. lang) end
  end
end)

test("report: axis ends and centroids", function()
  eq({ report.nice_max(3700) }, { 5000, 1000 }); eq({ report.nice_max(0.9) }, { 1, 0.2 })
  eq({ report.nice_max(180) }, { 200, 50 }); eq({ report.nice_max(0) }, { 1, 0.2 })
  eq(report.centroid({ { 0, 0 }, { 4, 0 }, { 4, 2 }, { 0, 2 } }), { 2, 1 })
  eq(report.escape('<a href="x">&</a>'), "&lt;a href=&quot;x&quot;&gt;&amp;&lt;/a&gt;")
end)

test("report: the page holds the results, plans and findings", function()
  local monthly = { heating = {}, cooling = {} }
  for m = 1, 12 do monthly.heating[m] = 100 - m; monthly.cooling[m] = m end
  local html = report.html({
    lang = "pt-BR", project = "Casa <1>",
    results = {
      weather = "x.epw", energyplus = "26.2.0", warnings = 3, severe = 0, stale = true, area_m2 = 30,
      total_heating_kwh = 1500, total_cooling_kwh = 300,
      rooms = {
        { room = 1, name = "1 Sala", area_m2 = 20, heating_kwh = 1000, cooling_kwh = 200, heating_kwh_m2 = 50,
          cooling_kwh_m2 = 10, peak_heating_w = 2500, monthly = monthly },
        { room = 2, name = "2 Quarto", area_m2 = 10, heating_kwh = 500, cooling_kwh = 100, heating_kwh_m2 = 50,
          cooling_kwh_m2 = 10, monthly = monthly },
      },
    },
    levels = { { name = "Térreo", rooms = {
      { id = 1, label = "1 Sala", area = 20, boundary = { { 0, 0 }, { 5, 0 }, { 5, 4 }, { 0, 4 } } },
      { id = 2, label = "2 Quarto", area = 10, boundary = { { 5, 0 }, { 7.5, 0 }, { 7.5, 4 }, { 5, 4 } } },
    } } },
    warnings = {
      { code = "material_defaults", severity = "warning", message = "m", elements = { "Tijolo", "Parede #3" } },
      { code = "unheard_of", severity = "info", message = "n", elements = {} },
    },
    settings = { heating_setpoint = 20, window_shgc = 0.82 },
  })
  ok(html:find("<!DOCTYPE html>", 1, true) == 1)
  ok(html:find("Casa &lt;1&gt;", 1, true), "the project's name, escaped")
  ok(html:find("1.500", 1, true), "the heating total, in Portuguese")
  ok(html:find("desatualizado", 1, true) or html:find("mudou depois", 1, true), "the stale banner")
  ok(html:find("<polygon", 1, true), "the plan")
  ok(html:find("Um material não tem propriedades térmicas", 1, true), "the finding explained")
  ok(html:find("Tijolo, Parede #3", 1, true), "its elements")
  ok(html:find("Outro", 1, true), "an unknown finding still shows")
  ok(html:find("0,82", 1, true), "the assumptions")
  ok(not html:find("<script", 1, true), "no scripts")
  local none = report.html({ lang = "en", warnings = {}, levels = {} })
  ok(none:find("no simulation results yet", 1, true)); ok(none:find("Nothing to fix", 1, true))
end)

function selftest.run()
  local passed, failed = 0, {}
  for _, t in ipairs(tests) do
    local good, err = pcall(t.fn)
    if good then passed = passed + 1 else failed[#failed + 1] = { name = t.name, message = tostring(err) } end
  end
  return { passed = passed, failed = failed }
end

return selftest
