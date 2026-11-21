-- EnergyPlus: export the building as an EnergyPlus model (IDF) and check
-- what the export would leave out or guess. Types of the ccad table:
-- types/ccad.d.lua (see .luarc.json). How the model maps: docs/mapping.md.
local model = require("lib.model")
local building = require("lib.building")
local idf = require("lib.idf")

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
    local s = settings()
    local problems = building.check_settings(s)
    if #problems > 0 then error("EnergyPlus settings: " .. table.concat(problems, "; "), 0) end
    local result = building.build(model.read(), s)
    if result.zones == 0 then
      error("nothing to export: the project has no rooms with a boundary and a height", 0)
    end
    local header = string.format("EnergyPlus %s model exported from ConstructCraft %s by the %s plugin %s.",
      building.VERSION, ccad.version or "", ccad.plugin.id, ccad.plugin.version)
    ccad.file.write(args.path, idf.write(result.objects, header))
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
