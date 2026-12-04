-- The report: one self-contained HTML page (no scripts, no files beside it)
-- that shows the simulation's results and the check's findings to people
-- who do not read JSON: cards with the totals, a monthly chart, each
-- level's plan colored by the rooms' energy, the rooms compared, what to
-- fix in the model and the assumptions. A pure function of the data
-- main.lua gathers (see report.html), so it is tested without a session.
local heatmap = require("lib.heatmap")
local i18n = require("lib.i18n")

local report = {}

local HEAT = heatmap.hex(heatmap.PALETTES.heating[4])
local COOL = heatmap.hex(heatmap.PALETTES.cooling[4])

local function esc(s)
  return (tostring(s or ""):gsub("[&<>\"]", { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;", ['"'] = "&quot;" }))
end
report.escape = esc

-- A round number at or above `v` to end a chart's axis at (1, 2, 2.5 or 5
-- times a power of ten), and the step of its 5 or so ticks.
function report.nice_max(v)
  if not v or v <= 0 then return 1, 0.2 end
  local p = 10 ^ math.floor(math.log(v, 10))
  for _, m in ipairs({ 1, 2, 2.5, 5, 10 }) do
    if m * p >= v - 1e-9 then
      local top = m * p
      local step = ({ [1] = 0.2, [2] = 0.5, [2.5] = 0.5, [5] = 1, [10] = 2 })[m] * p
      return top, step
    end
  end
  return 10 * p, 2 * p
end

-- The centroid of a polygon ({x, y} points), for its label.
function report.centroid(pts)
  local a, cx, cy = 0, 0, 0
  for i = 1, #pts do
    local p, q = pts[i], pts[i % #pts + 1]
    local cross = p[1] * q[2] - q[1] * p[2]
    a = a + cross
    cx = cx + (p[1] + q[1]) * cross
    cy = cy + (p[2] + q[2]) * cross
  end
  if math.abs(a) < 1e-12 then
    local sx, sy = 0, 0
    for _, p in ipairs(pts) do sx, sy = sx + p[1], sy + p[2] end
    return { sx / #pts, sy / #pts }
  end
  return { cx / (3 * a), cy / (3 * a) }
end

local CSS = [[
*{box-sizing:border-box}
body{margin:0;background:#f4f5f7;color:#1f2430;font:15px/1.5 system-ui,-apple-system,"Segoe UI",Roboto,sans-serif}
main{max-width:1040px;margin:0 auto;padding:32px 24px 48px}
header h1{margin:0;font-size:28px;line-height:1.2}
header .project{font-size:18px;color:#4a5160;margin-top:4px}
.meta{display:flex;flex-wrap:wrap;gap:6px 22px;margin:14px 0 0;color:#5b6270;font-size:13px}
.meta b{color:#1f2430;font-weight:600}
section{background:#fff;border-radius:12px;padding:22px 24px;margin-top:20px;box-shadow:0 1px 2px rgba(20,30,50,.06),0 0 0 1px rgba(20,30,50,.05)}
h2{margin:0 0 4px;font-size:19px}
.lead{margin:0 0 16px;color:#5b6270;font-size:14px}
.banner{border-radius:10px;padding:12px 16px;margin-top:18px;font-weight:500}
.banner.warn{background:#fff4d6;color:#7a5300;border:1px solid #f1d58a}
.banner.info{background:#e8f1fb;color:#1d4f80;border:1px solid #bcd6f0}
.banner.bad{background:#fde8e6;color:#8a1f12;border:1px solid #f3bcb4}
.cards{display:grid;grid-template-columns:repeat(auto-fit,minmax(210px,1fr));gap:14px;margin-top:20px}
.card{background:#fff;border-radius:12px;padding:16px 18px;box-shadow:0 1px 2px rgba(20,30,50,.06),0 0 0 1px rgba(20,30,50,.05);border-top:4px solid #9aa1ad}
.card.heat{border-top-color:]] .. HEAT .. [[}.card.cool{border-top-color:]] .. COOL .. [[}.card.total{border-top-color:#7a4bb0}
.card .label{font-size:13px;color:#5b6270;font-weight:600;text-transform:uppercase;letter-spacing:.03em}
.card .value{font-size:30px;font-weight:700;line-height:1.15;margin-top:6px;font-variant-numeric:tabular-nums}
.card .unit{font-size:13px;color:#5b6270}
.card .sub{font-size:14px;margin-top:6px;color:#323846}
.key{display:flex;gap:18px;font-size:13px;color:#4a5160;margin-bottom:6px}
.key span::before{content:"";display:inline-block;width:12px;height:12px;border-radius:3px;margin-right:6px;vertical-align:-1px;background:var(--c)}
svg text{font-family:inherit}
.chart{width:100%;height:auto;display:block}
.plan{margin-top:10px}
.plan h3{margin:14px 0 6px;font-size:15px;color:#323846}
.legend{display:flex;flex-wrap:wrap;align-items:center;gap:4px 14px;font-size:13px;color:#4a5160;margin:8px 0 2px}
.legend .t{font-weight:600;color:#323846;margin-right:4px}
.legend i{display:inline-block;width:16px;height:12px;border-radius:2px;margin-right:5px;vertical-align:-1px;border:1px solid rgba(0,0,0,.12)}
.bars{display:grid;grid-template-columns:minmax(120px,220px) 1fr auto;gap:6px 12px;align-items:center;font-size:14px}
.bars .name{overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.bars .track{display:flex;height:18px;background:#f0f1f4;border-radius:4px;overflow:hidden}
.bars .h{background:]] .. HEAT .. [[}.bars .c{background:]] .. COOL .. [[}
.bars .num{font-variant-numeric:tabular-nums;color:#323846;text-align:right;min-width:64px}
table{border-collapse:collapse;width:100%;margin-top:18px;font-size:13.5px}
th,td{padding:7px 10px;border-bottom:1px solid #e6e8ec;text-align:right;font-variant-numeric:tabular-nums}
th{background:#f7f8fa;font-weight:600;color:#4a5160;font-size:12.5px}
th:first-child,td:first-child{text-align:left}
tfoot td{font-weight:700;border-top:2px solid #d5d8de;border-bottom:none}
.issues{list-style:none;margin:0;padding:0;display:grid;gap:10px}
.issue{border:1px solid #e6e8ec;border-left:5px solid #9aa1ad;border-radius:8px;padding:12px 14px}
.issue.warning{border-left-color:#e0a100}.issue.info{border-left-color:#6b8fb5}
.issue .head{display:flex;gap:10px;align-items:baseline;flex-wrap:wrap}
.issue .tag{font-size:11.5px;font-weight:700;text-transform:uppercase;letter-spacing:.04em;padding:2px 7px;border-radius:20px;background:#eef0f3;color:#4a5160}
.issue.warning .tag{background:#fff1c7;color:#7a5300}.issue.info .tag{background:#e3edf8;color:#1d4f80}
.issue .title{font-weight:600}
.issue .count{color:#5b6270;font-size:13px}
.issue p{margin:6px 0 0;font-size:14px}
.issue .els{color:#4a5160;font-size:13px}
.issue details{margin-top:6px;font-size:12.5px;color:#5b6270}
.ok{color:#1d6b3a;background:#e5f5eb;border:1px solid #b6e0c4;border-radius:10px;padding:12px 16px;font-weight:500}
dl{display:grid;grid-template-columns:repeat(auto-fit,minmax(220px,1fr));gap:10px 24px;margin:0}
dl div{border-bottom:1px solid #eef0f3;padding-bottom:6px}
dt{font-size:13px;color:#5b6270}dd{margin:0;font-weight:600;font-variant-numeric:tabular-nums}
.about p{margin:0 0 8px;font-size:14px;color:#323846}
footer{margin-top:22px;text-align:center;font-size:12px;color:#8a909b}
@media print{body{background:#fff}main{padding:0}section,.card{box-shadow:none;border:1px solid #ddd;break-inside:avoid}}
]]

-- The monthly chart: two bars a month, heating and cooling (kWh).
local function monthly_chart(heating, cooling, t, lang)
  local W, H, L, R, T, B = 960, 300, 62, 12, 14, 34
  local top = 0
  for m = 1, 12 do top = math.max(top, heating[m] or 0, cooling[m] or 0) end
  local ymax, step = report.nice_max(top)
  local function y(v) return T + (H - T - B) * (1 - v / ymax) end
  local out = {}
  local function add(s) out[#out + 1] = s end
  add(string.format('<svg class="chart" viewBox="0 0 %d %d" role="img">', W, H))
  local decimals = step < 1 and 1 or 0
  local v = 0
  while v <= ymax + 1e-9 do
    local yy = y(v)
    add(string.format('<line x1="%d" x2="%d" y1="%.1f" y2="%.1f" stroke="%s"/>', L, W - R, yy, yy,
      v == 0 and "#9aa1ad" or "#e6e8ec"))
    add(string.format('<text x="%d" y="%.1f" font-size="12" fill="#5b6270" text-anchor="end">%s</text>',
      L - 8, yy + 4, i18n.number(v, decimals, lang)))
    v = v + step
  end
  local slot = (W - L - R) / 12
  local bw = math.min(26, slot * 0.36)
  for m = 1, 12 do
    local x0 = L + slot * (m - 1) + slot / 2
    local h, c = heating[m] or 0, cooling[m] or 0
    add(string.format('<rect x="%.1f" y="%.1f" width="%.1f" height="%.1f" rx="2" fill="%s"><title>%s %s: %s kWh</title></rect>',
      x0 - bw - 1, y(h), bw, y(0) - y(h), HEAT, esc(t.months[m]), esc(t.heating), i18n.number(h, 0, lang)))
    add(string.format('<rect x="%.1f" y="%.1f" width="%.1f" height="%.1f" rx="2" fill="%s"><title>%s %s: %s kWh</title></rect>',
      x0 + 1, y(c), bw, y(0) - y(c), COOL, esc(t.months[m]), esc(t.cooling), i18n.number(c, 0, lang)))
    add(string.format('<text x="%.1f" y="%d" font-size="13" fill="#4a5160" text-anchor="middle">%s</text>',
      x0, H - 12, esc(t.months[m])))
  end
  add("</svg>")
  return table.concat(out)
end

-- The legend of a coloring: one swatch per class with its range.
local function legend_html(classes, metric, t, lang)
  local out = { '<div class="legend"><span class="t">' .. esc(t.legend[metric]) .. "</span>" }
  if classes then
    local d = classes.decimals
    for k = 1, classes.n do
      local text
      if classes.n == 1 then
        text = i18n.number(classes.lo, d, lang)
      else
        text = i18n.number(classes.breaks[k], d, lang) .. "–" .. i18n.number(classes.breaks[k + 1], d, lang)
      end
      out[#out + 1] = string.format('<span><i style="background:%s"></i>%s</span>',
        heatmap.hex(heatmap.color(metric, k, classes.n)), text)
    end
  end
  out[#out + 1] = string.format('<span><i style="background:#eceef1"></i>%s</span></div>', esc(t.no_result))
  return table.concat(out)
end

-- The extents of the levels' rooms: every plan is drawn over the same
-- extents at the same scale, so the levels line up and compare.
local function extents(levels)
  local minx, miny, maxx, maxy
  for _, level in ipairs(levels) do
    for _, r in ipairs(level.rooms) do
      for _, p in ipairs(r.boundary) do
        minx = math.min(minx or p[1], p[1]); maxx = math.max(maxx or p[1], p[1])
        miny = math.min(miny or p[2], p[2]); maxy = math.max(maxy or p[2], p[2])
      end
    end
  end
  if not minx then return nil end
  return { minx, miny, maxx, maxy }
end

-- One level's plan: its rooms' outlines colored by `metric`.
local function plan_svg(level, box, by_room, classes, metric, lang)
  local minx, miny, maxx, maxy = box[1], box[2], box[3], box[4]
  local w, h = math.max(maxx - minx, 1), math.max(maxy - miny, 1)
  local W = 960
  local s = math.min(W / w, 420 / h)
  local pad = 10
  local Wp, Hp = w * s + 2 * pad, h * s + 2 * pad
  local function X(x) return pad + (x - minx) * s end
  local function Y(y) return pad + (maxy - y) * s end
  local out = { string.format('<svg class="chart" viewBox="0 0 %.0f %.0f" style="max-width:%.0fpx" role="img">', Wp, Hp, Wp) }
  local labels = {}
  for _, r in ipairs(level.rooms) do
    local res = by_room[r.id]
    local v = res and heatmap.value(res, metric)
    local fill, ink = { 236, 238, 241 }, "#4a5160"
    if v and classes then
      fill = heatmap.color(metric, heatmap.class_of(classes, v), classes.n)
      ink = heatmap.dark(fill) and "#ffffff" or "#1f2430"
    end
    local pts = {}
    for i, p in ipairs(r.boundary) do pts[i] = string.format("%.1f,%.1f", X(p[1]), Y(p[2])) end
    out[#out + 1] = string.format('<polygon points="%s" fill="%s" stroke="#3a404c" stroke-width="1.5"><title>%s</title></polygon>',
      table.concat(pts, " "), heatmap.hex(fill), esc(r.label))
    local c = report.centroid(r.boundary)
    local size = math.max(10, math.min(14, math.sqrt(r.area or 1) * s / 9))
    local value = v and (i18n.number(v, classes and classes.decimals or 0, lang) .. " kWh/m²") or "–"
    labels[#labels + 1] = string.format(
      '<text x="%.1f" y="%.1f" font-size="%.1f" fill="%s" text-anchor="middle"><tspan font-weight="600">%s</tspan><tspan x="%.1f" dy="1.25em">%s</tspan></text>',
      X(c[1]), Y(c[2]) - size * 0.4, size, ink, esc(r.label), X(c[1]), value)
  end
  for _, l in ipairs(labels) do out[#out + 1] = l end
  out[#out + 1] = "</svg>"
  return table.concat(out)
end

local function card(class, label, value, unit, sub)
  return string.format('<div class="card %s"><div class="label">%s</div><div class="value">%s <span class="unit">%s</span></div>%s</div>',
    class, esc(label), value, esc(unit), sub and ('<div class="sub">' .. sub .. "</div>") or "")
end

-- The check's findings, the same code grouped, the warnings first.
local function issues_html(warnings, t)
  if #warnings == 0 then return '<p class="ok">' .. esc(t.check_ok) .. "</p>" end
  local groups, order = {}, {}
  for _, w in ipairs(warnings) do
    local key = w.code .. "|" .. (w.severity or "")
    if not groups[key] then
      groups[key] = { code = w.code, severity = w.severity, items = {} }
      order[#order + 1] = groups[key]
    end
    local g = groups[key].items
    g[#g + 1] = w
  end
  table.sort(order, function(a, b)
    local sa, sb = a.severity == "warning" and 0 or 1, b.severity == "warning" and 0 or 1
    if sa ~= sb then return sa < sb end
    return #a.items > #b.items
  end)
  local out = { '<p class="lead">' .. esc(t.check_text) .. '</p><ul class="issues">' }
  for _, g in ipairs(order) do
    local text = t.warnings[g.code] or t.other_warning
    local sev = g.severity == "warning" and "warning" or "info"
    local labels, seen, details = {}, {}, {}
    for _, w in ipairs(g.items) do
      for _, e in ipairs(w.elements or {}) do
        if not seen[e] then seen[e] = true; labels[#labels + 1] = e end
      end
      if w.message and w.message ~= "" then details[#details + 1] = "<li>" .. esc(w.message) .. "</li>" end
    end
    local els = ""
    if #labels > 0 then
      local shown = {}
      for i = 1, math.min(#labels, 12) do shown[i] = esc(labels[i]) end
      local more = #labels > 12 and (" " .. string.format(t.and_more, #labels - 12)) or ""
      els = string.format('<p class="els"><b>%s:</b> %s%s</p>', esc(t.elements), table.concat(shown, ", "), more)
    end
    out[#out + 1] = string.format(
      '<li class="issue %s"><div class="head"><span class="tag">%s</span><span class="title">%s</span>%s</div><p><b>%s:</b> %s</p>%s<details><summary>%s</summary><ul>%s</ul></details></li>',
      sev, esc(sev == "warning" and t.fix or t.note), esc(text[1]),
      #g.items > 1 and ('<span class="count">× ' .. #g.items .. "</span>") or "",
      esc(t.how), esc(text[2]), els, esc(t.detail), table.concat(details))
  end
  out[#out + 1] = "</ul>"
  return table.concat(out)
end

local SETTING_ORDER = {
  "heating_setpoint", "cooling_setpoint", "occupancy_density", "lighting_power",
  "equipment_power", "infiltration_ach", "window_u", "window_shgc",
}

-- The page. `d` holds:
--   lang ("en", "pt-BR"), project (its name),
--   results (nil before a simulation): weather, energyplus, warnings, severe,
--     stale, area_m2, total_heating_kwh, total_cooling_kwh, heating_kwh_m2,
--     cooling_kwh_m2 and rooms: { room, name, area_m2, heating_kwh,
--     cooling_kwh, heating_kwh_m2, cooling_kwh_m2, peak_heating_w,
--     peak_cooling_w, monthly = { heating = {12}, cooling = {12} } },
--   levels: { name, rooms = { id, label, area, boundary = {{x, y}…} } },
--   warnings: { code, severity, message, elements = { labels } },
--   settings: the values the simulation used, by setting key.
function report.html(d)
  local lang = d.lang
  local t = i18n.texts(lang)
  local r = d.results
  local out = {}
  local function add(s) out[#out + 1] = s end
  add('<!DOCTYPE html><html lang="' .. esc(lang or "en") .. '"><head><meta charset="utf-8">')
  add('<meta name="viewport" content="width=device-width,initial-scale=1">')
  add("<title>" .. esc(t.title) .. (d.project and d.project ~= "" and (" — " .. esc(d.project)) or "") .. "</title>")
  add("<style>" .. CSS .. "</style></head><body><main>")

  add("<header><h1>" .. esc(t.title) .. "</h1>")
  if d.project and d.project ~= "" then add('<div class="project">' .. esc(d.project) .. "</div>") end
  if r then
    add('<div class="meta">')
    add("<span>" .. esc(t.weather) .. ": <b>" .. esc(r.weather) .. "</b></span>")
    add("<span>" .. esc(t.energyplus) .. ": <b>" .. esc(r.energyplus) .. "</b></span>")
    add("<span>" .. esc(t.rooms) .. ": <b>" .. #r.rooms .. "</b></span>")
    add("<span>" .. esc(t.area) .. ": <b>" .. i18n.number(r.area_m2, 1, lang) .. " m²</b></span>")
    add("</div>")
  end
  add("</header>")

  if not r then
    add('<div class="banner info">' .. esc(t.no_results) .. "</div>")
  else
    if r.stale then add('<div class="banner warn">' .. esc(t.stale) .. "</div>") end
    if (r.severe or 0) > 0 then
      add('<div class="banner bad">' .. esc(string.format(t.severe, r.severe, r.warnings or 0)) .. "</div>")
    end

    local h, c = r.total_heating_kwh or 0, r.total_cooling_kwh or 0
    local area = r.area_m2 or 0
    local per = function(v) return area > 0 and v / area or 0 end
    add('<div class="cards">')
    add(card("heat", t.heating, i18n.number(h, 0, lang), t.per_year,
      esc(string.format(t.per_m2, i18n.number(per(h), 1, lang)))))
    add(card("cool", t.cooling, i18n.number(c, 0, lang), t.per_year,
      esc(string.format(t.per_m2, i18n.number(per(c), 1, lang)))))
    add(card("total", t.total, i18n.number(h + c, 0, lang), t.per_year,
      esc(string.format(t.per_m2, i18n.number(per(h + c), 1, lang)))))
    add(card("", t.area, i18n.number(area, 1, lang), "m²", esc(t.card_area)))
    add("</div>")

    -- Month by month, all rooms together.
    local mh, mc = {}, {}
    for m = 1, 12 do mh[m], mc[m] = 0, 0 end
    for _, room in ipairs(r.rooms) do
      local mo = room.monthly or {}
      for m = 1, 12 do
        mh[m] = mh[m] + ((mo.heating or {})[m] or 0)
        mc[m] = mc[m] + ((mo.cooling or {})[m] or 0)
      end
    end
    add("<section><h2>" .. esc(t.monthly_title) .. '</h2><p class="lead">' .. esc(t.monthly_text) .. "</p>")
    add(string.format('<div class="key"><span style="--c:%s">%s</span><span style="--c:%s">%s</span></div>',
      HEAT, esc(t.heating), COOL, esc(t.cooling)))
    add(monthly_chart(mh, mc, t, lang))
    add("</section>")

    -- The plans.
    local by_room, values = {}, {}
    for _, room in ipairs(r.rooms) do
      by_room[room.room] = room
      local v = heatmap.value(room, "total")
      if v then values[#values + 1] = v end
    end
    local classes = heatmap.classes(values)
    local plans = {}
    local shown = {}
    for _, level in ipairs(d.levels or {}) do
      for _, room in ipairs(level.rooms) do
        if by_room[room.id] then shown[#shown + 1] = level; break end
      end
    end
    local box = extents(shown)
    for _, level in ipairs(shown) do
      local any = false
      for _, room in ipairs(level.rooms) do if by_room[room.id] then any = true end end
      if any then
        plans[#plans + 1] = '<div class="plan"><h3>' .. esc(level.name) .. "</h3>"
          .. plan_svg(level, box, by_room, classes, "total", lang) .. "</div>"
      end
    end
    if #plans > 0 then
      add("<section><h2>" .. esc(t.plans_title) .. '</h2><p class="lead">' .. esc(t.plans_text) .. "</p>")
      add(legend_html(classes, "total", t, lang))
      add(table.concat(plans))
      add("</section>")
    end

    -- The rooms compared.
    local rooms = {}
    for i, room in ipairs(r.rooms) do rooms[i] = room end
    table.sort(rooms, function(a, b)
      local ta, tb = heatmap.value(a, "total") or 0, heatmap.value(b, "total") or 0
      if ta ~= tb then return ta > tb end
      return tostring(a.name) < tostring(b.name)
    end)
    local most = 0
    for _, room in ipairs(rooms) do most = math.max(most, heatmap.value(room, "total") or 0) end
    add("<section><h2>" .. esc(t.rooms_title) .. '</h2><p class="lead">' .. esc(t.rooms_text) .. "</p>")
    add(string.format('<div class="key"><span style="--c:%s">%s</span><span style="--c:%s">%s</span></div>',
      HEAT, esc(t.heating), COOL, esc(t.cooling)))
    add('<div class="bars">')
    for _, room in ipairs(rooms) do
      local hv, cv = room.heating_kwh_m2 or 0, room.cooling_kwh_m2 or 0
      local hw = most > 0 and hv / most * 100 or 0
      local cw = most > 0 and cv / most * 100 or 0
      add(string.format(
        '<div class="name" title="%s">%s</div><div class="track"><div class="h" style="width:%.2f%%" title="%s: %s kWh/m²"></div><div class="c" style="width:%.2f%%" title="%s: %s kWh/m²"></div></div><div class="num">%s kWh/m²</div>',
        esc(room.name), esc(room.name), hw, esc(t.heating), i18n.number(hv, 1, lang),
        cw, esc(t.cooling), i18n.number(cv, 1, lang), i18n.number(hv + cv, 1, lang)))
    end
    add("</div>")
    local function kw(w) return w and i18n.number(w / 1000, 2, lang) or "–" end
    add("<table><thead><tr>")
    for _, k in ipairs({ "col_room", "col_area", "col_heating", "col_cooling", "col_heating_m2", "col_cooling_m2",
      "col_peak_heating", "col_peak_cooling" }) do
      add("<th>" .. esc(t[k]) .. "</th>")
    end
    add("</tr></thead><tbody>")
    for _, room in ipairs(rooms) do
      add(string.format("<tr><td>%s</td><td>%s</td><td>%s</td><td>%s</td><td>%s</td><td>%s</td><td>%s</td><td>%s</td></tr>",
        esc(room.name), i18n.number(room.area_m2, 1, lang), i18n.number(room.heating_kwh, 0, lang),
        i18n.number(room.cooling_kwh, 0, lang), i18n.number(room.heating_kwh_m2, 1, lang),
        i18n.number(room.cooling_kwh_m2, 1, lang), kw(room.peak_heating_w), kw(room.peak_cooling_w)))
    end
    add(string.format("</tbody><tfoot><tr><td>%s</td><td>%s</td><td>%s</td><td>%s</td><td>%s</td><td>%s</td><td></td><td></td></tr></tfoot></table>",
      esc(t.col_total), i18n.number(area, 1, lang), i18n.number(h, 0, lang), i18n.number(c, 0, lang),
      i18n.number(per(h), 1, lang), i18n.number(per(c), 1, lang)))
    add("</section>")
  end

  add("<section><h2>" .. esc(t.check_title) .. "</h2>")
  add(issues_html(d.warnings or {}, t))
  add("</section>")

  if d.settings then
    add("<section><h2>" .. esc(t.assumptions_title) .. '</h2><p class="lead">' .. esc(t.assumptions_text) .. "</p><dl>")
    for _, k in ipairs(SETTING_ORDER) do
      local v = d.settings[k]
      if type(v) == "number" then
        local label = t.settings[k]
        local decimals = (v % 1 == 0) and 0 or 2
        add(string.format("<div><dt>%s</dt><dd>%s %s</dd></div>", esc(label[1]), i18n.number(v, decimals, lang), esc(label[2])))
      end
    end
    add("</dl></section>")
  end

  if r then
    add('<section class="about"><h2>' .. esc(t.about_title) .. "</h2>")
    for _, p in ipairs(t.about) do add("<p>" .. esc(p) .. "</p>") end
    add("</section>")
  end

  add("<footer>" .. esc(t.generated) .. "</footer></main></body></html>\n")
  return table.concat(out)
end

return report
