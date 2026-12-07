-- Owned by the current AnimalSystem, so lists are scoped to the loaded game.
RLMarketCandidateLists = {}

function RLMarketCandidateLists.getList(lists, farmId, animalType)
    if lists[farmId] == nil then lists[farmId] = {} end
    local byType = lists[farmId]
    if byType[animalType] == nil then byType[animalType] = { entries = {} } end
    return byType[animalType]
end

function RLMarketCandidateLists.loadFromXMLFile(xmlFile, rootKey)
    local lists, seen = {}, {}
    xmlFile:iterate(rootKey .. ".marketCandidates.entry", function(_, key)
        local farmId = xmlFile:getInt(key .. "#farmId")
        local animalType = xmlFile:getString(key .. "#animalType")
        local animalId = xmlFile:getString(key .. "#animalId")
        if farmId == nil or farmId < 0 or animalType == nil or animalType == ""
            or animalId == nil or animalId == "" then return end

        local list = RLMarketCandidateLists.getList(lists, farmId, animalType)
        if seen[list] == nil then seen[list] = {} end
        if seen[list][animalId] then return end
        seen[list][animalId] = true
        local label = xmlFile:getString(key .. "#label")
        list.entries[#list.entries + 1] = {
            key = animalId,
            label = label ~= nil and label ~= "" and label or animalId,
        }
    end)
    return lists
end

function RLMarketCandidateLists.saveToXMLFile(xmlFile, rootKey, lists)
    local groups = {}
    for farmId, byType in pairs(lists) do
        for animalType, list in pairs(byType) do
            if #list.entries > 0 then
                groups[#groups + 1] = { farmId = farmId, animalType = animalType, entries = list.entries }
            end
        end
    end
    table.sort(groups, function(left, right)
        if left.farmId ~= right.farmId then return left.farmId < right.farmId end
        return left.animalType < right.animalType
    end)

    local index = 0
    for _, group in ipairs(groups) do
        for _, entry in ipairs(group.entries) do
            local key = string.format("%s.marketCandidates.entry(%d)", rootKey, index)
            xmlFile:setInt(key .. "#farmId", group.farmId)
            xmlFile:setString(key .. "#animalType", group.animalType)
            xmlFile:setString(key .. "#animalId", entry.key)
            xmlFile:setString(key .. "#label", entry.label)
            index = index + 1
        end
    end
end
