local previousMission = g_currentMission
local previousI18n = g_i18n
local previousLogging = RmLogging
local previousInfoService = RLAnimalInfoService
local previousBuyService = RLAnimalBuyService
local previousAnimalType = AnimalType
local previousHistory = g_rlAnimalHistoryRegistry
local previousGeneticsFormatter = RLGeneticsFormatter
local previousConstants = RLConstants
local previousCalendar = RLCalendar

local function noOp() end
RmLogging = { getLogger = function() return { debug = noOp, trace = noOp } end }
AnimalType = { COW = 1 }
RLGeneticsFormatter = { toNumericValue = function(value) return math.floor(value * 50) end }
RLConstants = { START_YEAR = { FULL = 2000 } }
g_i18n = {
    getText = function(_, key)
        if key == "rl_decision_months_ago" then return "%s ago" end
        if key == "rl_market_calving_window" then return "%d–%d months" end
        if key == "rl_market_calving_in" then return "In %s" end
        if key == "rl_descriptionCowReproduction" then return "Healthy cattle can breed." end
        return key
    end,
    formatNumMonth = function(_, age) return tostring(age) end,
    formatNumber = function(_, value) return tostring(math.floor(value)) end,
    formatMoney = function(_, amount, precision) return string.format("%." .. precision .. "f", amount) end,
}

dofile("scripts/gui/rlmenu/services/RLAnimalInfoService.lua")
dofile("scripts/gui/rlmenu/services/RLAnimalBuyService.lua")
dofile("scripts/utils/RLCalendar.lua")

local selected = { farmId = 1, motherId = "-1", fatherId = "-1" }
local clusters = {
    selected,
    { farmId = 1, motherId = "ES 1 1", fatherId = "ES 1 2" },
    { farmId = 1, motherId = "ES 1 1", fatherId = 0 },
    { farmId = 1, motherId = "0", fatherId = "ES 1 2" },
    { farmId = 2, motherId = "ES 2 1", fatherId = "ES 2 2" },
}
g_currentMission = {
    husbandrySystem = { placeables = { { getClusters = function() return clusters end } } },
}

local display = RLAnimalInfoService.getAnimalDisplay(selected)
local function byLabel(decisionRows)
    local rows = {}
    for _, row in ipairs(decisionRows) do
        rows[row.labelKey] = row
    end
    return rows
end
local rows = byLabel(display.decisionRows)

g_rlAnimalHistoryRegistry = {
    get = function() error("dealer previews must not query farm history") end,
}
local dealerCow = {
    animalTypeIndex = AnimalType.COW,
    gender = "female",
    age = 20,
    weight = 500,
    targetWeight = 650,
    genetics = { fertility = 1.4, productivity = 1.56, quality = 1.0 },
    isLactating = true,
    isParent = true,
    isPregnant = true,
    pregnancy = { expected = { day = 15, month = 8, year = 2 } },
    monthsSinceLastBirth = 3,
    getHealthFactor = function() return 0.75 end,
    getSellPrice = function() return 100 end,
    getIdentifiers = function() return "ES 1 1" end,
}
local cowRows = RLAnimalInfoService.getMarketDecisionRows(dealerCow, 125, 25)
local marketRows = byLabel(cowRows)

local dealerBull = { animalTypeIndex = AnimalType.COW, gender = "male", weight = 0, isCastrated = true }
local bullData = RLAnimalInfoService.getMarketDecisionRows(dealerBull, 75, 0)
local bullRows = byLabel(bullData)
local comparison = RLAnimalInfoService.alignMarketDecisionRows(bullData, cowRows)
local compared = byLabel(comparison)

local secondCow = {
    animalTypeIndex = AnimalType.COW,
    gender = "female",
    weight = 600,
    targetWeight = 780,
    genetics = { fertility = 1.34, productivity = 1.72, quality = 1.0 },
    getHealthFactor = function() return 0.72 end,
}
local secondCowRows = RLAnimalInfoService.getMarketDecisionRows(secondCow, 480, 20)
local replacement = byLabel(RLAnimalInfoService.alignMarketDecisionRows(cowRows, secondCowRows, "replacement"))
local fattening = byLabel(RLAnimalInfoService.alignMarketDecisionRows(secondCowRows, cowRows, "fattening"))
local singleAnimal = byLabel(RLAnimalInfoService.alignMarketDecisionRows(cowRows, {}))
local replacementSummary = byLabel(RLAnimalInfoService.getMarketSummaryRows(
    RLAnimalInfoService.alignMarketDecisionRows(cowRows, secondCowRows, "replacement"), "replacement"))
local fatteningSummary = byLabel(RLAnimalInfoService.getMarketSummaryRows(
    RLAnimalInfoService.alignMarketDecisionRows(cowRows, secondCowRows, "fattening"), "fattening"))

local heifer = {
    animalTypeIndex = AnimalType.COW, gender = "female", age = 12,
    genetics = { fertility = 1.0 },
    getSubType = function() return { supportsReproduction = true,
        reproductionMinAgeMonth = 18, reproductionDurationMonth = 9 } end,
}
local heiferRows, heiferEstimated = RLAnimalInfoService.getMarketDecisionRows(heifer, 100, 25)
assert(heiferEstimated and byLabel(heiferRows).rl_market_first_calving.valueText == "15–17 months")
heifer.age = 21
heiferRows = RLAnimalInfoService.getMarketDecisionRows(heifer, 100, 25)
assert(byLabel(heiferRows).rl_market_first_calving.valueText == "9–11 months")
heifer.isPregnant = true
heifer.pregnancy = { expected = { day = 15, month = 2, year = 3 } }
heiferRows, heiferEstimated = RLAnimalInfoService.getMarketDecisionRows(heifer, 100, 25,
    { currentPeriod = 10, currentYear = 2 })
assert(not heiferEstimated and byLabel(heiferRows).rl_market_first_calving.valueText == "In 2")
assert(byLabel(heiferRows).rl_ui_pregnant.valueText == "rl_ui_yes (15/2/2003)")
heifer.isPregnant, heifer.genetics.fertility = false, 0
heiferRows, heiferEstimated = RLAnimalInfoService.getMarketDecisionRows(heifer, 100, 25)
assert(not heiferEstimated and byLabel(heiferRows).rl_market_first_calving.valueText == "rl_market_calving_infertile")

g_rlAnimalHistoryRegistry = {
    get = function() return {
        origin = "purchased", purchase = { priceCents = 48000, transportCents = 0, transportMode = "ownTrailer" },
    } end,
}
local collectedRows = byLabel(RLAnimalInfoService.getAnimalDisplay(dealerCow).decisionRows)
g_currentMission.animalSystem = { getVisualByAge = function()
    return { store = { description = "Dairy cow. Missing 'rl_descriptionCowReproduction' in l10n_es.xml" } }
end }
local description = RLAnimalInfoService.getAnimalDisplay({ subTypeIndex = 1 }).description

g_currentMission = previousMission
g_i18n = previousI18n
RmLogging = previousLogging
RLAnimalInfoService = previousInfoService
RLAnimalBuyService = previousBuyService
AnimalType = previousAnimalType
g_rlAnimalHistoryRegistry = previousHistory
RLGeneticsFormatter = previousGeneticsFormatter
RLConstants = previousConstants
RLCalendar = previousCalendar

assert(display.pedigreeMother.unknownKey == "rl_ui_unknown")
assert(display.pedigreeFather.unknownKey == "rl_ui_unknown")
assert(rows.rl_decision_traceability.valueText == "1/4", "count only animals on the same farm with both parent IDs present")
assert(marketRows.rl_decision_buy_price.valueText == "125")
assert(marketRows.rl_market_total_cost.valueText == "150")
assert(marketRows.rl_decision_resale_value.valueText == "100")
assert(marketRows.rl_ui_lactating.valueText == "rl_ui_yes")
assert(marketRows.rl_market_first_calving.valueText == "rl_market_calving_lactating")
assert(marketRows.rl_ui_pregnant.valueText == "rl_ui_yes (15/8/2002)")
assert(marketRows.rl_decision_last_birth.valueText == "3 ago")
assert(marketRows.rl_market_current_health.valueText == "75 %")
assert(marketRows.rl_market_remaining_weight.valueText == "150 kg")
assert(marketRows.rl_market_price_per_kg.valueText == "0.25/kg")
assert(marketRows.rl_decision_traceability == nil)
assert(marketRows.rl_decision_health_history == nil)
assert(bullRows.rl_market_total_cost.valueText == "75")
assert(bullRows.rl_decision_resale_value.valueText == "rl_decision_not_available")
assert(bullRows.rl_ui_lactating == nil)
assert(bullRows.rl_decision_last_birth == nil)
assert(bullRows.rl_market_first_calving == nil)
assert(bullRows.rl_market_price_per_kg == nil)
assert(compared.rl_market_genetic_fertility.left == "rl_ui_castrated")
assert(compared.rl_market_genetic_fertility.right == "70")
assert(compared.rl_market_genetic_fertility.difference == nil)
assert(compared.rl_ui_weight.difference == nil)
assert(compared.rl_ui_pregnant.left == nil)
assert(compared.rl_ui_pregnant.right == "rl_ui_yes (15/8/2002)")
assert(#comparison == #cowRows)
assert(replacement.rl_market_total_cost.difference == "+350")
assert(replacement.rl_market_total_cost.differenceTone == "unfavorable")
assert(replacement.rl_market_milk_genetics.difference == "+8 pts")
assert(replacement.rl_market_milk_genetics.differenceTone == "favorable")
assert(replacement.rl_market_genetic_fertility.difference == "−3 pts")
assert(replacement.rl_market_current_health.difference == "−3 pp")
assert(replacement.rl_market_price_per_kg.differenceTone == "neutral")
assert(fattening.rl_market_price_per_kg.difference == "−0.55/kg")
assert(fattening.rl_market_price_per_kg.differenceTone == "favorable")
assert(fattening.rl_market_remaining_weight.differenceTone == "highlight")
assert(fattening.rl_market_meat_genetics.difference == "0 pts")
assert(singleAnimal.rl_market_total_cost.difference == nil)
assert(replacementSummary.rl_market_transport_fee.left == "25")
assert(replacementSummary.rl_market_milk_genetics.difference == "+8 pts")
assert(replacementSummary.rl_market_first_calving ~= nil and replacementSummary.rl_ui_weight == nil)
assert(fatteningSummary.rl_market_price_per_kg ~= nil and fatteningSummary.rl_market_milk_genetics == nil)
assert(description == "Dairy cow. Healthy cattle can breed.")
assert(collectedRows.rl_decision_paid_price.valueText == "480.00")
assert(collectedRows.rl_decision_own_transport.valueText == "0.00")
assert(collectedRows.rl_decision_acquisition_cost.valueText == "480.00")
