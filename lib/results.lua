-- Reading what EnergyPlus wrote: its version (`energyplus --version`), the
-- messages of eplusout.err, the zones' heating and cooling energy in
-- eplusout.csv (ReadVarsESO's table of the Output:Variable objects) and the
-- zones' peak loads in eplustbl.csv (the Sensible Heat Gain Summary). Pure
-- functions over text, no session needed. docs/mapping.md, "Simulation
-- results", says why these files.
local results = {}

results.J_PER_KWH = 3.6e6

results.MONTHS = {
  "January", "February", "March", "April", "May", "June",
  "July", "August", "September", "October", "November", "December",
}
local MONTH_INDEX = {}
for i, m in ipairs(results.MONTHS) do MONTH_INDEX[m:upper()] = i end

-- The lines of a text, without their line ends (LF or CRLF).
local function lines(text)
  local out = {}
  for line in ((text or "") .. "\n"):gmatch("([^\n]*)\n") do out[#out + 1] = (line:gsub("\r$", "")) end
  if out[#out] == "" then out[#out] = nil end
  return out
end

local function trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end

-- The cells of a CSV line (EnergyPlus's files never quote: names cannot
-- hold commas), trimmed.
local function cells(line)
  local out = {}
  for cell in (line .. ","):gmatch("([^,]*),") do out[#out + 1] = trim(cell) end
  return out
end

-- How EnergyPlus writes a name in its outputs: upper case (ASCII letters
-- only; other bytes are kept).
function results.key(name)
  return (tostring(name):gsub("%l", string.upper))
end

-- The version in `energyplus --version` (or the first lines of a run):
-- "EnergyPlus, Version 26.2.0-4bd7a1f26f" gives "26.2.0", "26.2".
function results.parse_version(text)
  local major, minor, patch = (text or ""):match("Version%s+(%d+)%.(%d+)%.?(%d*)")
  if not major then return nil end
  local short = major .. "." .. minor
  return (patch ~= "" and (short .. "." .. patch) or short), short
end

-- The messages of eplusout.err: `warnings`, `severe` and `fatal` counts,
-- `completed` (EnergyPlus said it completed successfully), and `errors`, the
-- first severe and fatal messages (each with its `~~~` continuation lines,
-- at most `max` of them, 3 by default). The counts are those of the final
-- summary line when there is one (it also counts messages EnergyPlus only
-- summarizes), else the message lines counted.
function results.parse_err(text, max)
  max = max or 3
  local r = { warnings = 0, severe = 0, fatal = 0, completed = false, errors = {} }
  local current
  for _, line in ipairs(lines(text)) do
    local kind, message = line:match("^%s*%*%*%s*(%a+)%s*%*%*%s?(.*)$")
    if kind == "Warning" then
      r.warnings = r.warnings + 1; current = nil
    elseif kind == "Severe" or kind == "Fatal" then
      if kind == "Severe" then r.severe = r.severe + 1 else r.fatal = r.fatal + 1 end
      if #r.errors < max then
        current = { kind = kind, lines = { trim(message) } }
        r.errors[#r.errors + 1] = current
      else
        current = nil
      end
    elseif line:match("^%s*%*%*%s*~~~%s*%*%*") then
      if current and #current.lines < 4 then
        current.lines[#current.lines + 1] = trim(line:gsub("^%s*%*%*%s*~~~%s*%*%*", ""))
      end
    elseif line:match("^%s*%*%*%*%*%*") then
      current = nil
      local w, s = line:match("EnergyPlus Completed Successfully%-%-%s*(%d+)%s+Warning;%s*(%d+)%s+Severe")
      if w then
        r.completed = true
        r.warnings, r.severe = math.max(r.warnings, tonumber(w)), math.max(r.severe, tonumber(s))
      end
      local tw, ts = line:match("EnergyPlus Terminated.-(%d+)%s+Warning;%s*(%d+)%s+Severe")
      if tw then
        r.terminated = true
        r.warnings, r.severe = math.max(r.warnings, tonumber(tw)), math.max(r.severe, tonumber(ts))
      end
    end
  end
  return r
end

-- The first errors of parse_err as one line of text.
function results.error_text(err)
  local parts = {}
  for _, e in ipairs(err.errors) do
    parts[#parts + 1] = e.kind .. ": " .. table.concat(e.lines, " ")
  end
  return table.concat(parts, " | ")
end

local VARIABLE = "^(.*):Zone Ideal Loads Supply Air Total (%a+) Energy %[J%]%((%a+)%)$"

-- The ideal loads energy of eplusout.csv (ReadVarsESO's table: one column
-- per key, variable and frequency, "Date/Time" first). Returns a table keyed
-- by the ideal loads system's name as EnergyPlus wrote it (upper case):
-- `{ heating = { total = J, monthly = { J × 12 } }, cooling = … }`. `total`
-- is the RunPeriod value; a month without a value is 0.
function results.parse_csv(text)
  local rows = lines(text)
  if #rows == 0 then return nil, "the file is empty" end
  local header = cells(rows[1])
  local columns, out = {}, {}
  for i = 2, #header do
    local key, kind, freq = header[i]:match(VARIABLE)
    if key and (kind == "Heating" or kind == "Cooling") and (freq == "RunPeriod" or freq == "Monthly") then
      key = results.key(key)
      out[key] = out[key] or {
        heating = { monthly = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 } },
        cooling = { monthly = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 } },
      }
      columns[i] = { entry = out[key][kind:lower()], freq = freq }
    end
  end
  if next(columns) == nil then return nil, "no ideal loads heating or cooling energy in it" end
  for r = 2, #rows do
    local c = cells(rows[r])
    local month = MONTH_INDEX[(c[1] or ""):upper()]
    for i, col in pairs(columns) do
      local v = tonumber(c[i] or "")
      if v then
        if col.freq == "RunPeriod" then
          col.entry.total = v
        elseif month then
          col.entry.monthly[month] = col.entry.monthly[month] + v
        end
      end
    end
  end
  -- A RunPeriod column missing: the months add up to the year.
  for _, entry in pairs(out) do
    for _, kind in ipairs({ "heating", "cooling" }) do
      local e = entry[kind]
      if e.total == nil then
        local sum = 0
        for _, v in ipairs(e.monthly) do sum = sum + v end
        e.total = sum
      end
    end
  end
  return out
end

-- The rows of a table of eplustbl.csv: the table titled `title` (a line of
-- its own), its header the next non-empty line, its rows up to the next
-- empty line. Returns the header cells and the rows' cells, or nil.
local function table_rows(all, title, from)
  for i = from or 1, #all do
    if trim(all[i]) == title then
      local h = i + 1
      while all[h] and trim(all[h]) == "" do h = h + 1 end
      if not all[h] then return nil end
      local header, rows = cells(all[h]), {}
      for j = h + 1, #all do
        if trim(all[j]) == "" then break end
        rows[#rows + 1] = cells(all[j])
      end
      return header, rows
    end
  end
  return nil
end

-- Each zone's peak heating and cooling load (W, both positive) in the
-- Sensible Heat Gain Summary of eplustbl.csv (part of AllSummary, without
-- sizing periods): the "HVAC Zone Eq & Other Sensible Air Heating" column of
-- the "Peak Heating Sensible Heat Gain Components" table, and the cooling
-- column of the cooling table. Keyed by zone name in upper case:
-- `{ heating = W, cooling = W, heating_time = "18-DEC-07:00", cooling_time = … }`.
function results.parse_peaks(text)
  local all = lines(text)
  local start = 1
  for i, line in ipairs(all) do
    if trim(line) == "REPORT:,Sensible Heat Gain Summary" then start = i break end
  end
  local out = {}
  local found = false
  for _, spec in ipairs({
    { "Peak Heating Sensible Heat Gain Components", "HVAC Zone Eq & Other Sensible Air Heating [W]", "heating" },
    { "Peak Cooling Sensible Heat Gain Components", "HVAC Zone Eq & Other Sensible Air Cooling [W]", "cooling" },
  }) do
    local header, rows = table_rows(all, spec[1], start)
    if header then
      local col, time
      for i, h in ipairs(header) do
        if h == spec[2] then col = i end
        if h:find("^Time of Peak") then time = i end
      end
      if col then
        found = true
        for _, row in ipairs(rows) do
          local zone, v = row[2], tonumber(row[col] or "")
          if zone and zone ~= "" and zone ~= "Total Facility" and v then
            local key = results.key(zone)
            out[key] = out[key] or {}
            out[key][spec[3]] = math.abs(v)
            out[key][spec[3] .. "_time"] = time and row[time] or nil
          end
        end
      end
    end
  end
  if not found then return nil, "no Sensible Heat Gain Summary peak tables" end
  return out
end

-- `x` rounded to `digits` decimals.
function results.round(x, digits)
  local m = 10 ^ (digits or 2)
  local v = math.floor(x * m + 0.5) / m
  if v == 0 then v = 0.0 end
  return v
end

return results
