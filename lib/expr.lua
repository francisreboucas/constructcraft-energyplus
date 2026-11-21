-- Arithmetic expressions of component parameters (the opening width and
-- height of door and window types): numbers, names, + - * / ^, parentheses,
-- unary signs and min, max, abs, sqrt, round, floor, ceil, sin, cos, tan
-- (degrees), as ConstructCraft evaluates them. Pure functions.
local expr = {}

local FUNCTIONS = {
  min = true, max = true, abs = true, sqrt = true, round = true,
  floor = true, ceil = true, sin = true, cos = true, tan = true,
}

local function is_name_start(c)
  return c:match("[%a_]") ~= nil or c:byte() >= 0x80
end

local function is_name_char(c)
  return c:match("[%w_]") ~= nil or c:byte() >= 0x80
end

local function call(name, args)
  local function one()
    if #args ~= 1 then error("wrong number of arguments for '" .. name .. "'", 0) end
    return args[1]
  end
  if name == "min" or name == "max" then
    if #args == 0 then error("wrong number of arguments for '" .. name .. "'", 0) end
    local v = args[1]
    for i = 2, #args do v = (name == "min") and math.min(v, args[i]) or math.max(v, args[i]) end
    return v
  elseif name == "abs" then return math.abs(one())
  elseif name == "sqrt" then
    local x = one()
    if x < 0 then error("result is not a finite number", 0) end
    return math.sqrt(x)
  elseif name == "round" then
    local x = one()
    return x >= 0 and math.floor(x + 0.5) or -math.floor(-x + 0.5)
  elseif name == "floor" then return math.floor(one())
  elseif name == "ceil" then return math.ceil(one())
  elseif name == "sin" then return math.sin(math.rad(one()))
  elseif name == "cos" then return math.cos(math.rad(one()))
  elseif name == "tan" then return math.tan(math.rad(one()))
  end
  error("unknown name '" .. name .. "'", 0)
end

-- Evaluate `text`, resolving names with `lookup(name)` (a number or nil).
-- Returns the value, or nil and the error.
function expr.eval(text, lookup)
  if type(text) == "number" then return text end
  if type(text) ~= "string" or text:match("^%s*$") then return nil, "empty expression" end
  if #text > 1000 then return nil, "expression too long" end
  local i = 1
  local function peek() return text:sub(i, i) end
  local function skip() while peek():match("^%s$") do i = i + 1 end end
  local function eat(c)
    skip()
    if peek() == c then i = i + 1; return true end
    return false
  end
  local sum
  local function atom(depth)
    skip()
    local c = peek()
    if c == "" then error("syntax error at character " .. i, 0) end
    if c == "(" then
      i = i + 1
      local v = sum(depth + 1)
      if not eat(")") then error("syntax error at character " .. i, 0) end
      return v
    end
    if c:match("[%d%.]") then
      local s = text:match("^[%d%.]+[eE][%+%-]?%d+", i) or text:match("^[%d%.]+", i)
      i = i + #s
      local v = tonumber(s)
      if not v then error("syntax error at character " .. i, 0) end
      return v
    end
    if is_name_start(c) then
      local start = i
      while i <= #text and is_name_char(peek()) do i = i + 1 end
      local name = text:sub(start, i - 1)
      if eat("(") then
        local args = { sum(depth + 1) }
        while eat(",") or eat(";") do args[#args + 1] = sum(depth + 1) end
        if not eat(")") then error("syntax error at character " .. i, 0) end
        if not FUNCTIONS[name] then error("unknown name '" .. name .. "'", 0) end
        return call(name, args)
      end
      local v = lookup and lookup(name)
      if type(v) ~= "number" then error("unknown name '" .. name .. "'", 0) end
      return v
    end
    error("syntax error at character " .. i, 0)
  end
  local function unary(depth)
    if depth > 64 then error("expression nested too deeply", 0) end
    if eat("-") then return -unary(depth + 1) end
    if eat("+") then return unary(depth + 1) end
    return atom(depth)
  end
  local function power(depth)
    local base = unary(depth)
    if eat("^") then return base ^ power(depth + 1) end
    return base
  end
  local function product(depth)
    local v = power(depth)
    while true do
      if eat("*") then v = v * power(depth)
      elseif eat("/") then
        local d = power(depth)
        if d == 0 then error("result is not a finite number", 0) end
        v = v / d
      else return v end
    end
  end
  sum = function(depth)
    local v = product(depth)
    while true do
      if eat("+") then v = v + product(depth)
      elseif eat("-") then v = v - product(depth)
      else return v end
    end
  end
  local ok, v = pcall(function()
    local r = sum(0)
    skip()
    if i <= #text then error("syntax error at character " .. i, 0) end
    return r
  end)
  if not ok then return nil, v end
  if v ~= v or v == math.huge or v == -math.huge then return nil, "result is not a finite number" end
  return v
end

return expr
