-- Prints the rooms the export makes zones of, as JSON: id, the zone name
-- before it is made unique, and the area ConstructCraft gives.
--   ccad -p house.ccad lua tools/room_areas.lua
local out = {}
for _, item in ipairs(ccad.run("elements_list", { category = "room" })) do
  local e = ccad.run("element_get", { id = item.id })
  if e.phase_demolished == ccad.null and (e.derived or {}).boundary ~= nil and e.derived.boundary ~= ccad.null then
    local number = e.params.number ~= ccad.null and e.params.number or ""
    local name = e.params.name ~= ccad.null and e.params.name or ""
    out[#out + 1] = { id = e.id, zone = (number ~= "" and (number .. " " .. name) or name), area = e.derived.area }
  end
end
return ccad.array(out)
