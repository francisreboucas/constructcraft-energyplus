-- The report and the heat map, over results stored by hand (as Simulate
-- stores them), so they run without EnergyPlus.
local t = ccad.test

-- Two rooms, 0..5 and 5..9 × 0..6, with results: the first needs more.
local function house_with_results(stale)
  local p = { { 0, 0 }, { 0, 6 }, { 9, 6 }, { 9, 0 } }
  for i = 1, 4 do ccad.run("wall_create", { start = p[i], ["end"] = p[i % 4 + 1], height = 3 }) end
  ccad.run("wall_create", { start = { 5, 0 }, ["end"] = { 5, 6 }, height = 3 })
  local a = ccad.run("room_create", { point = { 2, 3 }, name = "Sala", number = "1" }).id
  local b = ccad.run("room_create", { point = { 7, 3 }, name = "Quarto", number = "2" }).id
  local twelve = function(v) local out = {} for m = 1, 12 do out[m] = v end return out end
  local function store(id, zone, area, h, c)
    ccad.run("plugin_data_set", { plugin = "energyplus", element = id, data = {
      zone = zone, area_m2 = area, heating_kwh = h * area, cooling_kwh = c * area,
      heating_kwh_m2 = h, cooling_kwh_m2 = c, peak_heating_w = 1000, peak_cooling_w = 500,
      monthly = { heating = twelve(h * area / 12), cooling = twelve(c * area / 12) },
    } })
  end
  store(a, "1 Sala", 28.4, 80, 20)
  store(b, "2 Quarto", 22.2, 30, 10)
  ccad.run("plugin_data_set", { plugin = "energyplus", data = {
    weather = "x.epw", energyplus = "26.2.0", warnings = 0, severe = 0, rooms = 2,
    total_heating_kwh = 80 * 28.4 + 30 * 22.2, total_cooling_kwh = 20 * 28.4 + 10 * 22.2, area_m2 = 50.6,
    stale = stale == true,
  } })
  return a, b
end

local function plan()
  for _, v in ipairs(ccad.run("views_list", {})) do
    if v.category == "floor_plan" then return v.id end
  end
end

function test_the_heat_map_colors_the_rooms_and_redraws_in_place()
  local a, b = house_with_results()
  local view = plan()
  -- (Storing the results by hand may have marked them stale already.)
  local stale_before = ccad.run("energyplus__results", {}).stale
  local r = ccad.run("energyplus__heatmap", { view = view })
  t.eq(#r.rooms, 2)
  t.eq(r.rooms[1].room, a, "the room needing the most first")
  t.eq(r.rooms[1].class, 5); t.eq(r.rooms[2].class, 1)
  t.eq(r.removed, 0)
  local regions = ccad.run("elements_list", { category = "filledregion", view = view })
  t.eq(#regions, 2 + 5, "a region per room and a swatch per class")
  local texts = ccad.run("elements_list", { category = "text", view = view })
  t.eq(#texts, 1 + 5, "the legend's title and ranges")
  -- Drawing it again replaces it.
  local again = ccad.run("energyplus__heatmap", { view = view, metric = "cooling" })
  t.eq(again.removed, 13, "7 regions and 6 texts")
  t.eq(#ccad.run("elements_list", { category = "filledregion", view = view }), 7)
  -- Its own edits do not make the results stale.
  t.eq(ccad.run("energyplus__results", {}).stale, stale_before)
  t.eq(ccad.run("energyplus__heatmap_clear", {}).removed, 13)
  t.eq(#ccad.run("elements_list", { category = "filledregion", view = view }), 0)
  local _ = b
end

function test_clear_results_removes_the_heat_map()
  house_with_results()
  ccad.run("energyplus__heatmap", { view = plan() })
  t.eq(ccad.run("energyplus__clear_results", {}).heatmap, 13)
  t.eq(#ccad.run("elements_list", { category = "filledregion" }), 0)
end

function test_the_heat_map_needs_results_and_a_plan()
  local p = { { 0, 0 }, { 0, 6 }, { 5, 6 }, { 5, 0 } }
  for i = 1, 4 do ccad.run("wall_create", { start = p[i], ["end"] = p[i % 4 + 1], height = 3 }) end
  ccad.run("room_create", { point = { 2, 3 }, name = "Sala" })
  t.fails(function() ccad.run("energyplus__heatmap", { view = plan() }) end, "run Simulate")
  local three
  for _, v in ipairs(ccad.run("views_list", {})) do if v.category == "three_d" then three = v.id end end
  t.fails(function() ccad.run("energyplus__heatmap", { view = three }) end, "floor plan")
end
