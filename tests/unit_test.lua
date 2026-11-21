-- Unit tests of the plugin's pure modules (geometry, IDF writer,
-- expressions, materials, building model, simulation output parsers): they
-- live in lib/selftest.lua, since test scripts cannot load the plugin's
-- modules, and run through the energyplus__self_test command.
local t = ccad.test

function test_the_unit_tests_pass()
  local r = ccad.run("energyplus__self_test", {})
  for _, f in ipairs(r.failed) do print("FAIL " .. f.name .. ": " .. f.message) end
  t.eq(#r.failed, 0, "failed unit tests")
  t.ok(r.passed >= 30, "unit tests ran: " .. r.passed)
end
