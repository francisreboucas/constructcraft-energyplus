-- The IDF writer: objects of fields, written one field per line with the
-- field's name as a comment. Pure functions, no session needed.
local idf = {}

-- EnergyPlus names are at most 100 characters.
idf.MAX_NAME = 100

-- A number as IDF text: at most 6 decimals, trailing zeros dropped, never
-- `nan` or `inf` (those raise an error naming `what`).
function idf.num(x, what)
  if type(x) ~= "number" then
    error(string.format("IDF: %s is not a number (%s)", what or "a field", tostring(x)), 0)
  end
  if x ~= x or x == math.huge or x == -math.huge then
    error(string.format("IDF: %s is not a finite number (%s)", what or "a field", tostring(x)), 0)
  end
  if math.type(x) == "integer" then return tostring(x) end
  local s
  if x ~= 0 and math.abs(x) < 1e-4 then
    s = string.format("%.6g", x)
  else
    s = string.format("%.6f", x)
    s = s:gsub("0+$", ""):gsub("%.$", "")
  end
  if s == "-0" then s = "0" end
  return s
end

-- Make a text safe as an IDF name or value: commas and semicolons separate
-- fields and `!` starts a comment, so they become `-` and `.`; control
-- characters and runs of spaces become one space; at most `max` bytes, cut at
-- a character boundary.
function idf.clean_name(text, max)
  max = max or idf.MAX_NAME
  local s = tostring(text or "")
  s = s:gsub("[,;]", "-"):gsub("!", "."):gsub("%c", " "):gsub("%s+", " ")
  s = s:gsub("^%s+", ""):gsub("%s+$", "")
  if #s > max then
    local cut = max
    -- Do not split a UTF-8 sequence: back up over continuation bytes.
    while cut > 0 and (s:byte(cut + 1) or 0) >= 0x80 and (s:byte(cut + 1) or 0) < 0xC0 do cut = cut - 1 end
    s = s:sub(1, cut):gsub("%s+$", "")
  end
  return s
end

-- Unique names: EnergyPlus compares names without regard to case.
function idf.names()
  local used = {}
  local self = {}
  -- A unique name from `base` (cleaned; " 2", " 3"… added when taken).
  function self.unique(base, max)
    max = max or idf.MAX_NAME
    local name = idf.clean_name(base, max)
    if name == "" then name = "Unnamed" end
    local candidate, k = name, 1
    while used[candidate:upper()] do
      k = k + 1
      local suffix = " " .. k
      candidate = idf.clean_name(name, max - #suffix) .. suffix
    end
    used[candidate:upper()] = true
    return candidate
  end
  function self.taken(name) return used[name:upper()] == true end
  return self
end

-- An object: `class` and a list of fields { value, "Field name" }. A value
-- is a string, a number, or nil/"" for an empty field.
function idf.object(class, fields)
  return { class = class, fields = fields or {} }
end

local function field_text(value, name)
  if value == nil then return "" end
  if type(value) == "number" then return idf.num(value, name) end
  if type(value) == "boolean" then return value and "Yes" or "No" end
  local s = tostring(value)
  if s:find("[,;!]") or s:find("%c") then
    error(string.format("IDF: the value of %s holds a separator: %q", name or "a field", s), 0)
  end
  return s
end

-- The text of one object, ending with a blank line.
function idf.format(obj)
  local lines = { obj.class .. "," }
  local n = #obj.fields
  if n == 0 then return obj.class .. ";\n\n" end
  for i, f in ipairs(obj.fields) do
    local text = "  " .. field_text(f[1], f[2]) .. (i == n and ";" or ",")
    local pad = math.max(1, 27 - (utf8.len(text) or #text))
    if f[2] then
      lines[#lines + 1] = text .. string.rep(" ", pad) .. "!- " .. f[2]
    else
      lines[#lines + 1] = text
    end
  end
  return table.concat(lines, "\n") .. "\n\n"
end

-- The whole file as a list of strings (for ccad.file.write), with a header.
function idf.write(objects, header)
  local out = {}
  if header then
    for line in (header .. "\n"):gmatch("(.-)\n") do out[#out + 1] = "! " .. line .. "\n" end
    out[#out + 1] = "\n"
  end
  for _, obj in ipairs(objects) do out[#out + 1] = idf.format(obj) end
  return out
end

return idf
