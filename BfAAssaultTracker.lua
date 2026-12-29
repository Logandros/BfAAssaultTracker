--------------------------------------------------------------------------------
-- BfA Assault Tracker v2.1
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
local PREFIX = "|cff80b0ff[BfA Assault Tracker v2.1]|r "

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
-- Darkshore warfront rares
--
-- Each rare has a hidden tracking quest that is flagged once a character has
-- used its loot chance. The flag does not clear at the daily or weekly reset;
-- it clears when control of Darkshore changes hands. Rares fought by both
-- factions have one quest per faction, so a rare counts as looted if any of
-- its quests is flagged.
--
-- side: who can fight it ("both", "Alliance" or "Horde").
-- NPC, quest, mount and pet IDs from the RareScanner addon's data tables;
-- mounts and toys checked against the AllTheThings addon's database.
-- Faction rares only spawn while that faction controls Darkshore.
--------------------------------------------------------------------------------

local DARKSHORE_RARES = {
    { npc = 148787, name = "Alash'anir",              side = "both",     quests = { 54695, 54696 }, mounts = { 166432 } },
    { npc = 147701, name = "Moxo the Beheader",       side = "Alliance", quests = { 54277 },        mounts = { 166434 } },
    { npc = 149652, name = "Agathe Wyrmwood",         side = "Alliance", quests = { 54883 },        mounts = { 166438 } },
    { npc = 149655, name = "Croz Bloodrage",          side = "Alliance", quests = { 54886 },        mounts = { 166437 } },
    { npc = 148037, name = "Athil Dewfire",           side = "Horde",    quests = { 54431 },        mounts = { 166803 }, pets = { 166449 } },
    { npc = 149660, name = "Blackpaw",                side = "Horde",    quests = { 54890 },        mounts = { 166428 } },
    { npc = 149663, name = "Shadowclaw",              side = "Horde",    quests = { 54892 },        mounts = { 166435 } },
    { npc = 147240, name = "Hydrath",                 side = "both",     quests = { 54227, 54228 }, pets = { 166452 } },
    { npc = 147241, name = "Cyclarus",                side = "both",     quests = { 54229, 54230 }, pets = { 166448 } },
    { npc = 147260, name = "Conflagros",              side = "both",     quests = { 54232, 54233 }, pets = { 166451 } },
    { npc = 147897, name = "Soggoth the Slitherer",   side = "both",     quests = { 54320, 54321 }, pets = { 166454 } },
    { npc = 147942, name = "Twilight Prophet Graeme", side = "both",     quests = { 54397, 54398 }, pets = { 166455 } },
    { npc = 147664, name = "Zim'kaga",                side = "Alliance", quests = { 54274 },        pets = { 166453 } },
    { npc = 149141, name = "Burninator Mark V",       side = "Alliance", quests = { 54768 },        pets = { 166449 }, toys = { 166788 } },
    { npc = 147758, name = "Onu",                     side = "Horde",    quests = { 54291 },        pets = { 166453 } },
    { npc = 147261, name = "Granokk",                 side = "both",     quests = { 54234, 54235 } },
    { npc = 147332, name = "Stonebinder Ssra'vess",   side = "both",     quests = { 54247, 54248 } },
    { npc = 147708, name = "Athrikus Narassin",       side = "both",     quests = { 54278, 54279 }, toys = { 166784 } },
    { npc = 147744, name = "Amberclaw",               side = "both",     quests = { 54285, 54286 } },
    { npc = 147751, name = "Shattershard",            side = "both",     quests = { 54289, 54290 } },
    { npc = 147966, name = "Aman",                    side = "both",     quests = { 54405, 54406 } },
    { npc = 147970, name = "Mrggr'marr",              side = "both",     quests = { 54408, 54409 } },
    { npc = 148025, name = "Commander Ral'esh",       side = "both",     quests = { 54426, 54427 }, toys = { 166787 } },
    { npc = 148031, name = "Gren Tornfur",            side = "both",     quests = { 54428, 54429 }, toys = { 166785 } },
    { npc = 149654, name = "Glimmerspine",            side = "both",     quests = { 54884, 54885 } },
    { npc = 149657, name = "Madfeather",              side = "both",     quests = { 54887, 54888 } },
    { npc = 149665, name = "Scalefiend",              side = "both",     quests = { 54893, 54894 } },
    { npc = 147845, name = "Commander Drald",         side = "Alliance", quests = { 54309 },        toys = { 166790 } },
    { npc = 149659, name = "Orwell Stevenson",        side = "Alliance", quests = { 54889 } },
    { npc = 147435, name = "Thelar Moonstrike",       side = "Horde",    quests = { 54252 },        toys = { 166790 } },
    { npc = 148103, name = "Sapper Odette",           side = "Horde",    quests = { 54452 },        toys = { 166788 } },
    { npc = 149662, name = "Grimhorn",                side = "Horde",    quests = { 54891 } },
}

local darkshoreScanReady = false

local function ShowDarkshore()
    local value = DB().showDarkshore
    if value == nil then
        return true
    end
    return not not value
end

local function PlayerFaction()
    local faction = UnitFactionGroup and UnitFactionGroup("player")
    if faction == "Alliance" or faction == "Horde" then
        return faction
    end
end

local function CanFight(rare, faction)
    return rare.side == "both" or faction == nil or rare.side == faction
end

local function IsQuestDone(questID)
    if C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted then
        return C_QuestLog.IsQuestFlaggedCompleted(questID) and true or false
    end
    return false
end

local function IsRareLooted(rare)
    for _, questID in ipairs(rare.quests) do
        if IsQuestDone(questID) then
            return true
        end
    end
    return false
end

local function IsMountOwned(itemID)
    if not C_MountJournal or not C_MountJournal.GetMountFromItem then
        return nil
    end
    local mountID = C_MountJournal.GetMountFromItem(itemID)
    if not mountID then
        return nil
    end
    local isCollected = select(11, C_MountJournal.GetMountInfoByID(mountID))
    return isCollected and true or false
end

-- Returns collected and limit (for example 1 and 3), or nil if unknown.
local function PetCount(itemID)
    if not C_PetJournal or not C_PetJournal.GetPetInfoByItemID then
        return nil
    end
    local speciesID = select(13, C_PetJournal.GetPetInfoByItemID(itemID))
    if not speciesID then
        return nil
    end
    return C_PetJournal.GetNumCollectedInfo(speciesID)
end

local function IsToyOwned(itemID)
    if not PlayerHasToy then
        return nil
    end
    return PlayerHasToy(itemID) and true or false
end

local function DropOwned(kind, itemID)
    if kind == "mount" then
        return IsMountOwned(itemID)
    elseif kind == "toy" then
        return IsToyOwned(itemID)
    end
    local collected = PetCount(itemID)
    if collected == nil then
        return nil
    end
    return collected > 0
end

local function CharacterKey()
    local name, realm = UnitFullName("player")
    realm = realm or GetRealmName() or ""
    return (name or "?") .. "-" .. realm
end

local function DarkshoreStore()
    local db = DB()
    if type(db.darkshore) ~= "table" then
        db.darkshore = {}
    end
    if type(db.darkshore.chars) ~= "table" then
        db.darkshore.chars = {}
    end
    return db.darkshore
end

-- Compares this character's flags with the last scan. A rare that was looted
-- before and is lootable now means Darkshore loot has reset.
local function ScanDarkshore()
    if not darkshoreScanReady then
        return
    end
    local store = DarkshoreStore()
    local key = CharacterKey()
    local previous = store.chars[key]
    local looted = {}
    local resetSeen = false

    for _, rare in ipairs(DARKSHORE_RARES) do
        local done = IsRareLooted(rare)
        looted[rare.npc] = done or nil
        if previous and previous.looted and previous.looted[rare.npc] and not done then
            resetSeen = true
        end
    end

    local now = GetServerTime()
    if resetSeen then
        -- Several characters may notice the same reset; keep the first sighting.
        if not store.lastReset or now - store.lastReset > 2 * 86400 then
            store.previousReset = store.lastReset
            store.lastReset = now
        end
        if ShowDarkshore() then
            print(PREFIX .. "Darkshore rares are lootable again on this character.")
        end
    end

    store.chars[key] = { looted = looted, checked = now }
end

-- Counts the mount rares this character can fight, and how many are lootable.
local function DarkshoreMountSummary()
    local faction = PlayerFaction()
    local total, lootable = 0, 0
    for _, rare in ipairs(DARKSHORE_RARES) do
        if rare.mounts and CanFight(rare, faction) then
            total = total + 1
            if not IsRareLooted(rare) then
                lootable = lootable + 1
            end
        end
    end
    return lootable, total
end

local function FormatDate(stamp)
    if not stamp then
        return nil
    end
    return date("%b %d, %Y", stamp)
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

local function NewLine(parent)
    local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    fs:SetJustifyH("CENTER")
    fs:SetJustifyV("TOP")
    return fs
end

-- Assault schedule text.
display.text = NewLine(display)

-- Darkshore summary line. A button of its own so a left-click opens the rares
-- window; drags and right-clicks are passed on to the tracker.
display.darkshore = CreateFrame("Button", nil, display)
display.darkshore:RegisterForClicks("LeftButtonUp", "RightButtonUp")
display.darkshore:RegisterForDrag("LeftButton")
display.darkshore.text = NewLine(display.darkshore)
display.darkshore.text:SetPoint("TOPLEFT")
display.darkshore:SetHighlightTexture("Interface\\Buttons\\WHITE8x8", "ADD")
display.darkshore:GetHighlightTexture():SetVertexColor(1, 1, 1, 0.08)
display.darkshore:Hide()

-- Hint text at the bottom.
display.help = NewLine(display)

local ALL_LINES = { display.text, display.darkshore.text, display.help }

local function ApplyTextScale()
    local scale = TextScale()
    local font, size, flags = GameFontHighlight:GetFont()
    for _, fs in ipairs(ALL_LINES) do
        if font and size then
            fs:SetFont(font, math.max(8, math.floor(size * scale + 0.5)), flags)
        end
        if fs.SetSpacing then
            fs:SetSpacing(0)
        end
    end

    local alpha = BackgroundAlpha()
    display:SetBackdropColor(0.05, 0.05, 0.07, alpha)
    display:SetBackdropBorderColor(0.35, 0.55, 0.75, alpha)
end

local function MeasureWidth(fs)
    local width
    if fs.GetUnboundedStringWidth then
        width = fs:GetUnboundedStringWidth()
    end
    if not width or width < 1 then
        fs:SetWidth(4000)
        width = fs:GetStringWidth() or 0
    end
    return math.ceil(width) + 2
end

-- Stacks the schedule, the Darkshore line and the hint, with a blank line
-- between them, and sizes the window to the widest one.
local function FitFrameToText()
    local blocks = { display.text }
    if display.darkshore:IsShown() then
        table.insert(blocks, display.darkshore.text)
    end
    if display.help:IsShown() then
        table.insert(blocks, display.help)
    end

    local width = 0
    for _, fs in ipairs(blocks) do
        width = math.max(width, MeasureWidth(fs))
    end

    local _, fontSize = display.text:GetFont()
    local gap = math.ceil(fontSize or 12)
    local y = PAD_Y
    for index, fs in ipairs(blocks) do
        if index > 1 then
            y = y + gap
        end
        fs:SetWidth(width)
        local height = math.ceil(fs:GetStringHeight() or 0)
        if height < 1 then
            height = gap
        end
        if fs == display.darkshore.text then
            display.darkshore:ClearAllPoints()
            display.darkshore:SetPoint("TOPLEFT", PAD_X, -y)
            display.darkshore:SetSize(width, height)
        else
            fs:ClearAllPoints()
            fs:SetPoint("TOPLEFT", PAD_X, -y)
        end
        y = y + height
    end

    display:SetSize(width + (PAD_X * 2), y + PAD_Y)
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
local ToggleDarkshorePopup

local function HandleRightClick()
    if IsControlKeyDown() then
        display:Hide()
        DB().hidden = true
        print(PREFIX .. "Hidden. /bfaat show to bring it back.")
        return
    end
    OpenSettings()
end

display:SetScript("OnMouseUp", function(_, button)
    if button == "RightButton" then
        HandleRightClick()
    end
end)

local darkshoreDragged = false

display.darkshore:SetScript("OnDragStart", function()
    darkshoreDragged = true
    display:StartMoving()
end)

display.darkshore:SetScript("OnDragStop", function()
    display:StopMovingOrSizing()
    SavePosition()
end)

display.darkshore:SetScript("OnClick", function(_, button)
    if darkshoreDragged then
        darkshoreDragged = false
        return
    end
    if button == "RightButton" then
        HandleRightClick()
    else
        ToggleDarkshorePopup()
    end
end)

display.darkshore:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText("Darkshore rares")
    GameTooltip:AddLine("Click to see every rare and whether this character can still loot it.", 1, 1, 1, true)
    GameTooltip:Show()
end)

display.darkshore:SetScript("OnLeave", function()
    GameTooltip:Hide()
end)

--------------------------------------------------------------------------------
-- Darkshore rares window
--------------------------------------------------------------------------------

local ROW_HEIGHT = 20
local POPUP_WIDTH = 470

local popup = CreateFrame("Frame", "BfAAssaultTrackerDarkshore", UIParent, "BackdropTemplate")
popup:SetSize(POPUP_WIDTH, 200)
popup:SetPoint("CENTER")
popup:SetFrameStrata("DIALOG")
popup:SetClampedToScreen(true)
popup:SetMovable(true)
popup:EnableMouse(true)
popup:RegisterForDrag("LeftButton")
popup:SetScript("OnDragStart", popup.StartMoving)
popup:SetScript("OnDragStop", popup.StopMovingOrSizing)
popup:SetBackdrop({
    bgFile = "Interface\\Buttons\\WHITE8x8",
    edgeFile = "Interface\\Buttons\\WHITE8x8",
    edgeSize = 1,
})
popup:SetBackdropColor(0.05, 0.05, 0.07, 0.95)
popup:SetBackdropBorderColor(0.35, 0.55, 0.75, 1)
popup:Hide()
-- Closes with Escape like other windows.
table.insert(UISpecialFrames, "BfAAssaultTrackerDarkshore")

popup.title = popup:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
popup.title:SetPoint("TOPLEFT", 12, -10)
popup.title:SetText("|cff00bfffDarkshore rares|r")

popup.subtitle = popup:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
popup.subtitle:SetPoint("TOPLEFT", popup.title, "BOTTOMLEFT", 0, -4)

popup.close = CreateFrame("Button", nil, popup, "UIPanelCloseButton")
popup.close:SetPoint("TOPRIGHT", 2, 2)

local function NewCheck(label, key, anchorTo, x)
    local check = CreateFrame("CheckButton", nil, popup, "UICheckButtonTemplate")
    check:SetSize(22, 22)
    check:SetPoint("TOPLEFT", anchorTo, "BOTTOMLEFT", x or 0, -6)
    check.label = check:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    check.label:SetPoint("LEFT", check, "RIGHT", 2, 0)
    check.label:SetText(label)
    check:SetScript("OnClick", function(self)
        DB()[key] = self:GetChecked() and true or false
        if popup:IsShown() then
            popup:Refresh()
        end
    end)
    return check
end

popup.showAll = NewCheck("Show rares with no mount, pet or toy", "darkshoreShowAll", popup.subtitle, -4)
popup.hideCollected = NewCheck("Hide collected", "darkshoreHideCollected", popup.subtitle, 230)

popup.header = CreateFrame("Frame", nil, popup)
popup.header:SetPoint("TOPLEFT", 12, -84)
popup.header:SetSize(POPUP_WIDTH - 24, ROW_HEIGHT)

-- Starting column positions; Refresh widens them to fit the longest text.
local COLUMN_RARE, COLUMN_DROP, COLUMN_STATUS = 0, 170, 360
local COLUMN_GAP = 16
local ICON_SPACE = 20

local function HeaderText(x, text)
    local fs = popup.header:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    fs:SetPoint("LEFT", x, 0)
    fs:SetText(text)
    return fs
end
popup.headerRare = HeaderText(COLUMN_RARE, "Rare")
popup.headerDrop = HeaderText(COLUMN_DROP, "Drop")
popup.headerStatus = HeaderText(COLUMN_STATUS, "This character")

popup.footer = popup:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
popup.footer:SetJustifyH("LEFT")
popup.footer:SetWidth(POPUP_WIDTH - 24)

popup.rows = {}

local function GetRow(index)
    local row = popup.rows[index]
    if row then
        return row
    end

    row = CreateFrame("Frame", nil, popup)
    row:SetSize(POPUP_WIDTH - 24, ROW_HEIGHT)

    row.section = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    row.section:SetPoint("LEFT", 0, 0)

    row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.name:SetPoint("LEFT", COLUMN_RARE, 0)
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)

    -- Drop icon and name; hovering shows the item tooltip.
    row.drop = CreateFrame("Frame", nil, row)
    row.drop:SetPoint("LEFT", COLUMN_DROP, 0)
    row.drop:SetSize(COLUMN_STATUS - COLUMN_DROP - 6, ROW_HEIGHT)
    row.drop:EnableMouse(true)
    row.drop.icon = row.drop:CreateTexture(nil, "ARTWORK")
    row.drop.icon:SetSize(16, 16)
    row.drop.icon:SetPoint("LEFT")
    row.drop.text = row.drop:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.drop.text:SetPoint("LEFT", row.drop.icon, "RIGHT", 4, 0)
    row.drop.text:SetJustifyH("LEFT")
    row.drop.text:SetWordWrap(false)
    row.drop:SetScript("OnEnter", function(self)
        if self.itemID then
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetItemByID(self.itemID)
            GameTooltip:Show()
        end
    end)
    row.drop:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    row.status = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.status:SetPoint("LEFT", COLUMN_STATUS, 0)

    popup.rows[index] = row
    return row
end

local function ItemName(itemID)
    local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(itemID)
    if not name and GetItemInfo then
        name = GetItemInfo(itemID)
    end
    return name or ("Item " .. itemID)
end

local function ItemIcon(itemID)
    if C_Item and C_Item.GetItemIconByID then
        return C_Item.GetItemIconByID(itemID)
    end
    return select(5, GetItemInfoInstant(itemID))
end

local function DropLabel(kind, itemID)
    local name = ItemName(itemID)
    if kind == "mount" or kind == "toy" then
        local owned = DropOwned(kind, itemID)
        if owned then
            return name .. " |cff3fe04f(owned)|r", true
        end
        return name, false
    end
    local collected, limit = PetCount(itemID)
    if collected then
        local color = (collected > 0) and "|cff3fe04f" or GRAY
        return name .. " " .. color .. "(" .. collected .. "/" .. (limit or 3) .. ")|r", collected > 0
    end
    return name, false
end

-- One entry per drop, so a rare with two mounts gets two rows.
local function BuildEntries()
    local faction = PlayerFaction()
    local showAll = DB().darkshoreShowAll
    local hideCollected = DB().darkshoreHideCollected
    local sections = {
        { title = "Mounts", entries = {} },
        { title = "Pets", entries = {} },
        { title = "Toys", entries = {} },
        { title = "Other rares", entries = {} },
    }

    for _, rare in ipairs(DARKSHORE_RARES) do
        if CanFight(rare, faction) then
            local looted = IsRareLooted(rare)
            local hasDrop = false
            for _, pair in ipairs({ { "mount", rare.mounts, 1 }, { "pet", rare.pets, 2 }, { "toy", rare.toys, 3 } }) do
                local kind, items, slot = pair[1], pair[2], pair[3]
                for _, itemID in ipairs(items or {}) do
                    hasDrop = true
                    if not (hideCollected and DropOwned(kind, itemID)) then
                        table.insert(sections[slot].entries, { rare = rare, kind = kind, itemID = itemID, looted = looted })
                    end
                end
            end
            if not hasDrop and showAll then
                table.insert(sections[4].entries, { rare = rare, looted = looted })
            end
        end
    end
    return sections
end

function popup:Refresh()
    local faction = PlayerFaction()
    self.subtitle:SetText((faction and (faction .. " rares") or "All rares") .. "  |cff888888for|r  " .. (UnitName("player") or ""))
    self.showAll:SetChecked(DB().darkshoreShowAll and true or false)
    self.hideCollected:SetChecked(DB().darkshoreHideCollected and true or false)

    for _, row in ipairs(self.rows) do
        row:Hide()
    end

    local index = 0
    local y = 84 + ROW_HEIGHT
    for _, section in ipairs(BuildEntries()) do
        if #section.entries > 0 then
            index = index + 1
            local head = GetRow(index)
            head:SetPoint("TOPLEFT", 12, -y)
            head.section:SetText(section.title)
            head.section:Show()
            head.name:SetText("")
            head.drop:Hide()
            head.status:SetText("")
            head:Show()
            y = y + ROW_HEIGHT

            for _, entry in ipairs(section.entries) do
                index = index + 1
                local row = GetRow(index)
                row:SetPoint("TOPLEFT", 12, -y)
                row.section:Hide()
                row.name:SetText(entry.rare.name)
                if entry.itemID then
                    local label = DropLabel(entry.kind, entry.itemID)
                    row.drop.itemID = entry.itemID
                    row.drop.icon:SetTexture(ItemIcon(entry.itemID))
                    row.drop.text:SetText(label)
                    row.drop:Show()
                else
                    row.drop.itemID = nil
                    row.drop:Hide()
                end
                if entry.looted then
                    row.status:SetText("|cffff5a5aLooted|r")
                else
                    row.status:SetText("|cff3fe04fLootable|r")
                end
                row:Show()
                y = y + ROW_HEIGHT
            end
        end
    end

    if index == 0 then
        index = 1
        local row = GetRow(1)
        row:SetPoint("TOPLEFT", 12, -y)
        row.section:Hide()
        row.drop:Hide()
        row.name:SetText(GRAY .. "Nothing left to collect here." .. ENDC)
        row.status:SetText("")
        row:Show()
        y = y + ROW_HEIGHT
    end

    -- Size the columns to the longest rare name and drop name so nothing is cut off.
    local function TextWidth(fs)
        local text = fs:GetText()
        if not text or text == "" then
            return 0
        end
        local width = fs.GetUnboundedStringWidth and fs:GetUnboundedStringWidth() or fs:GetStringWidth()
        return math.ceil(width or 0)
    end

    local nameWidth = TextWidth(self.headerRare)
    local dropWidth = TextWidth(self.headerDrop)
    local statusWidth = TextWidth(self.headerStatus)
    for i = 1, index do
        local row = self.rows[i]
        nameWidth = math.max(nameWidth, TextWidth(row.name))
        if row.drop:IsShown() then
            dropWidth = math.max(dropWidth, ICON_SPACE + TextWidth(row.drop.text))
        end
        statusWidth = math.max(statusWidth, TextWidth(row.status))
    end

    local dropX = nameWidth + COLUMN_GAP
    local statusX = dropX + dropWidth + COLUMN_GAP
    local innerWidth = math.max(POPUP_WIDTH - 24, statusX + statusWidth)
    self:SetWidth(innerWidth + 24)
    self.header:SetWidth(innerWidth)
    self.headerDrop:SetPoint("LEFT", dropX, 0)
    self.headerStatus:SetPoint("LEFT", statusX, 0)
    for i = 1, index do
        local row = self.rows[i]
        row:SetWidth(innerWidth)
        row.drop:SetPoint("LEFT", dropX, 0)
        row.drop:SetWidth(dropWidth)
        row.status:SetPoint("LEFT", statusX, 0)
    end

    local store = DarkshoreStore()
    local note = "Loot comes back when Darkshore changes hands, not at the daily or weekly reset.\nRares for one faction only spawn while that faction controls Darkshore."
    local last = FormatDate(store.lastReset)
    if last then
        note = note .. "\nLast reset seen: " .. WHITE .. last .. ENDC
        local before = FormatDate(store.previousReset)
        if before then
            local days = math.floor((store.lastReset - store.previousReset) / 86400 + 0.5)
            note = note .. "  (the one before: " .. before .. ", " .. days .. " days earlier)"
        end
    else
        note = note .. "\nLast reset seen: not yet. The tracker notes the date when it sees one."
    end
    self.footer:SetWidth(innerWidth)
    self.footer:SetText(note)
    self.footer:ClearAllPoints()
    self.footer:SetPoint("TOPLEFT", 12, -(y + 8))
    self:SetHeight(y + 16 + (self.footer:GetStringHeight() or 24) + 8)
end

popup:SetScript("OnShow", function(self)
    self:Refresh()
end)

function ToggleDarkshorePopup()
    if popup:IsShown() then
        popup:Hide()
    else
        popup:Show()
    end
end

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

    -- Split over two lines: this is the widest line and sets the window width.
    if schedule.half == 0 then
        table.insert(lines, BLUE .. "Next: " .. LABEL[schedule.upcomingMinorID] .. ENDC)
        table.insert(lines, BLUE .. "in " .. FormatTime(schedule.halfRemaining) .. ENDC)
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

    if ShowDarkshore() then
        local lootable, total = DarkshoreMountSummary()
        local color = (lootable > 0) and "|cff3fe04f" or "|cffff5a5a"
        display.darkshore.text:SetText(GRAY .. "Darkshore" .. ENDC .. "  " .. WHITE .. "mount rares " .. ENDC .. color .. lootable .. ENDC .. WHITE .. " / " .. total .. " lootable" .. ENDC)
        display.darkshore:Show()
    else
        display.darkshore:Hide()
    end

    if ShowHelpText() then
        display.help:SetText(DIM .. "Drag to move  |  Right-click for settings\nCtrl-right-click to hide" .. ENDC)
        display.help:Show()
    else
        display.help:Hide()
    end

    ApplyTextScale()
    display.text:SetText(table.concat(lines, "\n"))
    FitFrameToText()

    if popup:IsShown() then
        popup:Refresh()
    end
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

    local darkshoreDefault = true
    local darkshoreSetting = Settings.RegisterAddOnSetting(category, "BfAAssaultTracker_ShowDarkshore", "showDarkshore", db, type(darkshoreDefault), "Show Darkshore Rares", darkshoreDefault)
    darkshoreSetting:SetValueChangedCallback(OnSettingChanged)
    Settings.CreateCheckbox(category, darkshoreSetting, "Shows how many Darkshore mount rares this character can still loot. Click the line for the full list.")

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
frame:RegisterEvent("LOOT_CLOSED")
frame:RegisterEvent("NEW_MOUNT_ADDED")
frame:RegisterEvent("NEW_PET_ADDED")
frame:RegisterEvent("GET_ITEM_INFO_RECEIVED")

local function ScanAndUpdate()
    ScanDarkshore()
    UpdateDisplay()
end

frame:SetScript("OnEvent", function(_, event, arg1)
    if event == "GET_ITEM_INFO_RECEIVED" then
        -- Item names arrive from the server a moment after first use.
        if popup:IsShown() then
            popup:Refresh()
        end
        return
    end

    if event == "LOOT_CLOSED" then
        -- The tracking quest is flagged just after the loot window closes.
        C_Timer.After(2, ScanAndUpdate)
        return
    end

    if event == "PLAYER_ENTERING_WORLD" and not darkshoreScanReady then
        -- Give quest data a few seconds to load before comparing flags, so a
        -- late load is not mistaken for a Darkshore reset.
        C_Timer.After(5, function()
            darkshoreScanReady = true
            ScanAndUpdate()
        end)
    end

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

C_Timer.NewTicker(30, ScanAndUpdate)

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
    print("  /bfaat darkshore    (open the Darkshore rares window)")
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

    local lootable, total = DarkshoreMountSummary()
    local store = DarkshoreStore()
    print("  Faction: " .. tostring(PlayerFaction()) .. "  Darkshore mount rares lootable: " .. lootable .. "/" .. total)
    print("  Darkshore last reset seen: " .. tostring(FormatDate(store.lastReset)) .. "  before that: " .. tostring(FormatDate(store.previousReset)))
    local flagged = {}
    for _, rare in ipairs(DARKSHORE_RARES) do
        for _, questID in ipairs(rare.quests) do
            if IsQuestDone(questID) then
                table.insert(flagged, rare.name .. " (" .. questID .. ")")
            end
        end
    end
    print("  Darkshore looted: " .. (#flagged > 0 and table.concat(flagged, ", ") or "none"))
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
    elseif msg == "darkshore" or msg == "ds" then
        ToggleDarkshorePopup()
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
