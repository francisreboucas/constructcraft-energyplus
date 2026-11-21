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
      stale = false,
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
    return { rooms = removed, project = list.project == true }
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
