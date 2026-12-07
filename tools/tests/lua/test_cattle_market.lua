local oldLogging, oldAnimalType = RmLogging, AnimalType
local oldRegistry, oldPedigree = g_rlPedigreeRegistry, RLPedigreeRegistry
local oldQuery, oldDealer = RLAnimalQuery, RLDealerQuery
local oldBuy, oldResolver, oldReproduction = RLAnimalBuyService, RLDealerQualityResolver, AnimalReproduction
local oldCatalog, oldEvaluator = RLFilterFieldCatalog, RLFilterEvaluator

local function noOp() end
RmLogging = { getLogger = function() return { debug = noOp, trace = noOp } end }
AnimalType = { COW = 1 }
RLDealerQualityResolver = { getMarkup = function() return 1.25 end }
dofile("scripts/gui/rlmenu/services/RLAnimalBuyService.lua")
dofile("scripts/gui/rlmenu/services/RLDealerQuery.lua")
dofile("scripts/animal/RLPedigreeRegistry.lua")
dofile("scripts/filters/RLFilterFieldCatalog.lua")
dofile("scripts/filters/RLFilterEvaluator.lua")

local function cattle(id, gender, milk, weight, targetWeight, value, fatherId)
    return {
        animalTypeIndex = AnimalType.COW, gender = gender, genetics = { productivity = milk, fertility = 1 },
        farmId = 1, uniqueId = id, birthday = { country = 2 },
        health = 90, weight = weight, targetWeight = targetWeight, fatherId = fatherId,
        getIdentifiers = function() return id end,
        getName = function() return id end,
        getSellPrice = function() return value end,
    }
end

local bull = cattle("bull", "male", 1.75, 500, 700, 500, "sire")
local sister = cattle("sister", "female", 1.35, 500, 650, 400, "sire")
local heifer = cattle("heifer", "female", 1.55, 400, 650, 320)
local missing = cattle("missing", "female", nil, 0, nil, 10)
local items = { { cluster = bull }, { cluster = sister }, { cluster = heifer }, { cluster = missing } }
assert(RLDealerQuery.rankCattle(items, "all") == items)
local replacement = RLDealerQuery.rankCattle(items, "replacement")
assert(#replacement == 3 and replacement[1].cluster == heifer and replacement[3].cluster == missing)
local fattening = RLDealerQuery.rankCattle(items, "fattening")
assert(fattening[1].cluster == heifer and fattening[2].cluster == sister and fattening[4].cluster == missing)
assert(items[1].cluster == bull, "ranking should not reorder the source list")
assert(RLAnimalBuyService.getPricePerKg(bull) == 1.25)
assert(RLAnimalBuyService.getWeightRemaining(bull) == 200)
local filter = { op = "AND", children = {
    { field = "health", cmp = ">=", value = 80 },
    { field = "weight", cmp = ">=", value = 400 },
} }
assert(RLFilterEvaluator.evaluate(filter, bull, { isDealer = true }))
assert(not RLFilterEvaluator.evaluate(filter, bull), "owned stock still requires a monitor")
assert(not RLFilterEvaluator.evaluate(filter, missing, { isDealer = true }))

local stock = RLDealerQuery.indexStock(items)
local candidateKey = RLDealerQuery.getStockKey(bull)
assert(candidateKey == bull:getIdentifiers())
local reloadedBull = cattle("bull", "male", 1.75, 500, 700, 500, "sire")
reloadedBull.birthday.country = 3
local reloadedStock = RLDealerQuery.indexStock({ { cluster = reloadedBull } })
assert(reloadedStock[candidateKey] == reloadedBull, "shortlist uses the durable tag, not the country array position")
local pair = RLDealerQuery.getCandidateComparison(heifer, stock, candidateKey)
assert(pair[1] == heifer and pair[2] == bull, "a candidate can be compared even if absent from the filtered list")
assert(RLDealerQuery.getCandidateComparison(bull, stock, candidateKey) == nil)
assert(RLDealerQuery.getCandidateComparison(heifer, RLDealerQuery.indexStock(replacement), candidateKey) == nil)
assert(RLDealerQuery.getCandidateComparison(heifer, stock, nil) == nil)

g_rlPedigreeRegistry = RLPedigreeRegistry.new()
AnimalReproduction = { getPedigreePolicy = function() return RLPedigreeRegistry.POLICY.SAFE end }
RLAnimalQuery = { listHusbandriesForFarm = function(farmId)
    assert(farmId == 7)
    return { { spec_husbandryAnimals = { getClusters = function()
        return { sister, heifer, sister, bull }
    end } } }
end }
local rows, counts = RLDealerQuery.listBullKinship(bull, 7)
assert(#rows == 2 and counts.related == 1 and counts.unknown == 1 and counts.unrelated == 0)
assert(rows[1].id == "heifer" and rows[1].decision.relationship == "unknown")
assert(rows[2].id == "sister" and rows[2].decision.allowed == false)
assert(g_rlPedigreeRegistry:get("bull") == nil and g_rlPedigreeRegistry:get("sister") == nil)

RmLogging, AnimalType = oldLogging, oldAnimalType
g_rlPedigreeRegistry, RLPedigreeRegistry = oldRegistry, oldPedigree
RLAnimalQuery, RLDealerQuery = oldQuery, oldDealer
RLAnimalBuyService, RLDealerQualityResolver, AnimalReproduction = oldBuy, oldResolver, oldReproduction
RLFilterFieldCatalog, RLFilterEvaluator = oldCatalog, oldEvaluator
