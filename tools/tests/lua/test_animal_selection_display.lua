local previousMission = g_currentMission
local previousI18n = g_i18n
local previousLogging = RmLogging
local previousInfoService = RLAnimalInfoService

local function noOp() end
RmLogging = { getLogger = function() return { debug = noOp, trace = noOp } end }
g_i18n = {
    getText = function(_, key) return key end,
    formatNumMonth = function(_, age) return tostring(age) end,
}

dofile("scripts/gui/rlmenu/services/RLAnimalInfoService.lua")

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
local rows = {}
for _, row in ipairs(display.decisionRows) do
    rows[row.labelKey] = row.valueText
end

g_currentMission = previousMission
g_i18n = previousI18n
RmLogging = previousLogging
RLAnimalInfoService = previousInfoService

assert(display.pedigreeMother.unknownKey == "rl_ui_unknown")
assert(display.pedigreeFather.unknownKey == "rl_ui_unknown")
assert(rows.rl_decision_traceability == "1/4", "count only animals on the same farm with both parent IDs present")
