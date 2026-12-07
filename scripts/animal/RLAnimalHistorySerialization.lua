-- XML boundary for RLAnimalHistoryRegistry. Kept separate for plain-Lua tests.
local Log = RmLogging.getLogger("RLRM")
RLAnimalHistorySerialization = { XML_BASE_KEY = "rm_RlAnimalHistory" }

local function writeDate(xmlFile, key, date)
    if date == nil then return end
    if date.day ~= nil then xmlFile:setInt(key .. "#day", date.day) end
    if date.month ~= nil then xmlFile:setInt(key .. "#month", date.month) end
    if date.year ~= nil then xmlFile:setInt(key .. "#year", date.year) end
end
function RLAnimalHistorySerialization.saveToXMLFile(xmlFile, baseKey, registry)
    if xmlFile == nil or registry == nil then return 0 end
    local records = registry:recordsSorted()
    for index, record in ipairs(records) do
        local key = string.format("%s.record(%d)", baseKey, index - 1)
        xmlFile:setString(key .. "#id", record.id); xmlFile:setString(key .. "#origin", record.origin or "unknown")
        xmlFile:setString(key .. "#snapshotKind", record.snapshotKind or "observed"); xmlFile:setInt(key .. "#births", record.births or 0); xmlFile:setInt(key .. "#offspring", record.offspring or 0)
        for trait, value in pairs(record.birthGenetics or {}) do xmlFile:setFloat(key .. ".birthGenetics#" .. trait, value) end
        writeDate(xmlFile, key .. ".lastBirth", record.lastBirth)
        if record.purchase ~= nil then
            xmlFile:setInt(key .. ".purchase#priceCents", record.purchase.priceCents)
            xmlFile:setInt(key .. ".purchase#transportCents", record.purchase.transportCents)
            if record.purchase.transportMode ~= nil then
                xmlFile:setString(key .. ".purchase#transportMode", record.purchase.transportMode)
            end
        end
        if record.death ~= nil then xmlFile:setString(key .. ".death#reason", record.death.reason or "unknown"); writeDate(xmlFile, key .. ".death", record.death) end
        for monthlyIndex, snapshot in ipairs(record.monthly or {}) do
            local monthlyKey = string.format("%s.monthly(%d)", key, monthlyIndex - 1)
            xmlFile:setInt(monthlyKey .. "#month", snapshot.month); xmlFile:setInt(monthlyKey .. "#year", snapshot.year)
            if snapshot.weight ~= nil then xmlFile:setFloat(monthlyKey .. "#weight", snapshot.weight) end
            if snapshot.health ~= nil then xmlFile:setFloat(monthlyKey .. "#health", snapshot.health) end
            if snapshot.sellValue ~= nil then xmlFile:setFloat(monthlyKey .. "#sellValue", snapshot.sellValue) end
            if snapshot.dailyGain ~= nil then xmlFile:setFloat(monthlyKey .. "#dailyGain", snapshot.dailyGain) end
            if snapshot.foodLiters ~= nil then xmlFile:setFloat(monthlyKey .. "#foodLiters", snapshot.foodLiters) end
        end
        for eventIndex, event in ipairs(record.healthEvents or {}) do
            local eventKey = string.format("%s.healthEvent(%d)", key, eventIndex - 1)
            xmlFile:setString(eventKey .. "#disease", event.disease); xmlFile:setString(eventKey .. "#outcome", event.outcome or "observed")
            writeDate(xmlFile, eventKey, event)
            if event.immunityMonths ~= nil then xmlFile:setInt(eventKey .. "#immunityMonths", event.immunityMonths) end
        end
        local diseaseIndex = 0; for title, count in pairs(record.diseases or {}) do xmlFile:setString(string.format("%s.disease(%d)#title", key, diseaseIndex), title); xmlFile:setInt(string.format("%s.disease(%d)#count", key, diseaseIndex), count); diseaseIndex = diseaseIndex + 1 end
    end
    Log:debug("RLAnimalHistorySerialization: saved %d record(s)", #records); return #records
end
function RLAnimalHistorySerialization.loadFromXMLFile(xmlFile, baseKey, registry)
    if xmlFile == nil or registry == nil then return 0 end
    local loaded = 0
    xmlFile:iterate(baseKey .. ".record", function(_, key)
        local id = xmlFile:getString(key .. "#id")
        if id == nil or id == "" then return end
        local record = { id = id, origin = xmlFile:getString(key .. "#origin") or "unknown", snapshotKind = xmlFile:getString(key .. "#snapshotKind") or "observed", births = xmlFile:getInt(key .. "#births", 0), offspring = xmlFile:getInt(key .. "#offspring", 0), birthGenetics = {}, diseases = {} }
        for _, trait in ipairs({ "metabolism", "fertility", "health", "quality", "productivity" }) do local value = xmlFile:getFloat(key .. ".birthGenetics#" .. trait); if value ~= nil then record.birthGenetics[trait] = value end end
        local day = xmlFile:getInt(key .. ".lastBirth#day"); if day ~= nil then record.lastBirth = { day = day, month = xmlFile:getInt(key .. ".lastBirth#month"), year = xmlFile:getInt(key .. ".lastBirth#year") } end
        local reason = xmlFile:getString(key .. ".death#reason"); if reason ~= nil then record.death = { reason = reason, day = xmlFile:getInt(key .. ".death#day"), month = xmlFile:getInt(key .. ".death#month"), year = xmlFile:getInt(key .. ".death#year") } end
        xmlFile:iterate(key .. ".disease", function(_, diseaseKey) local title = xmlFile:getString(diseaseKey .. "#title"); if title ~= nil then record.diseases[title] = xmlFile:getInt(diseaseKey .. "#count", 1) end end)
        record.monthly = {}
        xmlFile:iterate(key .. ".monthly", function(_, monthlyKey)
            table.insert(record.monthly, { month = xmlFile:getInt(monthlyKey .. "#month"), year = xmlFile:getInt(monthlyKey .. "#year"), weight = xmlFile:getFloat(monthlyKey .. "#weight"), health = xmlFile:getFloat(monthlyKey .. "#health"), sellValue = xmlFile:getFloat(monthlyKey .. "#sellValue"), dailyGain = xmlFile:getFloat(monthlyKey .. "#dailyGain"), foodLiters = xmlFile:getFloat(monthlyKey .. "#foodLiters") })
        end)
        record.healthEvents = {}
        xmlFile:iterate(key .. ".healthEvent", function(_, eventKey)
            local disease = xmlFile:getString(eventKey .. "#disease")
            if disease ~= nil then table.insert(record.healthEvents, { disease = disease, outcome = xmlFile:getString(eventKey .. "#outcome") or "observed", day = xmlFile:getInt(eventKey .. "#day"), month = xmlFile:getInt(eventKey .. "#month"), year = xmlFile:getInt(eventKey .. "#year"), immunityMonths = xmlFile:getInt(eventKey .. "#immunityMonths") }) end
        end)
        if registry:observe(record) then
            local stored = registry.records[id]
            stored.births, stored.offspring, stored.lastBirth = record.births, record.offspring, record.lastBirth
            stored.death, stored.diseases = record.death, record.diseases
            stored.monthly, stored.healthEvents = record.monthly, record.healthEvents
            registry:recordPurchase(id, xmlFile:getInt(key .. ".purchase#priceCents"),
                xmlFile:getInt(key .. ".purchase#transportCents"), xmlFile:getString(key .. ".purchase#transportMode"))
            loaded = loaded + 1
        end
    end)
    Log:debug("RLAnimalHistorySerialization: loaded %d record(s)", loaded); return loaded
end
g_rlAnimalHistoryRegistry = g_rlAnimalHistoryRegistry or RLAnimalHistoryRegistry.new()
