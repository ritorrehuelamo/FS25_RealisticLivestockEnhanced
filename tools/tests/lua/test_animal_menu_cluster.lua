local visual = { store = { imageFilename = "cow.dds" } }
local environment = {
    Class = function() return {} end,
    RmLogging = { getLogger = function() return {} end },
    AnimalPersistence = {},
    g_currentMission = {
        animalSystem = {
            getVisualByAge = function(_, subTypeIndex, age)
                assert(subTypeIndex == 49)
                return age == 5 and visual or nil
            end,
        },
    },
}

local path = "scripts/animal/RealisticLivestock_Animal.lua"
local file = assert(io.open(path, "r"))
local source = file:read("*a")
file:close()
-- Neutralize GIANTS-only syntax in functions this test does not execute.
source = source:gsub("then continue end", "then end")
assert(load(source, "@" .. path, "t", environment))()

local animal = setmetatable({ subTypeIndex = 49, age = 5, numAnimals = 1 }, { __index = environment.Animal })
assert(animal:getVisual() == visual)
assert(animal:getNumAnimals() == 1)
assert(animal:getMaxNumAnimals() == 1)

animal.age = 6
animal.numAnimals = 0
assert(animal:getVisual() == nil)
assert(animal:getNumAnimals() == 0)
assert(animal:getMaxNumAnimals() == 1)
