--------------------------------------------------------------------------------
-- BfA Assault Tracker v2.0
--
-- Based on Vale Assault Tracker by Meleager @ Saurfang OCE:
-- https://www.curseforge.com/wow/addons/vale-assault-tracker-nzoth-assaults
--
-- N'Zoth assaults in Uldum and the Vale of Eternal Blossoms.
-- The in-game contribution APIs no longer report this schedule, so it is
-- rebuilt from each region's weekly reset.
--
-- Verified against the 2020 Wowhead assault reports and the live 2026
-- major-zone rotation:
--
--   * One zone has the Black Empire major assault for the whole week.
--   * The other zone has two minor assaults, swapping 3 days 12 hours
--     after that region's weekly reset.
--   * Which zone is major flips every week.
--   * Which minor leads flips every time that zone is the minor zone,
--     so the full pattern repeats every 4 weeks.
--
-- Anchor: NA reset of 14 January 2020 15:00 UTC (unix 1579014000), the
-- first week of the live cycle. That week was Vale major, with Amathet
-- then Aqir in Uldum. EU resets land in the same cycle week.
--------------------------------------------------------------------------------

local ADDON_NAME = "BfAAssaultTracker"
local PREFIX = "|cff80b0ff[BfA Assault Tracker v2.0]|r "

local PAD_X = 6
local PAD_Y = 4
local MIN_TEXT_PERCENT = 50
local MAX_TEXT_PERCENT = 200
local DEFAULT_TEXT_PERCENT = 100
local DEFAULT_BACKGROUND_TRANSPARENCY = 10

local WEEK = 7 * 24 * 60 * 60
local HALF = WEEK / 2
local ANCHOR = 1579014000

local ZONE_NAME = {
    Vale = "Vale of Eternal Blossoms",
    Uldum = "Uldum",
}

local LABEL = {
    BlackEmpire = "Black Empire",
    Aqir = "Aqir Unearthed",
    Amathet = "Amathet Advance",
    Mogu = "The Warring Clans (Mogu)",
    Mantid = "The Endless Swarm (Mantid)",
}

local QUEST = {
    BlackEmpire = "Assault: The Black Empire",
    Aqir = "Assault: Aqir Unearthed",
    Amathet = "Assault: Amathet Advance",
    Mogu = "Assault: The Warring Clans",
    Mantid = "Assault: The Endless Swarm",
}

local SHORT = {
    BlackEmpire = "Black Empire",
    Aqir = "Aqir",
    Amathet = "Amathet",
    Mogu = "Mogu",
    Mantid = "Mantid",
}

-- Active when that assault is up. Used only to correct the cycle phase
-- if the client still reports the quest; the timer remains the schedule.
local QUEST_ASSAULT = {
    [55350] = { zone = "Uldum", id = "Amathet" },
    [56308] = { zone = "Uldum", id = "Aqir" },
    [57157] = { zone = "Uldum", id = "BlackEmpire" },
    [56064] = { zone = "Vale", id = "BlackEmpire" },
    [57008] = { zone = "Vale", id = "Mogu" },
    [57728] = { zone = "Vale", id = "Mantid" },
}

local WORLD_BOSS = {
    Uldum = "Vuk'laz the Earthbreaker",
    Vale = "Grand Empress Shek'zara",
}

-- halves[0] is the assault from weekly reset until +3.5 days.
-- halves[1] is the assault for the rest of the week.
local CYCLE = {
    [0] = { major = "Vale",  halves = { [0] = "Amathet", [1] = "Aqir" } },
    [1] = { major = "Uldum", halves = { [0] = "Mogu",    [1] = "Mantid" } },
    [2] = { major = "Vale",  halves = { [0] = "Aqir",    [1] = "Amathet" } },
    [3] = { major = "Uldum", halves = { [0] = "Mantid",  [1] = "Mogu" } },
}

local GOLD = "|cFFEED17A"
local BLUE = "|cFF80B0FF"
local GRAY = "|cFFAAAAAA"
local WHITE = "|cFFFFFFFF"
local DIM = "|cFF888888"
local ENDC = "|r"

local ready = false
local phaseConfirmed = false

--------------------------------------------------------------------------------
-- Saved data
--------------------------------------------------------------------------------

local function DB()
    if type(BfAAssaultTrackerDB) ~= "table" then
        BfAAssaultTrackerDB = {}
    end
    return BfAAssaultTrackerDB
end

local function OtherZone(zone)
    if zone == "Vale" then
        return "Uldum"
    end
    return "Vale"
end

local function PhaseOffset()
    return tonumber(DB().phaseOffset) or 0
end

local function TextScale()
    local percent = tonumber(DB().textScale) or DEFAULT_TEXT_PERCENT
    if percent < MIN_TEXT_PERCENT then
        percent = MIN_TEXT_PERCENT
    elseif percent > MAX_TEXT_PERCENT then
        percent = MAX_TEXT_PERCENT
    end
    return percent / 100
end

local function BackgroundAlpha()
    local transparency = tonumber(DB().backgroundTransparency)
    if transparency == nil then
        transparency = DEFAULT_BACKGROUND_TRANSPARENCY
    end
    if transparency < 0 then
        transparency = 0
    elseif transparency > 100 then
        transparency = 100
    end
    return 1 - (transparency / 100)
end

local function ShowNextWeek()
    local value = DB().showNextWeek
    if value == nil then
        return true
    end
    return not not value
end

local function ShowHelpText()
    local value = DB().showHelpText
    if value == nil then
        return true
    end
    return not not value
end

local function ShowWorldBoss()
    local value = DB().showWorldBoss
    if value == nil then
        return true
    end
    return not not value
end

--------------------------------------------------------------------------------
-- Time
--------------------------------------------------------------------------------

local function FormatTime(seconds)
    if not seconds or seconds < 0 then
        seconds = 0
    end
    seconds = math.floor(seconds)
    local days = math.floor(seconds / 86400)
    local hours = math.floor(seconds / 3600) % 24
    local mins = math.floor(seconds / 60) % 60

    if days > 0 then
        return string.format("%dd %dh %dm", days, hours, mins)
    elseif hours > 0 then
        return string.format("%dh %dm", hours, mins)
    end
    return string.format("%dm", mins)
end

local function GetLastWeeklyReset()
    local api = C_DateAndTime
    if api and api.GetWeeklyResetStartTime then
        local ok, stamp = pcall(api.GetWeeklyResetStartTime)
        if ok and type(stamp) == "number" and stamp > 0 then
            return stamp
        end
    end

    local now = GetServerTime()
    local untilReset = api and api.GetSecondsUntilWeeklyReset and api.GetSecondsUntilWeeklyReset()
    if type(untilReset) ~= "number" then
        return now
    end
    return now + untilReset - WEEK
end

local function RawWeekIndex(lastReset)
    return math.floor((lastReset - ANCHOR) / WEEK + 0.5)
end

--------------------------------------------------------------------------------
-- Live quest sync
--------------------------------------------------------------------------------

local function NoteAssault(found, zone, id)
    local previous = found[zone]
    if previous == false then
        return
    end
    if previous and previous ~= id then
        found[zone] = false
        return
    end
    found[zone] = id
end

-- IsActive is the only signal used to correct the cycle. It is true only while
-- that assault quest is available. GetThreatQuests is recorded for /bfaat debug
-- and is not allowed to move the schedule on its own.
local function DetectLiveAssaults()
    local found = {}
    local threats = {}
    if not C_TaskQuest then
        return found, threats
    end

    if C_TaskQuest.IsActive then
        for questID, info in pairs(QUEST_ASSAULT) do
            local ok, active = pcall(C_TaskQuest.IsActive, questID)
            if ok and active then
                NoteAssault(found, info.zone, info.id)
            end
        end
    end

    if C_TaskQuest.GetThreatQuests then
        local ok, quests = pcall(C_TaskQuest.GetThreatQuests)
        if ok and type(quests) == "table" then
            for _, questID in ipairs(quests) do
                if QUEST_ASSAULT[questID] then
                    table.insert(threats, questID)
                end
            end
        end
    end

    return found, threats
end

local function WeekTypeFor(uldumID, valeID, half)
    for weekType = 0, 3 do
        local row = CYCLE[weekType]
        local uldum = (row.major == "Uldum") and "BlackEmpire" or row.halves[half]
        local vale = (row.major == "Vale") and "BlackEmpire" or row.halves[half]
        if uldum == uldumID and vale == valeID then
            return weekType
        end
    end
end

local function SyncPhase(lastReset, half, live)
    if phaseConfirmed or DB().phaseLocked then
        return
    end
    if not live or not live.Uldum or not live.Vale then
        return
    end

    local matched = WeekTypeFor(live.Uldum, live.Vale, half)
    if matched == nil then
        return
    end

    phaseConfirmed = true
    local offset = (matched - RawWeekIndex(lastReset)) % 4
    if PhaseOffset() ~= offset then
        DB().phaseOffset = offset
        print(PREFIX .. "Synced the schedule to the assaults currently active in game.")
    end
end

--------------------------------------------------------------------------------
-- Schedule
--------------------------------------------------------------------------------

local function GetSchedule()
    local now = GetServerTime()
    local lastReset = GetLastWeeklyReset()
    local elapsed = now - lastReset
    if elapsed < 0 then
        elapsed = 0
    elseif elapsed >= WEEK then
        elapsed = WEEK - 1
    end

    local half = (elapsed < HALF) and 0 or 1
    local live = DetectLiveAssaults()
    SyncPhase(lastReset, half, live)

    local weekType = (RawWeekIndex(lastReset) + PhaseOffset()) % 4
    local row = CYCLE[weekType]
    local nextRow = CYCLE[(weekType + 1) % 4]
    local majorZone = row.major
    local minorZone = OtherZone(majorZone)

    return {
        lastReset = lastReset,
        elapsed = elapsed,
        half = half,
        weekType = weekType,
        rawWeek = RawWeekIndex(lastReset),
        majorZone = majorZone,
        minorZone = minorZone,
        minorID = row.halves[half],
        upcomingMinorID = (half == 0) and row.halves[1] or nextRow.halves[0],
        nextMajorZone = nextRow.major,
        nextMinorZone = OtherZone(nextRow.major),
        nextFirstID = nextRow.halves[0],
        nextSecondID = nextRow.halves[1],
        majorRemaining = lastReset + WEEK - now,
        halfRemaining = lastReset + (half + 1) * HALF - now,
    }
end

--------------------------------------------------------------------------------
-- Display
--------------------------------------------------------------------------------

local display = CreateFrame("Frame", "BfAAssaultTrackerDisplay", UIParent, "BackdropTemplate")
display:SetSize(280, 120)
display:SetPoint("CENTER", UIParent, "CENTER", 0, 180)
display:SetFrameStrata("MEDIUM")
display:SetClampedToScreen(true)
display:SetMovable(true)
display:EnableMouse(true)
display:RegisterForDrag("LeftButton")
display:SetBackdrop({
    bgFile = "Interface\\Buttons\\WHITE8x8",
    edgeFile = "Interface\\Buttons\\WHITE8x8",
    edgeSize = 1,
})
display:SetBackdropColor(0.05, 0.05, 0.07, 0.88)
display:SetBackdropBorderColor(0.35, 0.55, 0.75, 0.95)
display:Hide()

display.text = display:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
display.text:SetPoint("TOPLEFT", PAD_X, -PAD_Y)
display.text:SetJustifyH("CENTER")
display.text:SetJustifyV("TOP")

local function ApplyTextScale()
    local scale = TextScale()
    local font, size, flags = GameFontHighlight:GetFont()
    if font and size then
        display.text:SetFont(font, math.max(8, math.floor(size * scale + 0.5)), flags)
    end
    if display.text.SetSpacing then
        display.text:SetSpacing(0)
    end

    display.text:ClearAllPoints()
    display.text:SetPoint("TOPLEFT", PAD_X, -PAD_Y)
    local alpha = BackgroundAlpha()
    display:SetBackdropColor(0.05, 0.05, 0.07, alpha)
    display:SetBackdropBorderColor(0.35, 0.55, 0.75, alpha)
end

local function FitFrameToText()
    local textWidth
    if display.text.GetUnboundedStringWidth then
        textWidth = display.text:GetUnboundedStringWidth()
    end
    if not textWidth or textWidth < 1 then
        display.text:SetWidth(4000)
        textWidth = display.text:GetStringWidth() or 0
    end

    textWidth = math.ceil(textWidth) + 2
    display.text:SetWidth(textWidth)
    local textHeight = display.text:GetStringHeight() or 0
    if textHeight < 1 then
        textHeight = 40
    end
    display:SetSize(textWidth + (PAD_X * 2), math.ceil(textHeight) + (PAD_Y * 2))
end

local function SavePosition()
    local point, _, relativePoint, x, y = display:GetPoint(1)
    local db = DB()
    db.point = point
    db.relativePoint = relativePoint
    db.x = x
    db.y = y
end

local function RestorePosition()
    local db = DB()
    display:ClearAllPoints()
    if db.point and db.relativePoint and type(db.x) == "number" and type(db.y) == "number" then
        display:SetPoint(db.point, UIParent, db.relativePoint, db.x, db.y)
    else
        display:SetPoint("CENTER", UIParent, "CENTER", 0, 180)
    end
end

display:SetScript("OnDragStart", function(self)
    self:StartMoving()
end)

display:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    SavePosition()
end)

local OpenSettings

display:SetScript("OnMouseUp", function(self, button)
    if button ~= "RightButton" then
        return
    end
    if IsControlKeyDown() then
        self:Hide()
        DB().hidden = true
        print(PREFIX .. "Hidden. /bfaat show to bring it back.")
        return
    end
    OpenSettings()
end)

local function UpdateDisplay()
    if not ready then
        return
    end

    local schedule = GetSchedule()
    local minorLabel = LABEL[schedule.minorID]
    local lines = {
        "|cff00bfffBfA Assault Tracker|r",
        "",
        GRAY .. "Major" .. ENDC .. "  " .. WHITE .. ZONE_NAME[schedule.majorZone] .. ENDC,
        GOLD .. "Black Empire" .. ENDC,
        BLUE .. QUEST.BlackEmpire .. ENDC,
        "Resets in " .. FormatTime(schedule.majorRemaining),
        "",
        GRAY .. "Minor" .. ENDC .. "  " .. WHITE .. ZONE_NAME[schedule.minorZone] .. ENDC,
        GOLD .. minorLabel .. ENDC,
        BLUE .. QUEST[schedule.minorID] .. ENDC,
    }

    if schedule.half == 0 then
        table.insert(lines, BLUE .. "Next: " .. LABEL[schedule.upcomingMinorID] .. " in " .. FormatTime(schedule.halfRemaining) .. ENDC)
    else
        table.insert(lines, BLUE .. "Ends in " .. FormatTime(schedule.halfRemaining) .. ENDC)
    end

    if ShowWorldBoss() then
        table.insert(lines, GRAY .. "World boss: " .. ENDC .. WHITE .. WORLD_BOSS[schedule.minorZone] .. ENDC)
    end

    if ShowNextWeek() then
        table.insert(lines, "")
        table.insert(lines, GRAY .. "Next week" .. ENDC)
        table.insert(lines, WHITE .. ZONE_NAME[schedule.nextMajorZone] .. ENDC .. " - " .. GOLD .. "Black Empire" .. ENDC)
        table.insert(lines, WHITE .. ZONE_NAME[schedule.nextMinorZone] .. ENDC .. " - " .. BLUE .. SHORT[schedule.nextFirstID] .. ", then " .. SHORT[schedule.nextSecondID] .. ENDC)
    end

    if ShowHelpText() then
        table.insert(lines, "")
        table.insert(lines, DIM .. "Drag to move  |  Right-click for settings  |  Ctrl-right-click to hide" .. ENDC)
    end

    ApplyTextScale()
    display.text:SetText(table.concat(lines, "\n"))
    FitFrameToText()
end

display:SetScript("OnShow", UpdateDisplay)

--------------------------------------------------------------------------------
-- Settings
--------------------------------------------------------------------------------

local settingsCategoryID

local function RegisterSettings()
    if settingsCategoryID or not Settings or not Settings.RegisterVerticalLayoutCategory then
        return
    end

    local db = DB()
    local category, layout = Settings.RegisterVerticalLayoutCategory("BfA Assault Tracker")
    if layout and CreateSettingsListSectionHeaderInitializer then
        layout:AddInitializer(CreateSettingsListSectionHeaderInitializer("Display"))
    end

    local function OnSettingChanged()
        UpdateDisplay()
    end

    local function PercentLabel(value)
        return string.format("%d%%", math.floor(value + 0.5))
    end

    local textDefault = DEFAULT_TEXT_PERCENT
    local textSetting = Settings.RegisterAddOnSetting(category, "BfAAssaultTracker_TextScale", "textScale", db, type(textDefault), "Text Size", textDefault)
    textSetting:SetValueChangedCallback(OnSettingChanged)
    local textOptions = Settings.CreateSliderOptions(MIN_TEXT_PERCENT, MAX_TEXT_PERCENT, 5)
    textOptions:SetLabelFormatter(MinimalSliderWithSteppersMixin.Label.Right, PercentLabel)
    Settings.CreateSlider(category, textSetting, textOptions, "Scales the tracker text. 100% is the normal size.")

    local transparencyDefault = DEFAULT_BACKGROUND_TRANSPARENCY
    local transparencySetting = Settings.RegisterAddOnSetting(category, "BfAAssaultTracker_BackgroundTransparency", "backgroundTransparency", db, type(transparencyDefault), "Background Transparency", transparencyDefault)
    transparencySetting:SetValueChangedCallback(OnSettingChanged)
    local transparencyOptions = Settings.CreateSliderOptions(0, 100, 5)
    transparencyOptions:SetLabelFormatter(MinimalSliderWithSteppersMixin.Label.Right, PercentLabel)
    Settings.CreateSlider(category, transparencySetting, transparencyOptions, "Makes the window background more see-through. 0% is solid and 100% is fully clear.")

    local worldBossDefault = true
    local worldBossSetting = Settings.RegisterAddOnSetting(category, "BfAAssaultTracker_ShowWorldBoss", "showWorldBoss", db, type(worldBossDefault), "Show World Boss", worldBossDefault)
    worldBossSetting:SetValueChangedCallback(OnSettingChanged)
    Settings.CreateCheckbox(category, worldBossSetting, "Shows the world boss in the zone with the minor assault.")

    local nextWeekDefault = true
    local nextWeekSetting = Settings.RegisterAddOnSetting(category, "BfAAssaultTracker_ShowNextWeek", "showNextWeek", db, type(nextWeekDefault), "Show Next Week", nextWeekDefault)
    nextWeekSetting:SetValueChangedCallback(OnSettingChanged)
    Settings.CreateCheckbox(category, nextWeekSetting, "Shows next week's major and minor assaults.")

    local helpDefault = true
    local helpSetting = Settings.RegisterAddOnSetting(category, "BfAAssaultTracker_ShowHelpText", "showHelpText", db, type(helpDefault), "Show Help Text", helpDefault)
    helpSetting:SetValueChangedCallback(OnSettingChanged)
    Settings.CreateCheckbox(category, helpSetting, "Shows the drag, hide, and settings hint at the bottom of the window.")

    Settings.RegisterAddOnCategory(category)
    settingsCategoryID = category.GetID and category:GetID() or category
end

function OpenSettings()
    if not settingsCategoryID or not Settings or not Settings.OpenToCategory then
        print(PREFIX .. "The settings page is not available yet.")
        return
    end
    Settings.OpenToCategory(settingsCategoryID)
end

--------------------------------------------------------------------------------
-- Events
--------------------------------------------------------------------------------

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("PLAYER_ENTERING_WORLD")
frame:RegisterEvent("ZONE_CHANGED_NEW_AREA")

frame:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 == ADDON_NAME then
            RestorePosition()
            RegisterSettings()
        end
        return
    end

    if event == "PLAYER_LOGIN" then
        ready = true
        RestorePosition()
        print(PREFIX .. "Enabled. /bfaat help")
        if not DB().hidden then
            display:Show()
        end
        UpdateDisplay()
        return
    end

    UpdateDisplay()
end)

C_Timer.NewTicker(30, UpdateDisplay)

--------------------------------------------------------------------------------
-- Slash commands
--------------------------------------------------------------------------------

local function ShowDisplay()
    DB().hidden = false
    display:Show()
    UpdateDisplay()
    print(PREFIX .. "Shown.")
end

local function HideDisplay()
    DB().hidden = true
    display:Hide()
    print(PREFIX .. "Hidden.")
end

local function PrintHelp()
    print(PREFIX .. "Commands:")
    print("  /bfaat settings")
    print("  /bfaat show")
    print("  /bfaat hide")
    print("  /bfaat toggle")
    print("  /bfaat reset    (move the window back to center)")
    print("  /bfaat debug")
    print("  /bfaat phase <0-3>    (force this week's cycle slot if the names are wrong)")
    print("  /bfaat phase reset")
end

local function PrintDebug()
    local schedule = GetSchedule()
    local live, threats = DetectLiveAssaults()
    local region = GetCurrentRegion and GetCurrentRegion() or "?"
    print(PREFIX .. "Debug")
    print("  Region id: " .. tostring(region))
    print("  Last reset: " .. tostring(schedule.lastReset) .. "  elapsed " .. FormatTime(schedule.elapsed))
    print("  Raw week: " .. tostring(schedule.rawWeek) .. "  phase offset: " .. tostring(PhaseOffset()) .. "  cycle: " .. tostring(schedule.weekType) .. "  half: " .. tostring(schedule.half))
    print("  Major: " .. schedule.majorZone .. " Black Empire")
    print("  Minor: " .. schedule.minorZone .. " " .. LABEL[schedule.minorID])
    print("  Live Uldum: " .. tostring(live.Uldum) .. "  Live Vale: " .. tostring(live.Vale))
    if threats and #threats > 0 then
        print("  Threat quests: " .. table.concat(threats, ", "))
    else
        print("  Threat quests: none")
    end
end

SLASH_BFAAT1 = "/bfaat"

SlashCmdList["BFAAT"] = function(msg)
    msg = (strtrim(msg or "")):lower()

    if msg == "settings" or msg == "options" or msg == "config" then
        OpenSettings()
    elseif msg == "show" then
        ShowDisplay()
    elseif msg == "hide" then
        HideDisplay()
    elseif msg == "toggle" or msg == "" then
        if display:IsShown() then
            HideDisplay()
        else
            ShowDisplay()
        end
    elseif msg == "reset" then
        local db = DB()
        db.point, db.relativePoint, db.x, db.y = nil, nil, nil, nil
        display:ClearAllPoints()
        display:SetPoint("CENTER", UIParent, "CENTER", 0, 180)
        ShowDisplay()
        print(PREFIX .. "Position reset.")
    elseif msg == "debug" then
        PrintDebug()
    elseif msg == "phase reset" then
        local db = DB()
        db.phaseOffset = 0
        db.phaseLocked = false
        phaseConfirmed = true
        UpdateDisplay()
        print(PREFIX .. "Cycle phase reset to the built-in schedule.")
        PrintDebug()
    elseif msg:match("^phase%s+%d+$") then
        local slot = tonumber(msg:match("%d+"))
        if slot < 0 or slot > 3 then
            print(PREFIX .. "Phase must be 0, 1, 2, or 3.")
            return
        end
        local db = DB()
        local lastReset = GetLastWeeklyReset()
        db.phaseOffset = (slot - RawWeekIndex(lastReset)) % 4
        db.phaseLocked = true
        phaseConfirmed = true
        UpdateDisplay()
        print(PREFIX .. "This week is now cycle slot " .. slot .. ".")
        PrintDebug()
    else
        PrintHelp()
    end
end
