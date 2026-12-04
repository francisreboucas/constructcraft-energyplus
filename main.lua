-- EnergyPlus: export the building as an EnergyPlus model (IDF), check what
-- the export would leave out or guess, and simulate it with EnergyPlus,
-- keeping the results on the rooms. Types of the ccad table:
-- types/ccad.d.lua (see .luarc.json). How the model maps: docs/mapping.md.
local model = require("lib.model")
local building = require("lib.building")
local idf = require("lib.idf")
local results = require("lib.results")

-- The warnings as JSON lists (an empty list stays a list).
local function export_warnings(warnings)
  local out = {}
  for i, w in ipairs(warnings) do
    out[i] = {
      code = w.code, severity = w.severity, message = w.message,
      elements = ccad.array(w.elements or {}), material = w.material,
    }
  end
  return ccad.array(out)
end

local function settings()
  local s = {}
  for k, v in pairs(building.DEFAULT_SETTINGS) do
    local current = ccad.settings[k]
    if current ~= nil then s[k] = current else s[k] = v end
  end
  return s
end

-- The building as EnergyPlus objects, refusing settings that do not make
-- sense and a project without zones.
local function export_model()
  local s = settings()
  local problems = building.check_settings(s)
  if #problems > 0 then error("EnergyPlus settings: " .. table.concat(problems, "; "), 0) end
  local result = building.build(model.read(), s)
  if result.zones == 0 then
    error("nothing to export: the project has no rooms with a boundary and a height", 0)
  end
  return result
end

local function idf_header(version)
  return string.format("EnergyPlus %s model exported from ConstructCraft %s by the %s plugin %s.",
    version, ccad.version or "", ccad.plugin.id, ccad.plugin.version)
end

ccad.command {
  name = "export_idf",
  title = "%export_idf.title%",
  description = "%export_idf.description%",
  kind = "query",
  params = {
    properties = {
      path = {
        type = "string", ui = "save_path", extensions = { "idf" },
        title = "%param.path.title%", description = "%param.path.description%",
      },
    },
    required = { "path" },
  },
  run = function(args)
    local result = export_model()
    ccad.file.write(args.path, idf.write(result.objects, idf_header(building.VERSION)))
    return {
      zones = result.zones,
      surfaces = result.surfaces,
      windows = result.windows,
      doors = result.doors,
      warnings = export_warnings(result.warnings),
    }
  end,
}

ccad.command {
  name = "check",
  title = "%check.title%",
  description = "%check.description%",
  kind = "query",
  run = function()
    local s = settings()
    local result = building.build(model.read(), s)
    local warnings = result.warnings
    for _, problem in ipairs(building.check_settings(s)) do
      warnings[#warnings + 1] = { code = "settings", severity = "warning", message = problem, elements = {} }
    end
    return {
      zones = result.zones,
      surfaces = result.surfaces,
      windows = result.windows,
      doors = result.doors,
      warnings = export_warnings(warnings),
    }
  end,
}

-- What the export makes of the open project, as data: zones, surfaces
-- (type, boundary condition, construction, area, outward normal) and doors
-- and windows.
local function inspect()
  local geom = require("lib.geom")
  local result = building.build(model.read(), settings())
  local zones, surfaces, fenestrations = {}, {}, {}
  local per_zone = {}
  for _, s in ipairs(result.surface_list) do
    local n = geom.newell(s.vertices)
    local len = math.sqrt(n[1] ^ 2 + n[2] ^ 2 + n[3] ^ 2)
    per_zone[s.zone.name] = (per_zone[s.zone.name] or 0) + 1
    surfaces[#surfaces + 1] = {
      name = s.name, zone = s.zone.name, room = s.zone.id, type = s.type, condition = s.condition,
      other = s.other, construction = s.construction, area = len / 2,
      normal = { n[1] / len, n[2] / len, n[3] / len },
    }
  end
  for _, r in ipairs(result.rooms) do
    zones[#zones + 1] = { name = r.name, room = r.id, area = r.area, surfaces = per_zone[r.name] or 0 }
  end
  for _, f in ipairs(result.fenestrations) do
    fenestrations[#fenestrations + 1] = {
      name = f.name, kind = f.kind, parent = f.parent, element = f.id, construction = f.construction,
    }
  end
  return {
    zones = ccad.array(zones), surfaces = ccad.array(surfaces), fenestrations = ccad.array(fenestrations),
    warnings = export_warnings(result.warnings),
  }
end

-- For the plugin's own tests: `ccad plugins test` runs scripts that cannot
-- load the plugin's modules, so the unit tests of the pure modules run here;
-- with `inspect`, it returns what the export makes of the open project.
ccad.command {
  name = "self_test",
  title = "%self_test.title%",
  description = "%self_test.description%",
  kind = "query",
  params = {
    properties = {
      inspect = { type = "boolean", title = "%param.inspect.title%", description = "%param.inspect.description%" },
    },
  },
  run = function(args)
    if args.inspect then return inspect() end
    local selftest = require("lib.selftest")
    local results = selftest.run()
    return { passed = results.passed, failed = ccad.array(results.failed) }
  end,
}

---------------------------------------------------------------------------
-- Simulation: run EnergyPlus (the `energyplus` tool of plugin.toml) on the
-- exported model and keep the zones' results on their rooms.
---------------------------------------------------------------------------

-- EnergyPlus versions this plugin's IDF was checked with (major.minor).
local TESTED = { ["26.2"] = true }
local TESTED_TEXT = "26.2"
local MONTHS = 12

local SETUP_HINT = "Choose the EnergyPlus program (energyplus.exe) in Manage → Plugins → EnergyPlus → External programs, "
  .. "or run ccad with --tool energyplus.energyplus=<path to energyplus.exe>"

-- ccad.process.run, its errors (no permission, no program chosen, a program
-- that cannot start) turned into what to do about them.
local function run_energyplus(request)
  local ok, r = pcall(ccad.process.run, "energyplus", request)
  if not ok then
    local why = tostring(r):gsub("^runtime error: ", ""):gsub("^ccad%.process%.run: ", "")
    error(string.format("EnergyPlus is not configured or could not start. %s. Details: %s", SETUP_HINT, why), 0)
  end
  return r
end

local function file_name(path)
  return (tostring(path):match("([^/\\]+)$")) or tostring(path)
end

-- The last non-empty lines of a program's output, for error messages.
local function tail(text, n)
  local out = {}
  for line in (text or ""):gmatch("[^\r\n]+") do
    if line:find("%S") then out[#out + 1] = line end
  end
  local first = math.max(1, #out - (n or 3) + 1)
  return table.concat(out, " | ", first)
end

local function round(x, d) return results.round(x, d) end

-- What `simulate` and `results` return: the totals and a row per room.
local function summary(project, rooms)
  table.sort(rooms, function(a, b) return a.name < b.name end)
  local rows = {}
  for i, r in ipairs(rooms) do
    rows[i] = {
      room = r.room, name = r.name, area_m2 = r.area_m2,
      heating_kwh = r.heating_kwh, cooling_kwh = r.cooling_kwh,
      heating_kwh_m2 = r.heating_kwh_m2, cooling_kwh_m2 = r.cooling_kwh_m2,
      peak_heating_w = r.peak_heating_w, peak_cooling_w = r.peak_cooling_w,
    }
  end
  local area = project.area_m2 or 0
  local out = {
    weather = project.weather, energyplus = project.energyplus,
    warnings = project.warnings, severe = project.severe, stale = project.stale == true,
    area_m2 = area, total_heating_kwh = project.total_heating_kwh, total_cooling_kwh = project.total_cooling_kwh,
    heating_kwh_m2 = area > 0 and round(project.total_heating_kwh / area) or 0,
    cooling_kwh_m2 = area > 0 and round(project.total_cooling_kwh / area) or 0,
    rooms = ccad.array(rows),
  }
  if out.stale then
    out.message = "The model changed after this simulation: run Simulate again for current results."
  end
  return out
end

ccad.command {
  name = "simulate",
  title = "%simulate.title%",
  description = "%simulate.description%",
  kind = "edit",
  params = {
    properties = {
      weather = {
        type = "string", ui = "open_path", extensions = { "epw" },
        title = "%param.weather.title%", description = "%param.weather.description%",
      },
      report = {
        type = "string", ui = "save_path", extensions = { "htm", "html" },
        title = "%param.report.title%", description = "%param.report.description%",
      },
    },
    required = { "weather" },
  },
  run = function(args)
    local built = export_model()
    local notes = {}

    -- The program's version: the IDF says the version it is written for.
    local v = run_energyplus({ args = { "--version" }, timeout = 60 })
    local version, short = results.parse_version((v.stdout or "") .. "\n" .. (v.stderr or ""))
    local idf_version = building.VERSION
    if not version then
      version = "unknown"
      notes[#notes + 1] = "could not read the EnergyPlus version (energyplus --version); the model says "
        .. building.VERSION
    else
      if short ~= building.VERSION then
        idf_version = short
        for _, o in ipairs(built.objects) do
          if o.class == "Version" then o.fields[1][1] = short end
        end
      end
      if not TESTED[short] then
        notes[#notes + 1] = string.format(
          "EnergyPlus %s was not tested with this plugin (tested: %s); the model was written for %s, its Version set to %s",
          version, TESTED_TEXT, building.VERSION, short)
      end
    end

    local r = run_energyplus({
      args = { "-w", "in.epw", "-r", "in.idf" },
      files = { ["in.idf"] = table.concat(idf.write(built.objects, idf_header(idf_version))) },
      copy = { ["in.epw"] = args.weather },
      outputs = { "eplusout.err", "eplusout.csv", "eplustbl.csv", "eplustbl.htm" },
      timeout = 3600,
    })
    if r.timed_out then error("EnergyPlus did not finish within an hour and was stopped", 0) end
    local err_text = r.files["eplusout.err"]
    if not err_text then
      error(string.format("EnergyPlus stopped (exit code %s) without writing eplusout.err: %s",
        tostring(r.code), tail((r.stderr or "") .. "\n" .. (r.stdout or ""))), 0)
    end
    local err = results.parse_err(err_text)
    if err.fatal > 0 or r.code ~= 0 then
      local detail = results.error_text(err)
      if detail == "" then detail = tail((r.stderr or "") .. "\n" .. (r.stdout or "")) end
      error(string.format("EnergyPlus failed (exit code %s; %d severe, %d fatal errors): %s",
        tostring(r.code), err.severe, err.fatal, detail), 0)
    end

    local csv = r.files["eplusout.csv"]
    if not csv then
      error("EnergyPlus ran but wrote no eplusout.csv: ReadVarsESO (in the PostProcess folder next to "
        .. "energyplus) did not run; check the EnergyPlus installation", 0)
    end
    local energy, why = results.parse_csv(csv)
    if not energy then error("eplusout.csv: " .. why, 0) end
    local peaks = r.files["eplustbl.csv"] and results.parse_peaks(r.files["eplustbl.csv"]) or nil
    if not peaks then notes[#notes + 1] = "no peak loads: the Sensible Heat Gain Summary was not found in eplustbl.csv" end

    -- One entry per zone, stored on its room.
    local rooms, keep = {}, {}
    local total_h, total_c, total_area = 0, 0, 0
    for _, zone in ipairs(built.rooms) do
      local e = energy[results.key(zone.name .. " Ideal Loads")]
      if not e then error(string.format("eplusout.csv has no results for the zone \"%s\"", zone.name), 0) end
      local area = round(zone.area)
      local h, c = round(e.heating.total / results.J_PER_KWH), round(e.cooling.total / results.J_PER_KWH)
      local monthly = { heating = {}, cooling = {} }
      for m = 1, MONTHS do
        monthly.heating[m] = round(e.heating.monthly[m] / results.J_PER_KWH)
        monthly.cooling[m] = round(e.cooling.monthly[m] / results.J_PER_KWH)
      end
      local peak = peaks and peaks[results.key(zone.name)] or {}
      local data = {
        zone = zone.name, area_m2 = area,
        heating_kwh = h, cooling_kwh = c,
        heating_kwh_m2 = round(h / area), cooling_kwh_m2 = round(c / area),
        monthly = { heating = ccad.array(monthly.heating), cooling = ccad.array(monthly.cooling) },
        peak_heating_w = peak.heating and round(peak.heating, 1) or nil,
        peak_cooling_w = peak.cooling and round(peak.cooling, 1) or nil,
      }
      ccad.data.set(zone.id, data)
      keep[zone.id] = true
      total_h, total_c, total_area = total_h + h, total_c + c, total_area + data.area_m2
      rooms[#rooms + 1] = {
        room = zone.id, name = zone.name, area_m2 = data.area_m2, heating_kwh = h, cooling_kwh = c,
        heating_kwh_m2 = data.heating_kwh_m2, cooling_kwh_m2 = data.cooling_kwh_m2,
        peak_heating_w = data.peak_heating_w, peak_cooling_w = data.peak_cooling_w,
      }
    end
    -- Results of rooms that are no longer zones go.
    for _, id in ipairs(ccad.data.list().elements or {}) do
      if not keep[id] then ccad.data.set(id, nil) end
    end
    local project = {
      weather = file_name(args.weather), energyplus = version,
      warnings = err.warnings, severe = err.severe, rooms = #rooms,
      total_heating_kwh = round(total_h), total_cooling_kwh = round(total_c), area_m2 = round(total_area),
      stale = false, settings = settings(),
    }
    ccad.data.set(nil, project)

    if args.report then
      if r.files["eplustbl.htm"] then
        ccad.file.write(args.report, r.files["eplustbl.htm"])
      else
        notes[#notes + 1] = "EnergyPlus wrote no eplustbl.htm: no report was saved"
      end
    end

    local out = summary(project, rooms)
    if #notes > 0 then out.notes = ccad.array(notes) end
    return out
  end,
}

ccad.command {
  name = "results",
  title = "%results.title%",
  description = "%results.description%",
  kind = "query",
  run = function()
    local project = ccad.data.get(nil)
    if type(project) ~= "table" then
      return {
        message = "No EnergyPlus results in this project: run Simulate (energyplus__simulate) with a weather file first.",
        rooms = ccad.array({}),
      }
    end
    local rooms = {}
    for _, id in ipairs(ccad.data.list().elements or {}) do
      local d = ccad.data.get(id)
      if type(d) == "table" then
        rooms[#rooms + 1] = {
          room = id, name = d.zone, area_m2 = d.area_m2, heating_kwh = d.heating_kwh, cooling_kwh = d.cooling_kwh,
          heating_kwh_m2 = d.heating_kwh_m2, cooling_kwh_m2 = d.cooling_kwh_m2,
          peak_heating_w = d.peak_heating_w, peak_cooling_w = d.peak_cooling_w,
        }
      end
    end
    return summary(project, rooms)
  end,
}

---------------------------------------------------------------------------
-- Seeing the results: the report (an HTML page) and the heat map (the
-- rooms of a plan colored by their energy, with a legend).
---------------------------------------------------------------------------

local heatmap = require("lib.heatmap")
local i18n = require("lib.i18n")

local function language()
  local lang = ccad.settings.language
  if type(lang) == "string" and i18n.valid(lang) then return lang end
  return "en"
end

-- What the simulation stored, with each room's monthly values; nil before
-- a simulation.
local function stored_results()
  local project = ccad.data.get(nil)
  if type(project) ~= "table" then return nil end
  local rooms = {}
  for _, id in ipairs(ccad.data.list().elements or {}) do
    local d = ccad.data.get(id)
    if type(d) == "table" and d.zone then
      rooms[#rooms + 1] = {
        room = id, name = d.zone, area_m2 = d.area_m2, heating_kwh = d.heating_kwh, cooling_kwh = d.cooling_kwh,
        heating_kwh_m2 = d.heating_kwh_m2, cooling_kwh_m2 = d.cooling_kwh_m2,
        peak_heating_w = d.peak_heating_w, peak_cooling_w = d.peak_cooling_w, monthly = d.monthly,
      }
    end
  end
  local out = summary(project, rooms)
  for i, r in ipairs(out.rooms) do
    for _, full in ipairs(rooms) do
      if full.room == r.room then out.rooms[i].monthly = full.monthly end
    end
  end
  out.settings = project.settings
  return out
end

local function room_label(room)
  local number, name = room.number or "", room.name or ""
  if number ~= "" and name ~= "" then return number .. " " .. name end
  if name ~= "" then return name end
  if number ~= "" then return number end
  return "#" .. tostring(room.id)
end

-- How a person reads an element id: "1 Living room", "Wall #12 (Brick 15)".
local function element_labeler(m, lang)
  local t = i18n.texts(lang)
  local rooms = {}
  for _, r in ipairs(m.rooms) do rooms[r.id] = r end
  local cache = {}
  return function(id)
    if cache[id] then return cache[id] end
    local label
    if rooms[id] then
      label = room_label(rooms[id])
    else
      local e = ccad.try("element_get", { id = id })
      if e then
        local category = t.categories[e.category] or e.category or ""
        local ty = type(e.type) == "table" and e.type.name or nil
        label = string.format("%s #%d%s", category, id, ty and (" (" .. ty .. ")") or "")
      else
        label = "#" .. tostring(id)
      end
    end
    cache[id] = label
    return label
  end
end

ccad.command {
  name = "report",
  title = "%report.title%",
  description = "%report.description%",
  kind = "query",
  params = {
    properties = {
      path = {
        type = "string", ui = "save_path", extensions = { "html", "htm" },
        title = "%param.report_path.title%", description = "%param.report_path.description%",
      },
    },
    required = { "path" },
  },
  run = function(args)
    local lang = language()
    local m = model.read()
    local s = settings()
    local built = building.build(m, s)
    local warnings = built.warnings
    for _, problem in ipairs(building.check_settings(s)) do
      warnings[#warnings + 1] = { code = "settings", severity = "warning", message = problem, elements = {} }
    end
    local label = element_labeler(m, lang)
    local readable = {}
    for i, w in ipairs(warnings) do
      local els = {}
      for j, id in ipairs(w.elements or {}) do els[j] = label(id) end
      if w.material then table.insert(els, 1, w.material) end
      readable[i] = { code = w.code, severity = w.severity, message = w.message, elements = els }
    end

    local levels = {}
    for _, l in ipairs(m.levels) do
      local rooms = {}
      for _, r in ipairs(m.rooms) do
        if r.level == l.id and type(r.boundary) == "table" and #r.boundary >= 3 then
          rooms[#rooms + 1] = { id = r.id, label = room_label(r), area = r.area, boundary = r.boundary }
        end
      end
      levels[#levels + 1] = { name = l.name, elevation = l.elevation, rooms = rooms }
    end
    table.sort(levels, function(a, b) return (a.elevation or 0) < (b.elevation or 0) end)

    local results_now = stored_results()
    local html = require("lib.report").html({
      lang = lang, project = m.project.name, results = results_now, levels = levels,
      warnings = readable, settings = results_now and results_now.settings or s,
    })
    ccad.file.write(args.path, html)
    return {
      path = args.path,
      simulated = results_now ~= nil,
      stale = results_now and results_now.stale or nil,
      rooms = results_now and #results_now.rooms or 0,
      warnings = #readable,
    }
  end,
}

-- The heat map's elements in a view are those of its own types: the filled
-- region types "EnergyPlus <metric> <n>" and the text type "EnergyPlus legend".
local HEATMAP_PREFIX = "EnergyPlus "
local LEGEND_TYPE = "EnergyPlus legend"

local function types_named(category, pred)
  local out = {}
  for _, ty in ipairs(ccad.run("types_list", { category = category })) do
    if pred(ty.name) then out[#out + 1] = ty end
  end
  return out
end

local function heatmap_region_types()
  return types_named("filledregion", function(name)
    return name:sub(1, #HEATMAP_PREFIX) == HEATMAP_PREFIX and name:match("^EnergyPlus %a+ %d$") ~= nil
  end)
end

-- The heat map's elements in `view` (every view when nil).
local function heatmap_elements(view)
  local ids = {}
  local types = heatmap_region_types()
  for _, ty in ipairs(types_named("text", function(name) return name == LEGEND_TYPE end)) do types[#types + 1] = ty end
  for _, ty in ipairs(types) do
    for _, e in ipairs(ccad.run("elements_list", { type = ty.id, view = view })) do ids[#ids + 1] = e.id end
  end
  return ids
end

local function remove_heatmap(view)
  local ids = heatmap_elements(view)
  if #ids > 0 then ccad.run("elements_delete", { ids = ids }) end
  return #ids
end

local function region_type(metric, index)
  local name = string.format("EnergyPlus %s %d", metric, index)
  for _, ty in ipairs(types_named("filledregion", function(n) return n == name end)) do return ty.id end
  return ccad.run("filled_region_type_create", {
    name = name, foreground = "none", background = "solid",
    background_color = heatmap.PALETTES[metric][index],
  }).id
end

local function legend_type()
  for _, ty in ipairs(types_named("text", function(n) return n == LEGEND_TYPE end)) do return ty.id end
  local base
  for _, ty in ipairs(ccad.run("types_list", { category = "text" })) do
    if ty.default or not base then base = ty end
    if ty.default then break end
  end
  if not base then return nil end
  return ccad.run("type_duplicate", { type = base.id, name = LEGEND_TYPE }).id
end

local function lines_of(points)
  local curves = {}
  for i = 1, #points do
    curves[i] = { kind = "line", start = points[i], ["end"] = points[i % #points + 1] }
  end
  return curves
end

local HEATMAP_TRANSPARENCY = 0.3

ccad.command {
  name = "heatmap",
  title = "%heatmap.title%",
  description = "%heatmap.description%",
  kind = "edit",
  params = {
    properties = {
      view = { type = "integer", ui = "view", title = "%param.view.title%", description = "%param.view.description%" },
      metric = {
        type = "string", enum = heatmap.METRICS, default = "total",
        enum_labels = { "%metric.total%", "%metric.heating%", "%metric.cooling%" },
        title = "%param.metric.title%", description = "%param.metric.description%",
      },
    },
    required = { "view" },
  },
  run = function(args)
    local metric = args.metric or "total"
    if not heatmap.valid_metric(metric) then
      error("metric: one of total, heating, cooling", 0)
    end
    local view = ccad.run("view_get", { view = args.view })
    if view.category ~= "floor_plan" and view.category ~= "ceiling_plan" then
      error("the heat map is drawn in a floor plan: choose a floor plan view", 0)
    end
    local level = view.params and view.params.level
    local project = ccad.data.get(nil)
    if type(project) ~= "table" then
      error("No EnergyPlus results in this project: run Simulate (energyplus__simulate) with a weather file first.", 0)
    end

    -- The classes over every room of the project, so a color means the same
    -- on every level (and in the report).
    local values, by_room = {}, {}
    for _, id in ipairs(ccad.data.list().elements or {}) do
      local d = ccad.data.get(id)
      if type(d) == "table" and d.zone then
        local v = heatmap.value(d, metric)
        if v then values[#values + 1] = v; by_room[id] = v end
      end
    end
    local classes = heatmap.classes(values)
    if not classes then error("the stored results have no rooms", 0) end

    local removed = remove_heatmap(view.id)
    local m = model.read()
    local ids, regions, colored = {}, {}, {}
    local minx, miny, maxx, maxy
    for _, r in ipairs(m.rooms) do
      local v = by_room[r.id]
      if r.level == level and v and type(r.boundary) == "table" and #r.boundary >= 3 then
        local k = heatmap.class_of(classes, v)
        local ty = region_type(metric, heatmap.color_index(k, classes.n))
        local region = ccad.run("filled_region_create", {
          view = view.id, type = ty, boundary = "none", curves = lines_of(r.boundary),
        })
        ids[#ids + 1] = region.id
        regions[#regions + 1] = region.id
        colored[#colored + 1] = { room = r.id, name = room_label(r), value = round(v, 1), class = k }
        for _, p in ipairs(r.boundary) do
          minx = math.min(minx or p[1], p[1]); maxx = math.max(maxx or p[1], p[1])
          miny = math.min(miny or p[2], p[2]); maxy = math.max(maxy or p[2], p[2])
        end
      end
    end
    if #ids == 0 then
      error("no room of this view's level has results: simulate first, or choose the plan of another level", 0)
    end

    -- The legend, right of the rooms: a title and a swatch per class, sized
    -- for the view's scale (texts are 2.5 mm high on paper).
    local lang = language()
    local t = i18n.texts(lang)
    local scale = tonumber(view.scale) or 100
    local th = 0.0025 * scale
    local pitch = th * 2.2
    local x = maxx + th * 6
    local top = maxy
    local text_type = legend_type()
    local function text(pos, s)
      local e = ccad.run("text_create", { view = view.id, position = pos, text = s, type = text_type })
      ids[#ids + 1] = e.id
    end
    local title = t.legend[metric]
    if project.stale then title = title .. "\n(" .. t.stale_short .. ")" end
    text({ x, top }, "EnergyPlus — " .. title)
    local lines_down = project.stale and 2 or 1
    local d = classes.decimals
    for k = classes.n, 1, -1 do
      local row = lines_down + (classes.n - k) + 0.6
      local y = top - row * pitch
      local w, h = th * 3, th * 1.5
      local swatch = ccad.run("filled_region_create", {
        view = view.id, type = region_type(metric, heatmap.color_index(k, classes.n)), boundary = "thin",
        curves = lines_of({ { x, y }, { x + w, y }, { x + w, y - h }, { x, y - h } }),
      })
      ids[#ids + 1] = swatch.id
      regions[#regions + 1] = swatch.id
      local range = classes.n == 1 and i18n.number(classes.lo, d, lang)
        or (i18n.number(classes.breaks[k], d, lang) .. " – " .. i18n.number(classes.breaks[k + 1], d, lang))
      text({ x + w + th, y - h * 0.05 }, range)
    end

    ccad.run("element_override_set", { ids = regions, view = view.id, overrides = { transparency = HEATMAP_TRANSPARENCY } })

    table.sort(colored, function(a, b) return a.value > b.value end)
    return {
      view = view.id, metric = metric, rooms = ccad.array(colored), removed = removed,
      classes = ccad.array((function()
        local out = {}
        for k = 1, classes.n do
          out[k] = { from = round(classes.breaks[k], 1), to = round(classes.breaks[k + 1], 1),
            color = heatmap.hex(heatmap.color(metric, k, classes.n)) }
        end
        return out
      end)()),
      stale = project.stale == true,
    }
  end,
}

ccad.command {
  name = "heatmap_clear",
  title = "%heatmap_clear.title%",
  description = "%heatmap_clear.description%",
  kind = "edit",
  params = {
    properties = {
      view = { type = "integer", ui = "view", title = "%param.view.title%", description = "%param.clear_view.description%" },
    },
  },
  run = function(args)
    return { removed = remove_heatmap(args.view) }
  end,
}

ccad.command {
  name = "clear_results",
  title = "%clear_results.title%",
  description = "%clear_results.description%",
  kind = "edit",
  run = function()
    local list = ccad.data.list()
    local removed = 0
    for _, id in ipairs(list.elements or {}) do
      ccad.data.set(id, nil)
      removed = removed + 1
    end
    if list.project then ccad.data.set(nil, nil) end
    return { rooms = removed, project = list.project == true, heatmap = remove_heatmap(nil) }
  end,
}

-- Results go stale when the model changes after a simulation, except by this
-- plugin's own commands. After undo and redo handlers may not edit, and undo
-- brings the plugin's data back in step with the model anyway.
ccad.on("model_changed", function(e)
  local command = e.command or ""
  if command:find("^energyplus__") or command == "undo" or command == "redo" then return end
  local touched = e.other or #(e.added or {}) > 0 or #(e.modified or {}) > 0 or #(e.removed or {}) > 0
  if not touched then return end
  local project = ccad.data.get(nil)
  if type(project) ~= "table" or project.stale then return end
  project.stale = true
  ccad.data.set(nil, project)
end)
