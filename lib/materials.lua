-- Thermal properties of materials: what the project gives, else documented
-- defaults by the material's class or by keywords of its name (English and
-- Portuguese). Pure functions.
local materials = {}

-- Defaults: conductivity W/(m·K), density kg/m³, specific heat J/(kg·K),
-- EnergyPlus roughness. See docs/mapping.md.
materials.DEFAULTS = {
  concrete   = { k = 1.75, rho = 2400, c = 1000, roughness = "MediumRough" },
  masonry    = { k = 0.70, rho = 1600, c = 920,  roughness = "Rough" },
  mortar     = { k = 1.15, rho = 1800, c = 1000, roughness = "MediumRough" },
  wood       = { k = 0.15, rho = 600,  c = 1340, roughness = "MediumSmooth" },
  gypsum     = { k = 0.35, rho = 1000, c = 840,  roughness = "Smooth" },
  insulation = { k = 0.04, rho = 30,   c = 1400, roughness = "VeryRough" },
  glass      = { k = 1.00, rho = 2500, c = 840,  roughness = "VerySmooth" },
  steel      = { k = 50,   rho = 7850, c = 490,  roughness = "Smooth" },
  aluminium  = { k = 160,  rho = 2700, c = 880,  roughness = "Smooth" },
  metal      = { k = 50,   rho = 7850, c = 490,  roughness = "Smooth" },
  stone      = { k = 2.30, rho = 2600, c = 1000, roughness = "Rough" },
  ceramic    = { k = 1.05, rho = 2000, c = 920,  roughness = "MediumRough" },
  plastic    = { k = 0.17, rho = 1390, c = 900,  roughness = "Smooth" },
  fabric     = { k = 0.06, rho = 300,  c = 1300, roughness = "VeryRough" },
  earth      = { k = 1.50, rho = 1800, c = 1000, roughness = "Rough" },
  paint      = { k = 0.50, rho = 1200, c = 1000, roughness = "Smooth" },
  water      = { k = 0.60, rho = 1000, c = 4180, roughness = "Smooth" },
  generic    = { k = 1.00, rho = 1500, c = 1000, roughness = "MediumRough" },
}

-- Resistance of an air gap layer, m²·K/W (an unventilated cavity of 2.5 cm
-- or more, ISO 6946).
materials.AIR_GAP_RESISTANCE = 0.17

-- ConstructCraft material classes → defaults.
local BY_CLASS = {
  Concrete = "concrete", Masonry = "masonry", Mortar = "mortar", Metal = "metal",
  Wood = "wood", Glass = "glass", Plastic = "plastic", Stone = "stone",
  Ceramic = "ceramic", Gypsum = "gypsum", Insulation = "insulation",
  Fabric = "fabric", Paint = "paint", Earth = "earth", Liquid = "water",
}

-- Keywords of names (lowercase) → defaults; the first match wins, so more
-- specific words come first. `true` marks words matched only whole.
local KEYWORDS = {
  { "air", "air", true }, { "airspace", "air" }, { "air gap", "air" }, { "câmara de ar", "air" },
  { "camara de ar", "air" }, { "ar", "air", true },
  { "insulation", "insulation" }, { "isolante", "insulation" }, { "isolamento", "insulation" },
  { "eps", "insulation", true }, { "xps", "insulation", true }, { "poliestireno", "insulation" },
  { "polystyrene", "insulation" }, { "wool", "insulation" }, { "lã", "insulation" },
  { "aluminium", "aluminium" }, { "aluminum", "aluminium" }, { "alumínio", "aluminium" }, { "aluminio", "aluminium" },
  { "steel", "steel" }, { "aço", "steel" }, { "aco", "steel", true }, { "metal", "metal" },
  { "glass", "glass" }, { "vidro", "glass" },
  { "gypsum", "gypsum" }, { "gesso", "gypsum" }, { "drywall", "gypsum" }, { "plasterboard", "gypsum" },
  { "mortar", "mortar" }, { "argamassa", "mortar" }, { "reboco", "mortar" }, { "plaster", "mortar" },
  { "render", "mortar", true }, { "screed", "mortar" }, { "contrapiso", "mortar" }, { "emboço", "mortar" },
  { "concrete", "concrete" }, { "concreto", "concrete" }, { "betão", "concrete" },
  { "brick", "masonry" }, { "tijolo", "masonry" }, { "masonry", "masonry" }, { "alvenaria", "masonry" },
  { "block", "masonry" }, { "bloco", "masonry" },
  { "wood", "wood" }, { "madeira", "wood" }, { "timber", "wood" }, { "plywood", "wood" }, { "compensado", "wood" },
  { "ceramic", "ceramic" }, { "cerâmic", "ceramic" }, { "ceramic", "ceramic" }, { "tile", "ceramic", true },
  { "telha", "ceramic" }, { "porcelain", "ceramic" }, { "porcelanato", "ceramic" }, { "louça", "ceramic" },
  { "stone", "stone" }, { "pedra", "stone" }, { "granite", "stone" }, { "granito", "stone" },
  { "marble", "stone" }, { "mármore", "stone" }, { "marmore", "stone" },
  { "pvc", "plastic" }, { "plastic", "plastic" }, { "plástico", "plastic" },
  { "fabric", "fabric" }, { "tecido", "fabric" }, { "carpet", "fabric" }, { "carpete", "fabric" },
  { "earth", "earth" }, { "terra", "earth", true }, { "soil", "earth" }, { "solo", "earth", true },
  { "paint", "paint" }, { "tinta", "paint" },
}

local function lower(s)
  -- string.lower leaves accented letters alone; cover the common Portuguese ones.
  local out = s:lower()
  local map = { ["Ç"] = "ç", ["Ã"] = "ã", ["Á"] = "á", ["Â"] = "â", ["À"] = "à", ["É"] = "é",
    ["Ê"] = "ê", ["Í"] = "í", ["Ó"] = "ó", ["Ô"] = "ô", ["Õ"] = "õ", ["Ú"] = "ú" }
  for up, low in pairs(map) do out = out:gsub(up, low) end
  return out
end

-- The defaults key of a material: "air", or one of DEFAULTS' keys.
function materials.kind(name, class)
  if class == "Gas" then return "air" end
  local n = lower(name or "")
  -- Words: runs of letters, digits and non-ASCII bytes.
  local words = {}
  for w in n:gmatch("[%w\128-\255]+") do words[w] = true end
  for _, kw in ipairs(KEYWORDS) do
    local word, whole = kw[1], kw[3]
    if (whole and words[word]) or (not whole and n:find(word, 1, true)) then return kw[2] end
  end
  if class and BY_CLASS[class] then return BY_CLASS[class] end
  return "generic"
end

local function valid(v, min)
  return type(v) == "number" and v == v and v > min and v < math.huge
end

-- The thermal properties to use for a material: { name, kind, air = bool,
-- k, rho, c, roughness, defaulted = { "thermal_conductivity", … } }.
-- `info` is { name, class, thermal_conductivity, density, specific_heat }
-- (missing values nil).
function materials.resolve(info)
  local kind = materials.kind(info.name, info.class)
  local out = { name = info.name, kind = kind, defaulted = {} }
  if kind == "air" then
    out.air = true
    return out
  end
  -- The class decides the defaults when it is specific; a generic class
  -- falls back on the name's keywords.
  local key = (info.class and BY_CLASS[info.class]) or kind
  local d = materials.DEFAULTS[key] or materials.DEFAULTS.generic
  out.roughness = d.roughness
  if valid(info.thermal_conductivity, 0) then out.k = info.thermal_conductivity
  else out.k = d.k; out.defaulted[#out.defaulted + 1] = "thermal_conductivity" end
  if valid(info.density, 0) then out.rho = info.density
  else out.rho = d.rho; out.defaulted[#out.defaulted + 1] = "density" end
  if valid(info.specific_heat, 99.999) then out.c = info.specific_heat
  else out.c = d.c; out.defaulted[#out.defaulted + 1] = "specific_heat" end
  return out
end

return materials
