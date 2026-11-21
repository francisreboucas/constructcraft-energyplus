-- Plan and 3D geometry for the export: pure functions, no session needed.
-- Points are {x, y} (plan) or {x, y, z}; polygons are lists of points.
local geom = {}

-- Lengths closer than this are the same point (meters).
geom.EPS = 1e-6

function geom.sub(a, b) return { a[1] - b[1], a[2] - b[2] } end
function geom.add(a, b) return { a[1] + b[1], a[2] + b[2] } end
function geom.scale(a, s) return { a[1] * s, a[2] * s } end
function geom.dot(a, b) return a[1] * b[1] + a[2] * b[2] end
function geom.cross(a, b) return a[1] * b[2] - a[2] * b[1] end
function geom.len(a) return math.sqrt(a[1] * a[1] + a[2] * a[2]) end
function geom.dist(a, b) return geom.len(geom.sub(a, b)) end

function geom.normalize(a)
  local l = geom.len(a)
  if l < geom.EPS then return nil end
  return { a[1] / l, a[2] / l }
end

-- The unit normal on the left of direction `d` (counter-clockwise turn).
function geom.left(d) return { -d[2], d[1] } end

-- Twice the signed area: positive when the polygon runs counter-clockwise.
function geom.signed_area(poly)
  local s = 0
  local n = #poly
  for i = 1, n do
    local a, b = poly[i], poly[i % n + 1]
    s = s + a[1] * b[2] - b[1] * a[2]
  end
  return s / 2
end

function geom.area(poly) return math.abs(geom.signed_area(poly)) end

function geom.is_ccw(poly) return geom.signed_area(poly) > 0 end

function geom.reversed(list)
  local out = {}
  for i = #list, 1, -1 do out[#out + 1] = list[i] end
  return out
end

-- The polygon running counter-clockwise (seen from above), as a copy.
function geom.ccw(poly)
  local copy = {}
  for i, p in ipairs(poly) do copy[i] = { p[1], p[2] } end
  if geom.signed_area(copy) < 0 then return geom.reversed(copy) end
  return copy
end

-- Distance from point `p` to the infinite line through `a` and `b`.
function geom.line_distance(p, a, b)
  local d = geom.normalize(geom.sub(b, a))
  if not d then return geom.dist(p, a) end
  return math.abs(geom.cross(d, geom.sub(p, a)))
end

-- Drop repeated points (closer than `tol`, default 1 cm) and points lying on
-- the line through their neighbours (within `collinear`, default 1 mm), which
-- EnergyPlus would remove with a warning.
function geom.clean(poly, tol, collinear)
  tol = tol or 0.01
  collinear = collinear or 0.001
  local pts = {}
  for _, p in ipairs(poly) do
    local last = pts[#pts]
    if not last or geom.dist(last, p) >= tol then pts[#pts + 1] = { p[1], p[2] } end
  end
  while #pts > 1 and geom.dist(pts[1], pts[#pts]) < tol do table.remove(pts) end
  local changed = true
  while changed and #pts > 3 do
    changed = false
    for i = 1, #pts do
      local prev, cur, nxt = pts[(i - 2) % #pts + 1], pts[i], pts[i % #pts + 1]
      if geom.line_distance(cur, prev, nxt) < collinear
        and geom.dot(geom.sub(cur, prev), geom.sub(nxt, cur)) > 0 then
        table.remove(pts, i)
        changed = true
        break
      end
    end
  end
  return pts
end

-- Whether `p` lies inside `poly` (ray casting; points on the edge may go either way).
function geom.point_in_polygon(p, poly)
  local inside = false
  local n = #poly
  local x, y = p[1], p[2]
  local j = n
  for i = 1, n do
    local xi, yi = poly[i][1], poly[i][2]
    local xj, yj = poly[j][1], poly[j][2]
    if (yi > y) ~= (yj > y) then
      local xc = xi + (y - yi) * (xj - xi) / (yj - yi)
      if x < xc then inside = not inside end
    end
    j = i
  end
  return inside
end

function geom.bbox(poly)
  local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
  for _, p in ipairs(poly) do
    x0, y0 = math.min(x0, p[1]), math.min(y0, p[2])
    x1, y1 = math.max(x1, p[1]), math.max(y1, p[2])
  end
  return x0, y0, x1, y1
end

function geom.centroid(poly)
  local a = geom.signed_area(poly)
  if math.abs(a) < geom.EPS then
    local sx, sy = 0, 0
    for _, p in ipairs(poly) do sx, sy = sx + p[1], sy + p[2] end
    return { sx / #poly, sy / #poly }
  end
  local cx, cy = 0, 0
  local n = #poly
  for i = 1, n do
    local p, q = poly[i], poly[i % n + 1]
    local f = p[1] * q[2] - q[1] * p[2]
    cx, cy = cx + (p[1] + q[1]) * f, cy + (p[2] + q[2]) * f
  end
  return { cx / (6 * a), cy / (6 * a) }
end

-- A point inside the polygon: its centroid when inside, else the middle of
-- the widest span of a horizontal line through the middle of its extent.
function geom.interior_point(poly)
  local c = geom.centroid(poly)
  if geom.point_in_polygon(c, poly) then return c end
  local _, y0, _, y1 = geom.bbox(poly)
  for _, f in ipairs({ 0.5, 0.25, 0.75, 0.1, 0.9 }) do
    local y = y0 + (y1 - y0) * f
    local xs = {}
    local n = #poly
    for i = 1, n do
      local a, b = poly[i], poly[i % n + 1]
      if (a[2] > y) ~= (b[2] > y) then
        xs[#xs + 1] = a[1] + (y - a[2]) * (b[1] - a[1]) / (b[2] - a[2])
      end
    end
    table.sort(xs)
    local best, bx = 0, nil
    for i = 1, #xs - 1, 2 do
      if xs[i + 1] - xs[i] > best then best, bx = xs[i + 1] - xs[i], (xs[i] + xs[i + 1]) / 2 end
    end
    if bx then return { bx, y } end
  end
  return c
end

-- Points of a grid over the polygon's extent that lie inside it (at most n×n).
function geom.sample_points(poly, n)
  n = n or 20
  local x0, y0, x1, y1 = geom.bbox(poly)
  local pts = {}
  for i = 0, n - 1 do
    for j = 0, n - 1 do
      local p = { x0 + (x1 - x0) * (i + 0.5) / n, y0 + (y1 - y0) * (j + 0.5) / n }
      if geom.point_in_polygon(p, poly) then pts[#pts + 1] = p end
    end
  end
  if #pts == 0 then pts[1] = geom.interior_point(poly) end
  return pts
end

-- The share (0 to 1) of `poly`'s area that lies inside any of `others`,
-- estimated on a grid of sample points.
function geom.coverage(poly, others, n)
  if #others == 0 then return 0 end
  local pts = geom.sample_points(poly, n)
  local boxes = {}
  for k, o in ipairs(others) do boxes[k] = { geom.bbox(o) } end
  local hit = 0
  for _, p in ipairs(pts) do
    for k, o in ipairs(others) do
      local b = boxes[k]
      if p[1] >= b[1] and p[1] <= b[3] and p[2] >= b[2] and p[2] <= b[4] and geom.point_in_polygon(p, o) then
        hit = hit + 1
        break
      end
    end
  end
  return hit / #pts
end

-- Whether segments ab and cd cross at a point inside both (touching or
-- collinear overlaps do not count).
function geom.segments_cross(a, b, c, d, tol)
  tol = tol or 1e-9
  local r, s = geom.sub(b, a), geom.sub(d, c)
  local den = geom.cross(r, s)
  if math.abs(den) < tol then return false end
  local t = geom.cross(geom.sub(c, a), s) / den
  local u = geom.cross(geom.sub(c, a), r) / den
  local e = 1e-6
  return t > e and t < 1 - e and u > e and u < 1 - e
end

-- Whether two polygons overlap in area (sharing edges or touching does not count).
function geom.polygons_overlap(A, B)
  local ax0, ay0, ax1, ay1 = geom.bbox(A)
  local bx0, by0, bx1, by1 = geom.bbox(B)
  if ax1 <= bx0 or bx1 <= ax0 or ay1 <= by0 or by1 <= ay0 then return false end
  for i = 1, #A do
    local a, b = A[i], A[i % #A + 1]
    for j = 1, #B do
      if geom.segments_cross(a, b, B[j], B[j % #B + 1]) then return true end
    end
  end
  return geom.point_in_polygon(geom.interior_point(A), B) or geom.point_in_polygon(geom.interior_point(B), A)
end

-- The edges of a counter-clockwise polygon: a, b, direction d (unit), length,
-- and the outward normal (on the right of d).
function geom.edges(poly)
  local out = {}
  local n = #poly
  for i = 1, n do
    local a, b = poly[i], poly[i % n + 1]
    local v = geom.sub(b, a)
    local l = geom.len(v)
    if l > geom.EPS then
      local d = { v[1] / l, v[2] / l }
      out[#out + 1] = { index = i, a = a, b = b, d = d, length = l, normal = { d[2], -d[1] } }
    end
  end
  return out
end

-- Parameter of `p` along the line from `a` in unit direction `d`.
function geom.param(p, a, d) return geom.dot(geom.sub(p, a), d) end

function geom.at(a, d, t) return { a[1] + d[1] * t, a[2] + d[2] * t } end

-- Two lines are parallel when their unit directions differ by less than `deg` degrees
-- (either way); returns true and the cosine between them.
function geom.parallel(d1, d2, deg)
  local s = math.abs(geom.cross(d1, d2))
  return s <= math.sin(math.rad(deg or 1)), geom.dot(d1, d2)
end

-- The overlap [t0, t1] of segment cd projected onto the edge (a, d, length),
-- clipped to [0, length]; nil when shorter than `min`.
function geom.overlap(edge, c, dd, min)
  local t0, t1 = geom.param(c, edge.a, edge.d), geom.param(dd, edge.a, edge.d)
  if t0 > t1 then t0, t1 = t1, t0 end
  t0, t1 = math.max(t0, 0), math.min(t1, edge.length)
  if t1 - t0 < (min or 0.01) then return nil end
  return t0, t1
end

-- Split [t0, t1] at the `cuts` lying inside it (pieces shorter than `min` are
-- not made); returns a list of {t0, t1}.
function geom.split(t0, t1, cuts, min)
  min = min or 0.01
  local ts = { t0 }
  local sorted = {}
  for _, c in ipairs(cuts) do sorted[#sorted + 1] = c end
  table.sort(sorted)
  for _, c in ipairs(sorted) do
    if c - ts[#ts] >= min and t1 - c >= min then ts[#ts + 1] = c end
  end
  ts[#ts + 1] = t1
  local out = {}
  for i = 1, #ts - 1 do out[#out + 1] = { ts[i], ts[i + 1] } end
  return out
end

-- 3D vertices of a vertical wall from plan point a to b (the zone on the left
-- of a→b), bottom z0, top z1: counter-clockwise seen from outside, starting
-- at the upper left corner, so its normal points out of the zone.
function geom.wall_vertices(a, b, z0, z1)
  return { { a[1], a[2], z1 }, { a[1], a[2], z0 }, { b[1], b[2], z0 }, { b[1], b[2], z1 } }
end

-- A floor at height z under a counter-clockwise outline: its normal points down.
function geom.floor_vertices(poly, z)
  local out = {}
  for i = #poly, 1, -1 do out[#out + 1] = { poly[i][1], poly[i][2], z } end
  return out
end

-- A ceiling or roof at height z over a counter-clockwise outline: normal up.
function geom.ceiling_vertices(poly, z)
  local out = {}
  for i, p in ipairs(poly) do out[i] = { p[1], p[2], z } end
  return out
end

-- Newell's normal of a 3D polygon (not normalized; its length is twice the area).
function geom.newell(verts)
  local nx, ny, nz = 0, 0, 0
  local n = #verts
  for i = 1, n do
    local a, b = verts[i], verts[i % n + 1]
    nx = nx + (a[2] - b[2]) * (a[3] + b[3])
    ny = ny + (a[3] - b[3]) * (a[1] + b[1])
    nz = nz + (a[1] - b[1]) * (a[2] + b[2])
  end
  return { nx, ny, nz }
end

-- A door or window on the wall piece from plan point a to b (zone on the
-- left), between z0 and z1: the opening spans [s0, s1] along a→b and [w0, w1]
-- in height. It must lie inside the piece by `inset` (1 cm) on every side;
-- openings that overrun by less than `snap` (5 cm) are pulled in.
-- Returns the vertices (in the wall's order) or nil and the reason.
function geom.place_opening(a, b, z0, z1, s0, s1, w0, w1, inset, snap)
  inset = inset or 0.01
  snap = snap or 0.05
  local length = geom.dist(a, b)
  if s0 > s1 then s0, s1 = s1, s0 end
  if s1 - s0 < 2 * inset or w1 - w0 < 2 * inset then return nil, "too_small" end
  local function clamp(lo, hi, min, max)
    if lo < min + inset then
      if lo < min + inset - snap then return nil end
      lo = min + inset
    end
    if hi > max - inset then
      if hi > max - inset + snap then return nil end
      hi = max - inset
    end
    if hi - lo < inset then return nil end
    return lo, hi
  end
  local ls, hs = clamp(s0, s1, 0, length)
  if not ls then return nil, "outside_horizontally" end
  local lw, hw = clamp(w0, w1, z0, z1)
  if not lw then return nil, "outside_vertically" end
  local d = geom.normalize(geom.sub(b, a))
  local p, q = geom.at(a, d, ls), geom.at(a, d, hs)
  return geom.wall_vertices(p, q, lw, hw)
end

return geom
