--[[
    RLAnimalInfoService.lua
    Display and mutation service for the RL Tabbed Menu Info tab.

    Read-only:
      * getHusbandryDisplay(husbandry, farmId) -> pen column payload
      * sumFoodTotals(foodInfos, meadowInfo)   -> store, meadow and total food litres
      * getAnimalDisplay(animal, husbandry)    -> animal column payload
      * getFarmBalance(farmId)                 -> integer money or nil

    Mutations:
      * toggleMonitor(animal)         -> active, removed
      * renameAnimal(animal, newName) -> nil
]]

RLAnimalInfoService = {}

local Log = RmLogging.getLogger("RLRM")

-- =============================================================================
-- Internal helpers
-- =============================================================================

--- Return a reference to the animalSystem, or nil if the mission isn't ready.
--- @return table|nil
local function getAnimalSystem()
    if g_currentMission == nil then return nil end
    return g_currentMission.animalSystem
end

--- Legacy saves can store missing parent IDs as strings or numbers.
local function hasKnownParentId(id)
    return id ~= nil and id ~= "" and id ~= "-1" and id ~= "0" and id ~= -1 and id ~= 0
end

--- Build one pedigree row. Missing parents render as a localization key.
--- @param labelKey string
--- @param id string|number|nil
--- @return table row
local function buildParentRow(labelKey, id)
    local row = { labelKey = labelKey }
    if hasKnownParentId(id) then
        row.idText = tostring(id)
    else
        row.unknownKey = "rl_ui_unknown"
    end
    return row
end

--- Build the children pedigree row. Counts entries in animal.children.
--- @param animal table
--- @return table row
local function buildChildrenRow(animal)
    local count = 0
    if type(animal.children) == "table" then count = #animal.children end
    return {
        labelKey = "rl_menu_info_children",
        count    = count,
    }
end

-- Gated on `diseasesEnabled` like the card icons and the HUD box: with diseases off, a frozen
-- record here would claim an animal is sick while every other surface disagrees. The nil-manager
-- arm is cheap symmetry, not a claim the tree is nil-safe.
--- Disease rows for read-only display, one per record a player may see, named from its model entry.
--- @param animal table
--- @return table rows
local function buildDiseaseRows(animal)
    local rows = {}
    if g_diseaseManager == nil or not g_diseaseManager.diseasesEnabled then
        Log:trace("RLAnimalInfoService.buildDiseaseRows: no rows, reason=diseases disabled")
        return rows
    end
    if animal == nil or type(animal.diseases) ~= "table" then return rows end
    -- Only what `Disease.isVisibleToPlayer` admits, the rule the HUD and the dialog share. The
    -- model and getStatus guards only ever cover a hand-built fixture, so an assert against their
    -- fallback measures the fallback rather than the row.
    local hidden = 0
    for _, disease in ipairs(animal.diseases) do
        if disease ~= nil and disease.model ~= nil then
            if not Disease.isVisibleToPlayer(disease) then
                hidden = hidden + 1
            else
                local status = ""
                if disease.getStatus ~= nil then
                    local ok, statusText = pcall(function() return disease:getStatus() end)
                    if ok and statusText ~= nil then status = statusText end
                end
                table.insert(rows, {
                    name   = disease.model.name or "",
                    status = status,
                })
            end
        end
    end
    if hidden > 0 then
        Log:trace("RLAnimalInfoService.buildDiseaseRows: hid %d incubating record(s) (farmId=%s uniqueId=%s)",
            hidden, tostring(animal.farmId), tostring(animal.uniqueId))
    end
    return rows
end

local function formatSaleValue(animal)
    if animal.getSellPrice ~= nil then
        local ok, value = pcall(function() return animal:getSellPrice() end)
        if ok and type(value) == "number" then
            return g_i18n:formatMoney(value, 0, true, false)
        end
    end
    return g_i18n:getText("rl_decision_not_available")
end

local function getMarketGeneticsScore(value)
    if type(value) ~= "number" then return nil end
    return RLGeneticsFormatter.toNumericValue(value)
end

local function formatWeight(weight)
    return g_i18n:formatNumber(weight, 0) .. " kg"
end

local function formatExpectedCalving(expected)
    if expected == nil or type(expected.day) ~= "number" or type(expected.month) ~= "number"
        or type(expected.year) ~= "number" or expected.month < 1 or expected.month > 12 then return nil end
    return string.format("%d/%d/%d", expected.day, expected.month, expected.year + RLConstants.START_YEAR.FULL)
end

local function getFirstCalvingText(animal, subType, expected, expectedText, environment)
    if animal.isLactating then return g_i18n:getText("rl_market_calving_lactating") end
    if animal.isParent then return g_i18n:getText("rl_market_calving_already_calved") end

    if animal.isPregnant then
        if expectedText == nil then return g_i18n:getText("rl_decision_not_recorded") end
        if environment == nil then return expectedText end
        local month, year = RLCalendar.getMonthAndYear(environment)
        local months = (expected.year - year) * 12 + expected.month - month
        if months < 0 then return g_i18n:getText("rl_market_calving_overdue") end
        if months == 0 then return g_i18n:getText("rl_market_calving_this_month") end
        return string.format(g_i18n:getText("rl_market_calving_in"), g_i18n:formatNumMonth(months))
    end

    local fertility = animal.genetics and animal.genetics.fertility
    if animal.isCastrated or (type(fertility) == "number" and fertility <= 0)
        or (subType and subType.supportsReproduction == false) then
        return g_i18n:getText("rl_market_calving_infertile")
    end
    local minAge = subType and subType.reproductionMinAgeMonth
    local duration = subType and subType.reproductionDurationMonth
    if type(animal.age) ~= "number" or type(minAge) ~= "number" or minAge < 0
        or type(duration) ~= "number" or duration <= 0 then
        return g_i18n:getText("rl_decision_not_recorded")
    end

    local earliest = math.ceil(math.max(0, minAge - animal.age) + duration)
    return string.format(g_i18n:getText("rl_market_calving_window"), earliest, earliest + 2), true
end

--- Present the live data available in the market without reading farm history.
function RLAnimalInfoService.getMarketDecisionRows(animal, buyPrice, transportFee, environment)
    local age = animal.age
    local genetics = animal.genetics or {}
    local isCattle = animal.animalTypeIndex == AnimalType.COW
    local isCow = isCattle and animal.gender == "female"
    local subType = isCattle and animal.getSubType and animal:getSubType()
    local calvingEstimated = false
    local rows = {
        { labelKey = "rl_decision_buy_price", valueText = g_i18n:formatMoney(buyPrice, 0, true, true) },
        { labelKey = "rl_market_transport_fee", valueText = g_i18n:formatMoney(transportFee, 0, true, true) },
        { labelKey = "rl_market_total_cost", valueText = g_i18n:formatMoney(buyPrice + transportFee, 0, true, true),
            numericValue = buyPrice + transportFee },
        { labelKey = "rl_decision_resale_value", valueText = formatSaleValue(animal) },
    }

    if type(age) == "number" then
        rows[#rows + 1] = { labelKey = "ui_age", valueText = g_i18n:formatNumMonth(age) }
    end
    if animal.getHealthFactor ~= nil then
        local health = animal:getHealthFactor() * 100
        rows[#rows + 1] = { labelKey = "rl_market_current_health",
            valueText = g_i18n:formatNumber(health, 0) .. " %", numericValue = health }
    end

    local fertility = not animal.isCastrated and getMarketGeneticsScore(genetics.fertility) or nil
    if fertility ~= nil or animal.isCastrated then
        rows[#rows + 1] = { labelKey = "rl_market_genetic_fertility", numericValue = fertility,
            valueText = animal.isCastrated and g_i18n:getText("rl_ui_castrated") or tostring(fertility) }
    end
    local milk = isCattle and getMarketGeneticsScore(genetics.productivity) or nil
    if milk ~= nil then
        rows[#rows + 1] = { labelKey = "rl_market_milk_genetics", valueText = tostring(milk), numericValue = milk }
    end
    local meat = getMarketGeneticsScore(genetics.quality)
    if meat ~= nil then
        rows[#rows + 1] = { labelKey = "rl_market_meat_genetics", valueText = tostring(meat), numericValue = meat }
    end

    if isCattle then
        local minAge = subType and subType.reproductionMinAgeMonth
        if type(minAge) == "number" and minAge > 0 and not animal.isCastrated then
            rows[#rows + 1] = { labelKey = "rl_market_breeding_age", valueText = g_i18n:formatNumMonth(minAge) }
        end
    end
    if isCow then
        local pregnant = g_i18n:getText(animal.isPregnant and "rl_ui_yes" or "rl_ui_no")
        local expected = animal.isPregnant and animal.pregnancy and animal.pregnancy.expected
        local expectedText = formatExpectedCalving(expected or nil)
        if expectedText ~= nil then pregnant = string.format("%s (%s)", pregnant, expectedText) end
        rows[#rows + 1] = { labelKey = "rl_ui_pregnant", valueText = pregnant }
        rows[#rows + 1] = { labelKey = "rl_ui_lactating", valueText = g_i18n:getText(animal.isLactating and "rl_ui_yes" or "rl_ui_no") }
        local calvingText
        calvingText, calvingEstimated = getFirstCalvingText(animal, subType, expected, expectedText, environment)
        rows[#rows + 1] = { labelKey = "rl_market_first_calving", valueText = calvingText }
        if animal.isParent and type(animal.monthsSinceLastBirth) == "number" then
            rows[#rows + 1] = {
                labelKey = "rl_decision_last_birth",
                valueText = string.format(g_i18n:getText("rl_decision_months_ago"),
                    g_i18n:formatNumMonth(animal.monthsSinceLastBirth)),
            }
        end
    end

    local weight, targetWeight = animal.weight, animal.targetWeight
    if type(weight) == "number" and weight > 0 then
        rows[#rows + 1] = { labelKey = "rl_ui_weight", valueText = formatWeight(weight), numericValue = weight }
        if type(targetWeight) == "number" and targetWeight > 0 then
            local remaining = RLAnimalBuyService.getWeightRemaining(animal)
            rows[#rows + 1] = { labelKey = "rl_market_target_weight", valueText = formatWeight(targetWeight) }
            rows[#rows + 1] = { labelKey = "rl_market_remaining_weight",
                valueText = formatWeight(remaining), numericValue = remaining }
        end
        local pricePerKg = RLAnimalBuyService.getPricePerKg(animal, buyPrice)
        rows[#rows + 1] = { labelKey = "rl_market_price_per_kg",
            valueText = g_i18n:formatMoney(pricePerKg, 2, true, false) .. "/kg", numericValue = pricePerKg }
    end

    return rows, calvingEstimated == true
end

local marketComparisonMetrics = {
    rl_market_total_cost = { money = true, direction = -1 },
    rl_market_current_health = { unit = " pp", direction = 1 },
    rl_market_genetic_fertility = { unit = " pts", objective = "replacement", direction = 1 },
    rl_market_milk_genetics = { unit = " pts", objective = "replacement", direction = 1 },
    rl_market_meat_genetics = { unit = " pts", objective = "fattening", direction = 1 },
    rl_ui_weight = { unit = " kg" },
    rl_market_remaining_weight = { unit = " kg", objective = "fattening" },
    rl_market_price_per_kg = { money = true, precision = 2, unit = "/kg", objective = "fattening", direction = -1 },
}

local marketSummaryCommon = {
    rl_decision_buy_price = true,
    rl_market_transport_fee = true,
    rl_market_total_cost = true,
    ui_age = true,
    rl_market_current_health = true,
}

local marketSummaryByObjective = {
    all = { rl_market_genetic_fertility = true, rl_market_milk_genetics = true,
        rl_market_first_calving = true, rl_ui_weight = true },
    replacement = { rl_market_genetic_fertility = true, rl_market_milk_genetics = true,
        rl_ui_pregnant = true, rl_market_first_calving = true },
    fattening = { rl_market_meat_genetics = true, rl_ui_weight = true,
        rl_market_remaining_weight = true, rl_market_price_per_kg = true },
}

function RLAnimalInfoService.getMarketSummaryRows(rows, objective)
    local summary = {}
    local relevant = marketSummaryByObjective[objective] or marketSummaryByObjective.all
    for _, row in ipairs(rows) do
        if marketSummaryCommon[row.labelKey] or relevant[row.labelKey] then
            summary[#summary + 1] = row
        end
    end
    return summary
end

local function getMarketDifference(metric, left, right, objective)
    if metric == nil or left == nil or right == nil then return nil end
    local precision = metric.precision or 0
    local scale = 10 ^ precision
    -- Subtract at display precision so the difference agrees with the visible values.
    local difference = math.floor(right * scale + 0.5) - math.floor(left * scale + 0.5)
    local magnitude = math.abs(difference) / scale
    local sign = difference > 0 and "+" or (difference < 0 and "−" or "")
    local formatted = metric.money and g_i18n:formatMoney(magnitude, precision, true, false)
        or g_i18n:formatNumber(magnitude, precision)

    local tone = "neutral"
    local isPriority = metric.objective ~= nil and metric.objective == objective
        or (metric.objective == nil and metric.direction ~= nil)
    if difference ~= 0 and isPriority then
        if metric.direction ~= nil then
            tone = difference * metric.direction > 0 and "favorable" or "unfavorable"
        else
            tone = "highlight"
        end
    end
    return sign .. formatted .. (metric.unit or ""), tone
end

--- Align optional rows by label so comparing different animals preserves the meaning of each value.
function RLAnimalInfoService.alignMarketDecisionRows(leftRows, rightRows, objective)
    local rows, byLabel, numbers = {}, {}, {}
    for _, row in ipairs(leftRows) do
        local entry = { labelKey = row.labelKey, left = row.valueText }
        rows[#rows + 1] = entry
        byLabel[row.labelKey] = entry
        numbers[row.labelKey] = row.numericValue
    end
    local previousIndex = 0
    for _, row in ipairs(rightRows) do
        local entry = byLabel[row.labelKey]
        if entry == nil then
            entry = { labelKey = row.labelKey }
            table.insert(rows, previousIndex + 1, entry)
        end
        entry.right = row.valueText
        entry.difference, entry.differenceTone = getMarketDifference(marketComparisonMetrics[row.labelKey],
            numbers[row.labelKey], row.numericValue, objective)
        for index = previousIndex + 1, #rows do
            if rows[index] == entry then
                previousIndex = index
                break
            end
        end
    end
    return rows
end

--- Combine durable decision facts with values that must remain live, notably sale price.
local function buildDecisionRows(animal)
    local history = nil
    if g_rlAnimalHistoryRegistry ~= nil and animal.getIdentifiers ~= nil then history = g_rlAnimalHistoryRegistry:get(animal:getIdentifiers()) end
    local originKey = "rl_decision_origin_unknown"
    if history ~= nil then originKey = "rl_decision_origin_" .. (history.origin or "unknown") end
    local geneticsText = g_i18n:getText("rl_decision_not_recorded")
    if history ~= nil and next(history.birthGenetics or {}) ~= nil then
        local total, count = 0, 0
        for _, value in pairs(history.birthGenetics) do total = total + value; count = count + 1 end
        if count > 0 then geneticsText = string.format("%d%%", math.floor((total / count) * 100 + 0.5)) end
        if history.snapshotKind == "observed" then geneticsText = geneticsText .. " (" .. g_i18n:getText("rl_decision_observed") .. ")" end
    end
    local lastBirth = g_i18n:getText("rl_decision_never")
    if history ~= nil and history.lastBirth ~= nil then lastBirth = string.format("%d/%d/%d", history.lastBirth.day, history.lastBirth.month, history.lastBirth.year) end
    local diseaseText = g_i18n:getText("rl_decision_none")
    if history ~= nil and next(history.diseases or {}) ~= nil then
        local count = 0; for _, value in pairs(history.diseases) do count = count + value end
        diseaseText = string.format("%d", count)
    end
    local latestHealth = g_i18n:getText("rl_decision_none")
    if history ~= nil and #(history.healthEvents or {}) > 0 then
        local event = history.healthEvents[#history.healthEvents]
        latestHealth = string.format("%s: %s", event.disease, event.outcome)
        if event.immunityMonths ~= nil and event.immunityMonths > 0 then latestHealth = latestHealth .. string.format(" (%.1fm)", event.immunityMonths) end
    end
    local traceable, total = 0, 0
    if g_currentMission ~= nil and g_currentMission.husbandrySystem ~= nil then
        for _, pen in pairs(g_currentMission.husbandrySystem.placeables or {}) do
            for _, candidate in pairs(pen:getClusters() or {}) do
                if candidate.farmId == animal.farmId then
                    total = total + 1
                    if hasKnownParentId(candidate.motherId) and hasKnownParentId(candidate.fatherId) then
                        traceable = traceable + 1
                    end
                end
            end
        end
    end
    local rows = {
        { labelKey = "rl_decision_origin", valueKey = originKey },
        { labelKey = "rl_decision_sale_value", valueText = formatSaleValue(animal) },
        { labelKey = "rl_decision_birth_genetics", valueText = geneticsText },
        { labelKey = "rl_decision_births", valueText = tostring(history and history.births or 0) },
        { labelKey = "rl_decision_offspring", valueText = tostring(history and history.offspring or 0) },
        { labelKey = "rl_decision_last_birth", valueText = lastBirth },
        { labelKey = "rl_decision_health_history", valueText = diseaseText },
        { labelKey = "rl_decision_latest_health", valueText = latestHealth },
        { labelKey = "rl_decision_traceability", valueText = string.format("%d/%d", traceable, total) },
    }
    local purchase = history and history.purchase
    if purchase ~= nil then
        local transportLabel = purchase.transportMode == "ownTrailer" and "rl_decision_own_transport" or "rl_decision_paid_transport"
        rows[10] = { labelKey = "rl_decision_paid_price",
            valueText = g_i18n:formatMoney(purchase.priceCents / 100, 2, true, false) }
        rows[11] = { labelKey = transportLabel,
            valueText = g_i18n:formatMoney(purchase.transportCents / 100, 2, true, false) }
        rows[12] = { labelKey = "rl_decision_acquisition_cost",
            valueText = g_i18n:formatMoney((purchase.priceCents + purchase.transportCents) / 100, 2, true, false) }
    elseif history ~= nil and history.origin == "purchased" then
        rows[10] = { labelKey = "rl_decision_acquisition_cost", valueKey = "rl_decision_not_recorded" }
    end
    return rows
end

--- Build input rows for monitored animals.
--- @param animal table
--- @return table rows
local function buildInputRows(animal)
    local rows = {}
    if animal == nil or type(animal.input) ~= "table" then return rows end
    local daysPerMonth = g_currentMission.environment.daysPerPeriod
    for fillType, amount in pairs(animal.input) do
        local title = g_i18n:getText("rl_ui_input_" .. fillType)
        local valueText = RLAnimalDisplayHelper.formatAmountPerDay((amount * 24) / daysPerMonth)
        table.insert(rows, { title = title, valueText = valueText })
    end
    return rows
end

--- Build output rows for monitored animals. Maps "pallets" fillType to
--- species-specific l10n key (pallets_milk, pallets_wool, etc.).
--- @param animal table
--- @return table rows
local function buildOutputRows(animal)
    local rows = {}
    if animal == nil or type(animal.output) ~= "table" then return rows end
    local daysPerMonth = g_currentMission.environment.daysPerPeriod
    for fillType, amount in pairs(animal.output) do
        local outputText = fillType
        if fillType == "pallets" then
            if animal.animalTypeIndex == AnimalType.COW then outputText = "pallets_milk" end
            if animal.animalTypeIndex == AnimalType.SHEEP then
                outputText = (animal.subType == "GOAT") and "pallets_goatMilk" or "pallets_wool"
            end
            if animal.animalTypeIndex == AnimalType.CHICKEN then outputText = "pallets_eggs" end
        end
        local title = g_i18n:getText("rl_ui_output_" .. outputText)
        local valueText = RLAnimalDisplayHelper.formatAmountPerDay((amount * 24) / daysPerMonth)
        table.insert(rows, { title = title, valueText = valueText })
    end
    return rows
end

-- Reproduce eligibility comes from statRows via getAnimalInfos; not duplicated here.

-- =============================================================================
-- Husbandry display
-- =============================================================================

-- The meadow entry is matched by table identity, never by flag or title. Its capacity is 0 or
-- stale, so it stays out of the store capacity and ratio.
--- Sum a pen's food entries into store and meadow litres.
--- @param foodInfos table entries from getFoodInfos
--- @param meadowInfo table|nil the pen's meadow food entry
--- @return table totals { storeValue, storeCapacity, storeRatio, meadowValue, totalValue }
function RLAnimalInfoService.sumFoodTotals(foodInfos, meadowInfo)
    local storeValue = 0
    local storeCapacity = 0
    local meadowValue = 0
    for _, info in ipairs(foodInfos) do
        if meadowInfo ~= nil and info == meadowInfo then
            meadowValue = meadowValue + (info.value or 0)
        elseif not info.ignoreCapacity then
            storeCapacity = math.max(info.capacity or 0, storeCapacity)
            storeValue = storeValue + (info.value or 0)
        end
    end

    local storeRatio = 0
    if storeCapacity > 0 then
        storeRatio = storeValue / storeCapacity
    end
    local totalValue = storeValue + meadowValue

    Log:trace("RLAnimalInfoService.sumFoodTotals: store=%.2f storeCapacity=%.2f storeRatio=%.4f"
        .. " meadow=%.2f total=%.2f", storeValue, storeCapacity, storeRatio, meadowValue, totalValue)

    return {
        storeValue    = storeValue,
        storeCapacity = storeCapacity,
        storeRatio    = storeRatio,
        meadowValue   = meadowValue,
        totalValue    = totalValue,
    }
end

--- Build the pen-column payload for a husbandry.
---
--- Returns:
---   {
---     name              = string,              -- pen display name
---     countText         = string,              -- "current/max", or "current" if max unknown
---     penImageFilename  = string|nil,          -- nil -> frame hides icon
---     conditionInfos    = table (passed through from husbandry:getConditionInfos),
---     foodInfos         = table (passed through from husbandry:getFoodInfos),
---     foodTotalValue    = number,              -- store litres plus the pen's meadow litres
---     foodTotalCapacity = number,              -- store only
---     foodTotalRatio    = number,              -- store only
---   }
---
--- conditionInfos / foodInfos are pure pass-throughs (RL does not override
--- those husbandry methods); this builder adds the name/count composition and
--- takes the food totals from sumFoodTotals.
---
--- @param husbandry table|nil
--- @param farmId number|nil
--- @return table|nil display, nil if husbandry is nil
function RLAnimalInfoService.getHusbandryDisplay(husbandry, farmId)
    if husbandry == nil then
        Log:trace("RLAnimalInfoService.getHusbandryDisplay: nil husbandry")
        return nil
    end

    local name = ""
    if husbandry.getName ~= nil then
        local ok, result = pcall(function() return husbandry:getName() end)
        if ok and result ~= nil then name = result end
    end

    local current, max = 0, nil
    if husbandry.getNumOfAnimals ~= nil then
        local ok, n = pcall(function() return husbandry:getNumOfAnimals() end)
        if ok and type(n) == "number" then current = n end
    end
    if husbandry.getMaxNumOfAnimals ~= nil then
        local ok, n = pcall(function() return husbandry:getMaxNumOfAnimals(nil) end)
        if ok and type(n) == "number" then max = n end
    end
    local countText = (max ~= nil) and string.format("%d/%d", current, max) or string.format("%d", current)

    local penImageFilename
    if husbandry.storeItem ~= nil then
        penImageFilename = husbandry.storeItem.imageFilename
    end

    local conditionInfos = {}
    if husbandry.getConditionInfos ~= nil then
        local ok, infos = pcall(function() return husbandry:getConditionInfos() end)
        if ok and type(infos) == "table" then conditionInfos = infos end
    end

    local foodInfos = {}
    if husbandry.getFoodInfos ~= nil then
        local ok, infos = pcall(function() return husbandry:getFoodInfos() end)
        if ok and type(infos) == "table" then foodInfos = infos end
    end

    -- The text, the alert colour and both forecasts count the meadow's grass; the bar
    -- (foodTotalRatio) measures the feed store only.
    local meadowInfo
    if husbandry.spec_husbandryMeadow ~= nil then
        meadowInfo = husbandry.spec_husbandryMeadow.foodInfo
    end
    local totals = RLAnimalInfoService.sumFoodTotals(foodInfos, meadowInfo)

    local foodMonthsRemaining
    if RLPenFeedForecast ~= nil and RLPenFeedForecast.getMonthsRemaining ~= nil then
        foodMonthsRemaining = RLPenFeedForecast.getMonthsRemaining(husbandry, totals.totalValue)
    end

    -- Real-days runway drives the low-feed colour alert (daysPerPeriod-stable);
    -- foodMonthsRemaining above still drives the at-a-glance months range label.
    local foodDaysRemaining
    if RLPenFeedForecast ~= nil and RLPenFeedForecast.getDaysRemaining ~= nil then
        foodDaysRemaining = RLPenFeedForecast.getDaysRemaining(husbandry, totals.totalValue)
    end

    Log:debug("RLAnimalInfoService.getHusbandryDisplay: farmId=%s husbandry='%s' count=%s"
        .. " store=%.2f meadow=%.2f total=%.2f",
        tostring(farmId), name, countText, totals.storeValue, totals.meadowValue, totals.totalValue)

    return {
        name                = name,
        countText           = countText,
        penImageFilename    = penImageFilename,
        conditionInfos      = conditionInfos,
        foodInfos           = foodInfos,
        foodTotalValue      = totals.totalValue,
        foodTotalCapacity   = totals.storeCapacity,
        foodTotalRatio      = totals.storeRatio,
        foodMonthsRemaining = foodMonthsRemaining,
        foodDaysRemaining   = foodDaysRemaining,
    }
end

-- =============================================================================
-- Animal display
-- =============================================================================

--- Build the animal-column payload for a cluster/animal.
---
--- Returns:
---   {
---     typeName             = string,
---     animalImageFilename  = string|nil, -- nil -> frame hides image
---     ageText              = string,
---     canReproduceKey      = string|nil, -- nil -> hide row
---     description          = string,
---     diseaseRows          = table,
---     pedigreeMother       = table,      -- { labelKey, idText|nil, unknownKey|nil }
---     pedigreeFather       = table,
---     pedigreeChildren     = table,      -- { labelKey, count }
---     geneticsRows         = table,      -- from RLGeneticsFormatter.format
---     hasMonitor           = boolean,
---     inputRows            = table,      -- { {title, valueText}, ... }
---     outputRows           = table,      -- { {title, valueText}, ... }
---   }
---
--- Calls g_currentMission.animalSystem for visual + subType lookup. Returns
--- nil animalImageFilename when the visual lookup is nil (frame hides the
--- image); other fields still render.
---
--- @param animal table|nil
--- @param husbandry table|nil
--- @param includeFarmDecisionRows boolean|nil Pass false when the frame has no farm decision panel.
--- @return table|nil display, nil if animal is nil
function RLAnimalInfoService.getAnimalDisplay(animal, husbandry, includeFarmDecisionRows)
    if animal == nil then
        Log:trace("RLAnimalInfoService.getAnimalDisplay: nil animal")
        return nil
    end

    Log:debug("RLAnimalInfoService.getAnimalDisplay: farmId=%s uniqueId=%s animalType=%s",
        tostring(animal.farmId), tostring(animal.uniqueId), tostring(animal.animalTypeIndex))

    local animalSystem = getAnimalSystem()
    local subTypeIndex = nil
    if animal.getSubTypeIndex ~= nil then
        local ok, result = pcall(function() return animal:getSubTypeIndex() end)
        if ok then subTypeIndex = result end
    elseif animal.subTypeIndex ~= nil then
        subTypeIndex = animal.subTypeIndex
    end

    local subType
    if animalSystem ~= nil and subTypeIndex ~= nil and animalSystem.getSubTypeByIndex ~= nil then
        subType = animalSystem:getSubTypeByIndex(subTypeIndex)
    end

    local age = 0
    if animal.getAge ~= nil then
        local ok, result = pcall(function() return animal:getAge() end)
        if ok and type(result) == "number" then age = result end
    elseif type(animal.age) == "number" then
        age = animal.age
    end

    local visual
    if animalSystem ~= nil and subTypeIndex ~= nil and animalSystem.getVisualByAge ~= nil then
        visual = animalSystem:getVisualByAge(subTypeIndex, age)
    end

    local animalImageFilename
    if visual ~= nil and visual.store ~= nil then
        animalImageFilename = visual.store.imageFilename
    else
        Log:trace("RLAnimalInfoService.getAnimalDisplay: no visual for subType=%s age=%d",
            tostring(subTypeIndex), age)
    end

    local typeName = ""
    if subType ~= nil and g_fillTypeManager ~= nil and g_fillTypeManager.getFillTypeTitleByIndex ~= nil then
        typeName = g_fillTypeManager:getFillTypeTitleByIndex(subType.fillTypeIndex) or ""
    end
    -- Animal custom name wins over species type name when present.
    if animal.getName ~= nil then
        local ok, customName = pcall(function() return animal:getName() end)
        if ok and customName ~= nil and customName ~= "" then typeName = customName end
    end

    -- Per-animal stat rows, shaped { title, valueText, ratio, invertedBar, disabled }.
    -- Variable length: it depends on monitor state, gender and husbandry capability.
    local statRows = {}
    if husbandry ~= nil and husbandry.getAnimalInfos ~= nil then
        local ok, result = pcall(function() return husbandry:getAnimalInfos(animal) end)
        if ok and type(result) == "table" then statRows = result end
    elseif animal.addInfos ~= nil then
        -- Nil-husbandry fallback for the Buy tab, where dealer animals have no source pen.
        -- forceShowAll includes the monitor-gated rows: a dealer animal carries no monitor,
        -- but the player needs full visibility at purchase time. pcall-guarded, because
        -- some branches reach a cluster system a fresh sale animal has not got.
        local ok, err = pcall(function() animal:addInfos(statRows, true) end)
        if not ok then
            Log:trace("RLAnimalInfoService.getAnimalDisplay: animal:addInfos failed for dealer animal, age-only fallback: %s", tostring(err))
            statRows = {}
        end
    end

    -- Age is always first, ungated. Animal:addInfos does not emit an age row,
    -- so inject it explicitly here for the new menu (which renders the whole
    -- list uniformly from statRows rather than a dedicated age widget).
    table.insert(statRows, 1, {
        title     = g_i18n:getText("ui_age"),
        valueText = g_i18n:formatNumMonth(age),
        value     = 1,
        ratio     = 1,
    })
    Log:trace("RLAnimalInfoService.getAnimalDisplay: injected age row, age=%d", age)

    local description = ""
    if husbandry ~= nil and husbandry.getAnimalDescription ~= nil then
        local ok, result = pcall(function() return husbandry:getAnimalDescription(animal) end)
        if ok and result ~= nil then description = result end
    elseif visual ~= nil and visual.store ~= nil and visual.store.description ~= nil then
        -- Nil-husbandry fallback for the Buy tab: use the breed lore text
        -- from the visual config (visual.store.description).
        -- The base loader can resolve this mod string against the game's translation file.
        description = visual.store.description:gsub("Missing 'rl_descriptionCowReproduction' in l10n_[%w_%-]+%.xml", function()
            return g_i18n:getText("rl_descriptionCowReproduction")
        end)
    end

    local geneticsRows = {}
    if RLGeneticsFormatter ~= nil and RLGeneticsFormatter.format ~= nil then
        geneticsRows = RLGeneticsFormatter.format(animal.genetics, animal.animalTypeIndex, animal.subType)
    end
    if animal.isCastrated then
        for index, row in ipairs(geneticsRows) do
            if row.labelKey == "rl_ui_fertility" then
                geneticsRows[index] = { labelKey = "rl_decision_reproduction", valueText = g_i18n:getText("rl_decision_reproduction_disabled"), colorKey = "neutral" }
                break
            end
        end
    end

    local hasMonitor = animal.monitor ~= nil
        and (animal.monitor.active or animal.monitor.removed)

    return {
        typeName             = typeName,
        animalImageFilename  = animalImageFilename,
        statRows             = statRows,
        description          = description,
        diseaseRows          = buildDiseaseRows(animal),
        pedigreeMother       = buildParentRow("rl_ui_mother", animal.motherId),
        pedigreeFather       = buildParentRow("rl_ui_father", animal.fatherId),
        pedigreeChildren     = buildChildrenRow(animal),
        geneticsRows         = geneticsRows,
        decisionRows         = includeFarmDecisionRows ~= false and buildDecisionRows(animal) or nil,
        hasMonitor           = hasMonitor,
        inputRows            = hasMonitor and buildInputRows(animal) or {},
        outputRows           = hasMonitor and buildOutputRows(animal) or {},
    }
end

-- =============================================================================
-- Farm balance
-- =============================================================================

--- Return the current player's farm id, or nil if no mission context exists.
--- @return number|nil farmId
function RLAnimalInfoService.getCurrentFarmId()
    if g_currentMission == nil or g_currentMission.getFarmId == nil then
        return nil
    end
    return g_currentMission:getFarmId()
end

--- Return the integer money balance for a farm, or nil if the farm is
--- missing (frame hides the money box on nil).
--- @param farmId number|nil
--- @return number|nil money
function RLAnimalInfoService.getFarmBalance(farmId)
    if farmId == nil or farmId == 0 then return nil end
    if g_farmManager == nil or g_farmManager.getFarmById == nil then return nil end

    local farm = g_farmManager:getFarmById(farmId)
    if farm == nil then
        Log:trace("RLAnimalInfoService.getFarmBalance: no farm for farmId=%s", tostring(farmId))
        return nil
    end

    Log:debug("RLAnimalInfoService.getFarmBalance: farmId=%s money=%s",
        tostring(farmId), tostring(farm.money))
    return farm.money
end

-- =============================================================================
-- Mutations
-- =============================================================================

--- Toggle monitor state. Same code path as AnimalScreen:onClickMonitor.
--- @param animal table
--- @return boolean|nil active  New monitor.active, or nil if animal was nil
--- @return boolean|nil removed New monitor.removed
function RLAnimalInfoService.toggleMonitor(animal)
    if animal == nil then
        Log:trace("RLAnimalInfoService.toggleMonitor: nil animal, skipping")
        return nil, nil
    end

    local monitor = animal.monitor
    if monitor == nil then
        Log:trace("RLAnimalInfoService.toggleMonitor: nil monitor, skipping")
        return nil, nil
    end

    monitor.active = not monitor.active
    monitor.removed = not monitor.active

    if animal.updateVisualMonitor ~= nil then
        animal:updateVisualMonitor()
    end

    local owner = animal.clusterSystem and animal.clusterSystem.owner
    if owner ~= nil then
        AnimalMonitorEvent.sendEvent(owner, animal, monitor.active, monitor.removed)
    else
        Log:trace("RLAnimalInfoService.toggleMonitor: no clusterSystem.owner, event skipped")
    end

    Log:debug("RLAnimalInfoService.toggleMonitor: farmId=%s uniqueId=%s active=%s removed=%s",
        tostring(animal.farmId), tostring(animal.uniqueId),
        tostring(monitor.active), tostring(monitor.removed))
    return monitor.active, monitor.removed
end

--- Rename an animal (or clear its name). Same code path as AnimalScreen:changeName.
--- Empty string is treated as nil (deletes the name).
--- @param animal table
--- @param newName string|nil
function RLAnimalInfoService.renameAnimal(animal, newName)
    if animal == nil then
        Log:trace("RLAnimalInfoService.renameAnimal: nil animal, skipping")
        return
    end

    local text = (newName ~= nil and newName ~= "") and newName or nil

    if text ~= nil or animal.name ~= nil then
        if text == nil then
            animal:addMessage("NAME_DELETED", { animal.name })
        elseif animal.name == nil then
            animal:addMessage("NAME_ADDED", { text })
        elseif animal.name ~= text then
            animal:addMessage("NAME_CHANGE", { animal.name, text })
        end
    end

    animal.name = text

    if animal.updateVisualRightEarTag ~= nil then
        animal:updateVisualRightEarTag()
    end

    local owner = animal.clusterSystem and animal.clusterSystem.owner
    if owner ~= nil then
        AnimalNameChangeEvent.sendEvent(owner, animal, text)
    else
        Log:trace("RLAnimalInfoService.renameAnimal: no clusterSystem.owner, event skipped")
    end

    Log:debug("RLAnimalInfoService.renameAnimal: farmId=%s uniqueId=%s name=%s",
        tostring(animal.farmId), tostring(animal.uniqueId), tostring(text))
end

--- Mark or unmark an animal. Same code path as AnimalScreen:onClickMark.
--- Pass key=nil, active=false to clear all marks (including Herdsman) -- by design.
--- @param animal table
--- @param key string|nil  Mark key ("PLAYER") or nil for clear-all
--- @param active boolean
function RLAnimalInfoService.markAnimal(animal, key, active)
    if animal == nil then
        Log:trace("RLAnimalInfoService.markAnimal: nil animal, skipping")
        return
    end

    animal:setMarked(key, active)

    local owner = animal.clusterSystem and animal.clusterSystem.owner
    if owner ~= nil then
        AnimalMarkEvent.sendEvent(owner, animal, key, active)
    else
        Log:trace("RLAnimalInfoService.markAnimal: no clusterSystem.owner, event skipped")
    end

    Log:debug("RLAnimalInfoService.markAnimal: farmId=%s uniqueId=%s key=%s active=%s",
        tostring(animal.farmId), tostring(animal.uniqueId), tostring(key), tostring(active))
end

--- Castrate an animal. Same code path as AnimalScreen:onClickCastrate.
--- @param animal table
function RLAnimalInfoService.castrateAnimal(animal)
    if animal == nil then
        Log:trace("RLAnimalInfoService.castrateAnimal: nil animal, skipping")
        return
    end

    animal.isCastrated = true
    animal.genetics.fertility = 0

    local owner = animal.clusterSystem and animal.clusterSystem.owner
    if owner ~= nil then
        AnimalCastrateEvent.sendEvent(owner, animal)
    else
        Log:trace("RLAnimalInfoService.castrateAnimal: no clusterSystem.owner, event skipped")
    end

    Log:debug("RLAnimalInfoService.castrateAnimal: farmId=%s uniqueId=%s",
        tostring(animal.farmId), tostring(animal.uniqueId))
end
