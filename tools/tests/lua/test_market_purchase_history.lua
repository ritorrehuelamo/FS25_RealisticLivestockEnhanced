local oldLogging, oldServer = RmLogging, g_server
local oldRegistry, oldHistory = RLAnimalHistoryRegistry, g_rlAnimalHistoryRegistry
local oldSerialization, oldService = RLAnimalHistorySerialization, RLAnimalBuyService

local function noOp() end
RmLogging = { getLogger = function() return { debug = noOp } end }
g_server = {}
dofile("scripts/animal/RLAnimalHistoryRegistry.lua")
dofile("scripts/animal/RLAnimalHistorySerialization.lua")
dofile("scripts/gui/rlmenu/services/RLAnimalBuyService.lua")

local function animal(id, fee)
    return {
        getIdentifiers = function() return id end,
        getTranportationFee = function() return fee end,
    }
end
local first, second = animal("ES 1 1", 10), animal("ES 1 2", 30)
local batch = { first, second }
local prices = { [first] = 100.005, [second] = 300.005 }
local allocations = RLAnimalBuyService.allocatePurchaseCosts(batch, prices, 400.01, 40.01)
assert(allocations[1].priceCents + allocations[2].priceCents == 40001)
assert(allocations[1].transportCents == 1000 and allocations[2].transportCents == 3001)
assert(RLAnimalBuyService.allocatePurchaseCosts(batch, {}, 400.01, 40.01) == nil)

g_rlAnimalHistoryRegistry = RLAnimalHistoryRegistry.new()
local actualClusters = { first }
local clusters = { getClusters = function() return actualClusters end }
local pen = { spec_husbandryAnimals = { clusterSystem = clusters } }
RLAnimalBuyService.recordPurchaseCosts(pen, batch, prices, 400.01, 40.01)
local record = g_rlAnimalHistoryRegistry:get("ES 1 1")
assert(record.origin == "purchased" and record.purchase.transportMode == "delivery")
assert(record.purchase.transportCents == 1000)
assert(g_rlAnimalHistoryRegistry:get("ES 1 2") == nil, "only animals added to the destination get a record")

local trailer = { spec_livestockTrailer = { clusterSystem = clusters } }
actualClusters = { second }
RLAnimalBuyService.recordPurchaseCosts(trailer, { second }, {}, 300, 0)
local collected = g_rlAnimalHistoryRegistry:get("ES 1 2")
assert(collected.purchase.transportMode == "ownTrailer")
assert(collected.purchase.priceCents == 30000 and collected.purchase.transportCents == 0)
collected.purchase.priceCents = 0
assert(g_rlAnimalHistoryRegistry:get("ES 1 2").purchase.priceCents == 30000)
assert(g_rlAnimalHistoryRegistry:observe({ id = "ES 1 3", origin = "purchased" }))

local xml = { values = {} }
function xml:setString(key, value) self.values[key] = value end
xml.setInt, xml.setFloat = xml.setString, xml.setString
function xml:getString(key, default) return self.values[key] or default end
xml.getInt, xml.getFloat = xml.getString, xml.getString
function xml:iterate(path, callback)
    if path ~= "history.record" then return end
    for index = 0, 2 do callback(index, string.format("%s(%d)", path, index)) end
end
assert(RLAnimalHistorySerialization.saveToXMLFile(xml, "history", g_rlAnimalHistoryRegistry) == 3)
local restored = RLAnimalHistoryRegistry.new()
assert(RLAnimalHistorySerialization.loadFromXMLFile(xml, "history", restored) == 3)
assert(restored:get("ES 1 1").purchase.transportMode == "delivery")
assert(restored:get("ES 1 2").purchase.transportMode == "ownTrailer")
assert(restored:get("ES 1 2").purchase.transportCents == 0)
assert(restored:get("ES 1 3").purchase == nil, "historical purchases without amounts remain unknown")

RmLogging, g_server = oldLogging, oldServer
RLAnimalHistoryRegistry, g_rlAnimalHistoryRegistry = oldRegistry, oldHistory
RLAnimalHistorySerialization, RLAnimalBuyService = oldSerialization, oldService
