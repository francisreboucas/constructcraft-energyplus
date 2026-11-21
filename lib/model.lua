-- Read the building model from the session into plain tables (the input of
-- lib/building.lua). Only elements standing at the end of the last phase,
-- in the main model or a primary design option, are read.
local expr = require("lib.expr")

local model = {}

local function null(v) return v == nil or v == ccad.null end
local function val(v) if null(v) then return nil end return v end

-- Each element of `category`, as element_get gives it.
local function elements(category)
  local out = {}
  for _, item in ipairs(ccad.run("elements_list", { category = category })) do
    out[#out + 1] = ccad.run("element_get", { id = item.id })
  end
  return out
end

-- Width and height of a door or window type: plain fields, or the opening
-- expressions of a component type evaluated with its parameters.
local function opening_size(ty)
  local p = ty.params or {}
  if type(p.width) == "number" and type(p.height) == "number" then return p.width, p.height end
  local def = p.def
  if null(def) or null(def.opening) then return nil, nil, "the type has no opening" end
  local values = {}
  for _, prm in ipairs(def.params or {}) do
    if type(prm.value) == "number" then values[prm.name] = prm.value end
  end
  local cp = ccad.try("component_params_get", { type = ty.id })
  if cp then
    for _, prm in ipairs(cp.params or {}) do
      if type(prm.value) == "number" then values[prm.name] = prm.value end
    end
  end
  local lookup = function(name) return values[name] end
  local w, werr = expr.eval(def.opening.width, lookup)
  local h, herr = expr.eval(def.opening.height, lookup)
  if not w or not h then return nil, nil, werr or herr end
  return w, h
end

function model.read()
  local m = {
    levels = {}, rooms = {}, walls = {}, openings = {}, floors = {}, roofs = {},
    materials = {}, missing_materials = {},
  }
  local info = ccad.run("project_info", {})
  m.project = { name = info.name }

  for _, l in ipairs(ccad.run("levels_list", {})) do
    m.levels[#m.levels + 1] = { id = l.id, name = l.name, elevation = l.elevation }
  end

  local site = ccad.run("site_get", {})
  if not null(site.site) then
    local s = site.site
    m.site = {
      latitude = s.latitude, longitude = s.longitude, elevation = val(s.elevation) or 0,
      true_north = val(s.true_north) or 0, utc_offset = val(s.utc_offset_used) or val(s.utc_offset) or 0,
      place = val(s.place) or "",
    }
  end

  -- Design options: elements of primary options count, the others do not.
  local primary = {}
  local options = ccad.run("options_list", {})
  for _, set in ipairs(options.sets or {}) do
    for _, o in ipairs(set.options or {}) do
      if o.primary then primary[o.id] = true end
    end
  end
  local function standing(e)
    if not null(e.phase_demolished) then return false end
    if not null(e.design_option) then
      return type(e.design_option) == "table" and primary[e.design_option.id] == true
    end
    return true
  end

  local types = {}
  local function type_of(id)
    if not types[id] then types[id] = ccad.run("type_get", { type = id }) end
    return types[id]
  end
  local used = {}
  local function layers_of(ty)
    local out = {}
    for _, l in ipairs((ty.params or {}).layers or {}) do
      out[#out + 1] = { material = l.material, thickness = l.thickness, ["function"] = l["function"] }
      used[l.material] = true
    end
    return out
  end

  for _, e in ipairs(elements("room")) do
    if standing(e) then
      local p, d = e.params, e.derived or {}
      m.rooms[#m.rooms + 1] = {
        id = e.id, level = e.level.id, number = val(p.number) or "", name = val(p.name) or "",
        height = val(p.height), boundary = val(d.boundary), area = val(d.area),
      }
    end
  end

  for _, e in ipairs(elements("wall")) do
    if standing(e) then
      local p, d = e.params, e.derived or {}
      local ty = type_of(e.type.id)
      local tp = ty.params or {}
      m.walls[#m.walls + 1] = {
        id = e.id, level = e.level.id, type_name = ty.name, type_id = ty.id,
        start = p.start, ["end"] = p["end"], bulge = val(p.bulge) or 0,
        spline = not null(p.spline), curtain = not null(tp.curtain),
        location_line = val(p.location_line) or "Centerline",
        base_offset = val(p.base_offset) or 0, height = val(d.height),
        thickness = val(d.thickness), layers = layers_of(ty), ["function"] = val(tp["function"]),
      }
    end
  end

  local sizes = {}
  for _, kind in ipairs({ "window", "door" }) do
    for _, e in ipairs(elements(kind)) do
      if standing(e) then
        local p = e.params
        local ty = type_of(e.type.id)
        if not sizes[ty.id] then sizes[ty.id] = { opening_size(ty) } end
        local w, h, why = sizes[ty.id][1], sizes[ty.id][2], sizes[ty.id][3]
        m.openings[#m.openings + 1] = {
          id = e.id, kind = kind, host = val(p.host), offset = val(p.offset),
          sill = val(p.sill_height) or 0, type_name = ty.name, width = w, height = h, size_error = why,
        }
      end
    end
  end

  for _, e in ipairs(elements("floor")) do
    if standing(e) and not null(e.params.boundary) then
      local ty = type_of(e.type.id)
      m.floors[#m.floors + 1] = {
        id = e.id, level = e.level.id, boundary = e.params.boundary,
        height_offset = val(e.params.height_offset) or 0, type_name = ty.name, layers = layers_of(ty),
      }
    end
  end

  for _, e in ipairs(elements("roof")) do
    if standing(e) and not null(e.params.footprint) then
      local ty = type_of(e.type.id)
      m.roofs[#m.roofs + 1] = {
        id = e.id, level = e.level.id, footprint = e.params.footprint,
        base_offset = val(e.params.base_offset) or 0, type_name = ty.name, layers = layers_of(ty),
      }
    end
  end

  for name in pairs(used) do
    local mat = ccad.try("material_get", { material = name })
    if mat then
      local ph = mat.physical or {}
      m.materials[name] = {
        name = name, class = mat.identity and val(mat.identity.class) or nil,
        thermal_conductivity = val(ph.thermal_conductivity), density = val(ph.density),
        specific_heat = val(ph.specific_heat),
      }
    else
      m.materials[name] = { name = name }
      m.missing_materials[#m.missing_materials + 1] = name
    end
  end
  table.sort(m.missing_materials)
  return m
end

return model
