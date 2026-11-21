-- Simulation tests: energyplus__simulate runs EnergyPlus, so they need the
-- program:
--   ccad plugins test . --tool energyplus.energyplus=<path to energyplus.exe>
-- Without --tool, the simulation tests print SKIP and pass, and the last
-- test checks that simulate says how to choose the program. GOLDEN is the
-- weather file of EnergyPlus's WeatherData folder; edit it for another
-- installation (a test whose weather file is missing prints SKIP too).
local t = ccad.test

local GOLDEN = "D:/EnergyPlus-26.2.0-4bd7a1f26f-Windows-x86_64/WeatherData/USA_CO_Golden-NREL.724666_TMY3.epw"
-- Not a weather file: written by the tests (relative to the folder `ccad`
-- runs in; *.epw is in .gitignore).
local NOT_WEATHER = "energyplus-test-not-weather.epw"

local function data(element)
  return ccad.run("plugin_data_get", { plugin = "energyplus", element = element })
end
local function data_list() return ccad.run("plugin_data_list", { plugin = "energyplus" }) end

-- Two rooms, 0..5 and 5..9 × 0..6, a wall between them and a window in the
-- south wall of the second (its name has accents: EnergyPlus upper-cases
-- ASCII letters only).
local function house()
  local p = { { 0, 0 }, { 0, 6 }, { 9, 6 }, { 9, 0 } }
  local walls = {}
  for i = 1, 4 do
    walls[i] = ccad.run("wall_create", { start = p[i], ["end"] = p[i % 4 + 1], height = 3 }).id
  end
  ccad.run("wall_create", { start = { 5, 0 }, ["end"] = { 5, 6 }, height = 3 })
  local a = ccad.run("room_create", { point = { 2, 3 }, name = "Sala", number = "1" }).id
  local b = ccad.run("room_create", { point = { 7, 3 }, name = "Área de serviço", number = "2" }).id
  ccad.run("window_create", { wall = walls[4], offset = 2 })
  return a, b
end

-- energyplus__simulate, or nil when EnergyPlus or the weather file is not
-- there (the test is then skipped).
local function simulate(args)
  local r, err = ccad.try("energyplus__simulate", args)
  if r then return r end
  if err.message:find("EnergyPlus is not configured", 1, true) then
    print("SKIP: EnergyPlus is not configured (give --tool energyplus.energyplus=<path to energyplus.exe>)")
    return nil
  end
  if err.code == "invalid_arguments" and err.message:find("weather", 1, true) then
    print("SKIP: the weather file is missing: " .. GOLDEN .. " (" .. err.message .. ")")
    return nil
  end
  error(err.message, 0)
end

local function sum(list)
  local s = 0
  for _, v in ipairs(list) do s = s + v end
  return s
end

local function write_not_weather()
  ccad.run("fill_pattern_export", { path = NOT_WEATHER })
end

function test_simulate_keeps_results_on_the_rooms()
  local a, b = house()
  local r = simulate({ weather = GOLDEN })
  if not r then return end
  t.eq(r.weather, "USA_CO_Golden-NREL.724666_TMY3.epw")
  t.ok(r.energyplus:match("^%d+%.%d+"), "the EnergyPlus version: " .. tostring(r.energyplus))
  t.eq(r.severe, 0, "severe errors")
  t.eq(r.stale, false)
  t.eq(#r.rooms, 2, "a row per room")
  t.eq(data_list().elements, { a, b }, "results on both rooms")

  local heating, cooling, area = 0, 0, 0
  for _, id in ipairs({ a, b }) do
    local d = data(id)
    local room = ccad.run("element_get", { id = id })
    t.near(d.area_m2, room.derived.area, 0.01, "zone area = room area")
    t.ok(d.heating_kwh > 0, "Golden needs heating: " .. d.zone)
    t.ok(d.cooling_kwh >= 0, "cooling")
    t.eq(#d.monthly.heating, 12); t.eq(#d.monthly.cooling, 12)
    t.near(sum(d.monthly.heating), d.heating_kwh, 0.1, "the months add up to the year (heating)")
    t.near(sum(d.monthly.cooling), d.cooling_kwh, 0.1, "the months add up to the year (cooling)")
    t.ok(d.monthly.heating[1] > d.monthly.heating[7], "more heating in January than in July")
    t.near(d.heating_kwh_m2, d.heating_kwh / d.area_m2, 0.01)
    t.ok(d.peak_heating_w > 0, "a peak heating load")
    t.ok(d.peak_cooling_w ~= nil, "a peak cooling load")
    heating, cooling, area = heating + d.heating_kwh, cooling + d.cooling_kwh, area + d.area_m2
  end
  t.eq(data(a).zone, "1 Sala"); t.eq(data(b).zone, "2 Área de serviço")
  -- kWh per m² and year: an uninsulated house with single glazing in Golden, Colorado.
  local per_m2 = heating / area
  t.ok(per_m2 > 50 and per_m2 < 600, "heating per m² is plausible: " .. per_m2)

  local p = data(nil)
  t.near(p.total_heating_kwh, heating, 0.01, "total heating = sum of the rooms")
  t.near(p.total_cooling_kwh, cooling, 0.01, "total cooling = sum of the rooms")
  t.near(p.area_m2, area, 0.01)
  t.eq(p.rooms, 2); t.eq(p.stale, false); t.eq(p.severe, 0)
  t.eq(p.weather, r.weather); t.eq(p.energyplus, r.energyplus)
  t.near(r.total_heating_kwh, heating, 0.01); t.near(r.total_cooling_kwh, cooling, 0.01)

  -- `results` gives back what simulate returned.
  local q = ccad.run("energyplus__results", {})
  for _, k in ipairs({ "weather", "energyplus", "warnings", "severe", "stale", "area_m2",
    "total_heating_kwh", "total_cooling_kwh", "heating_kwh_m2", "cooling_kwh_m2", "rooms" }) do
    t.eq(q[k], r[k], "results: " .. k)
  end
end

function test_a_change_marks_results_stale_and_clear_removes_them()
  house()
  local r = simulate({ weather = GOLDEN })
  if not r then return end
  -- Queries and the plugin's own commands do not.
  ccad.run("energyplus__check", {})
  t.eq(ccad.run("energyplus__results", {}).stale, false)
  ccad.run("wall_create", { start = { 12, 0 }, ["end"] = { 15, 0 } })
  local q = ccad.run("energyplus__results", {})
  t.eq(q.stale, true, "stale after a wall was drawn")
  t.ok(q.message, "says so")
  t.eq(data(nil).stale, true)
  -- A new simulation is current again.
  t.eq(simulate({ weather = GOLDEN }).stale, false)
  t.eq(ccad.run("energyplus__results", {}).stale, false)

  local c = ccad.run("energyplus__clear_results", {})
  t.eq(c.rooms, 2); t.eq(c.project, true)
  t.eq(data_list(), { project = false, elements = {} }, "nothing left")
  local none = ccad.run("energyplus__results", {})
  t.ok(none.message:find("No EnergyPlus results", 1, true), "results says there are none")
  t.eq(#none.rooms, 0)
end

function test_a_fatal_error_fails_and_keeps_nothing()
  house()
  write_not_weather()
  local good, err = pcall(simulate, { weather = NOT_WEATHER })
  if good then
    t.eq(err, nil, "simulate should have failed")
    return -- skipped: EnergyPlus not configured
  end
  err = tostring(err)
  t.ok(err:find("EnergyPlus failed", 1, true), err)
  t.ok(err:find("Fatal: ", 1, true), "the fatal message is quoted: " .. err)
  t.ok(err:find("Weather", 1, true) or err:find("EPW", 1, true), "it names the weather file: " .. err)
  t.eq(data_list(), { project = false, elements = {} }, "nothing kept")
end

function test_without_energyplus_simulate_says_how_to_configure_it()
  house()
  write_not_weather()
  local r, err = ccad.try("energyplus__simulate", { weather = NOT_WEATHER })
  t.eq(r, nil, "simulate fails either way (the weather file is not one)")
  if not err.message:find("EnergyPlus is not configured", 1, true) then
    print("SKIP: EnergyPlus is configured (run `ccad plugins test` without --tool to check this message)")
    return
  end
  t.ok(err.message:find("Manage → Plugins → EnergyPlus → External programs", 1, true), err.message)
  t.ok(err.message:find("--tool energyplus.energyplus=", 1, true), err.message)
  t.eq(data_list(), { project = false, elements = {} }, "nothing kept")
end
