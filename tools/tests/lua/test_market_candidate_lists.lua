local previousCandidateLists = RLMarketCandidateLists
dofile("scripts/animals/husbandry/RLMarketCandidateLists.lua")

local function newXML()
    local xml = { values = {} }
    function xml:setString(key, value) self.values[key] = value end
    function xml:setInt(key, value) self.values[key] = value end
    function xml:getString(key) return self.values[key] end
    function xml:getInt(key) return self.values[key] end
    function xml:iterate(path, callback)
        local index = 0
        while self.values[string.format("%s(%d)#farmId", path, index)] ~= nil do
            callback(index, string.format("%s(%d)", path, index))
            index = index + 1
        end
    end
    return xml
end

local root = "rm_RlAnimalSystem"
local lists = {}
local cowList = RLMarketCandidateLists.getList(lists, 2, "COW")
cowList.entries = {
    { key = "US 52 1004", label = "Bessie & Rose (US 52 1004)" },
    { key = "ES 15 1005", label = "ES 15 1005" },
}
cowList.selectedKey = "ES 15 1005"
cowList.comparing = true
RLMarketCandidateLists.getList(lists, 1, "COW").entries = { { key = "US 52 1004", label = "Another farm" } }
RLMarketCandidateLists.getList(lists, 2, "SHEEP").entries = { { key = "ES 15 7", label = "Ewe" } }

local xml = newXML()
RLMarketCandidateLists.saveToXMLFile(xml, root, lists)
assert(xml.values[root .. ".marketCandidates.entry(0)#farmId"] == 1, "output order is deterministic")
local restored = RLMarketCandidateLists.loadFromXMLFile(xml, root)
assert(restored[1].COW.entries[1].label == "Another farm")
assert(restored[2].COW.entries[1].label == "Bessie & Rose (US 52 1004)")
assert(restored[2].COW.entries[2].key == "ES 15 1005")
assert(restored[2].SHEEP.entries[1].key == "ES 15 7")
assert(restored[2].COW.selectedKey == nil and restored[2].COW.comparing == nil)

restored[2].COW.entries = {}
local nextSave = newXML()
RLMarketCandidateLists.saveToXMLFile(nextSave, root, restored)
assert(RLMarketCandidateLists.loadFromXMLFile(nextSave, root)[2].COW == nil)
assert(next(RLMarketCandidateLists.loadFromXMLFile(newXML(), "animalSystem")) == nil)

local invalid = root .. ".marketCandidates.entry(4)"
xml:setInt(invalid .. "#farmId", 2)
xml:setString(invalid .. "#animalType", "COW")
xml:setString(invalid .. "#animalId", "US 52 1004")
assert(#RLMarketCandidateLists.loadFromXMLFile(xml, root)[2].COW.entries == 2, "duplicate tags are ignored")
RLMarketCandidateLists = previousCandidateLists
