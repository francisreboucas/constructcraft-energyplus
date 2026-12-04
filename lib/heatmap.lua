-- Colors for the rooms' results, shared by the heat map drawn in a plan
-- (energyplus__heatmap) and the plans of the report (lib/report.lua): the
-- metric each one shows, the classes the values fall into and their colors.
-- Pure functions, no session needed.
local heatmap = {}

heatmap.CLASSES = 5

-- What a room's color shows: kWh per m² of floor in a year.
heatmap.METRICS = { "total", "heating", "cooling" }

-- Light to dark, one color per class (sequential: more energy, darker).
heatmap.PALETTES = {
  total = { { 255, 245, 190 }, { 254, 214, 118 }, { 252, 152, 50 }, { 222, 88, 34 }, { 150, 50, 10 } },
  heating = { { 253, 226, 200 }, { 248, 178, 130 }, { 238, 126, 72 }, { 212, 78, 42 }, { 160, 45, 25 } },
  cooling = { { 222, 235, 247 }, { 166, 203, 228 }, { 100, 168, 212 }, { 45, 123, 186 }, { 10, 75, 150 } },
}

function heatmap.valid_metric(metric)
  return heatmap.PALETTES[metric] ~= nil
end

-- A room's value for `metric`, from its stored results (nil without them).
function heatmap.value(room, metric)
  local h, c = room.heating_kwh_m2, room.cooling_kwh_m2
  if metric == "heating" then return h end
  if metric == "cooling" then return c end
  if h == nil and c == nil then return nil end
  return (h or 0) + (c or 0)
end

-- How many decimals the legend gives values that reach `hi`.
function heatmap.decimals(lo, hi)
  local span = hi - lo
  if span >= 10 or (span == 0 and math.abs(hi) >= 10) then return 0 end
  return 1
end

-- The classes of `values` (numbers): `n` equal intervals from the lowest
-- value to the highest, as { lo, hi, breaks = {b0 .. bn}, n, decimals }.
-- When all values are the same there is one class.
function heatmap.classes(values, n)
  n = n or heatmap.CLASSES
  local lo, hi
  for _, v in ipairs(values) do
    if lo == nil or v < lo then lo = v end
    if hi == nil or v > hi then hi = v end
  end
  if lo == nil then return nil end
  if hi - lo < 1e-9 then
    return { lo = lo, hi = hi, n = 1, breaks = { lo, hi }, decimals = heatmap.decimals(lo, hi) }
  end
  local breaks = {}
  for k = 0, n do breaks[k + 1] = lo + (hi - lo) * k / n end
  return { lo = lo, hi = hi, n = n, breaks = breaks, decimals = heatmap.decimals(lo, hi) }
end

-- The class (1..c.n) of value `v`.
function heatmap.class_of(c, v)
  if c.n == 1 then return 1 end
  local k = math.floor((v - c.lo) / (c.hi - c.lo) * c.n) + 1
  if k < 1 then k = 1 end
  if k > c.n then k = c.n end
  return k
end

-- The palette index of class `k` of `n`: one class takes the middle color,
-- n classes spread over the palette.
function heatmap.color_index(k, n)
  local size = heatmap.CLASSES
  if n <= 1 then return math.floor((size + 1) / 2) end
  return 1 + math.floor((k - 1) * (size - 1) / (n - 1) + 0.5)
end

function heatmap.color(metric, k, n)
  return heatmap.PALETTES[metric][heatmap.color_index(k, n)]
end

function heatmap.hex(rgb)
  return string.format("#%02x%02x%02x", rgb[1], rgb[2], rgb[3])
end

-- Whether text on `rgb` reads better white than dark.
function heatmap.dark(rgb)
  local l = 0.299 * rgb[1] + 0.587 * rgb[2] + 0.114 * rgb[3]
  return l < 140
end

return heatmap
