-- Tests the parts of the in-game mod that don't need the game.
-- Run from the repository root: lua tests/lua/run.lua
package.path = "lua/BDSM/Scripts/?.lua;" .. package.path
local address, maps = require("address"), require("maps")

local function same(actual, expected)
    if actual ~= expected then
        error(("expected %s, got %s"):format(tostring(expected), tostring(actual)), 2)
    end
end

same(address.parse("192.168.1.20"), "192.168.1.20:7777")
same(address.parse("10.0.0.1:9000"), "10.0.0.1:9000")
for _, bad in ipairs({ "", "example.com", "1.2.3", "1.2.3.256", "1.2.3.4:0", "1.2.3.4:65536",
    "1.2.3.4?listen", "1.2.3.4:7777?x=1", " 1.2.3.4", "/Game/Map" }) do
    local value, problem = address.parse(bad)
    same(value, nil)
    same(type(problem), "string")
end

same(maps.find("tdm", "airsoft"), "/Game/GM_Maps/TeamDeathmatch/TDM_Airsoft")
same(maps.find("ZB", "Trenches"), "/Game/GM_Maps/Zombie/ZB_Main_Trenches_Level_Design")
same(maps.find("bb", "cqb"), nil)
same(maps.find("nope", "airsoft"), nil)
same(maps.find("tdm", "nope"), nil)
same(#maps.list(), 13)

print("lua tests ok")
