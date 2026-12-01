local ADDON_NAME, ns = ...
local L = ns.L or setmetatable({}, { __index = function(_, key) return key end })

ns.name = ADDON_NAME
ns.defaults = {
    enabled = true,
    showWorldMapPins = true,
    showUnexplored = true,
    enablePinTracking = true,
    trackOnWorldMaps = false,
    waypointProvider = "blizzard",
    showTrivial = false,
    trivialLevelGap = 9,
    highLevelGap = 15,
    showNormal = true,
    showClass = true,
    showProfession = true,
    showDungeon = true,
    showPvP = false,
    showItemStart = true,
    showRepeatable = true,
    showBooks = false,
    showBookIcon = false,
    showSpawnClusters = true,
    highlightNewQuests = false,
    showSeasonal = false,
    showWarEffort = false,
    showWarEffortAlways = false,
    autoAccept = false,
    autoAcceptRangeEnabled = false,
    autoAcceptLevelOffset = 1,
    autoAcceptMinLevelOffset = -10,
    autoAcceptSkipGrey = false,
    iconScale = 100,
    bookIconScale = 75,
    showMinimapButton = true,
    minimapButtonPosition = 200,
    questFinderX = 0,
    questFinderY = 0,
    autoTurnIn = false,
    warnSkippedBreadcrumb = true,
    hideQuestTrackerInCombat = false,
    enhanceQuestTracker = false,
    trackerSort = "blizzard",
    trackerFilter = "all",
    trackerBottomInset = 15,
    selectNearestQuest = false,
    showNPCTooltips = true,
    showNameplateIcons = true,
    translateQuestieLinks = true,
    sparkleQuestItems = false,
    debug = false,
}

ns.TRACKER_SORT_VALUES = { blizzard = true, distance = true, level = true, title = true }
ns.TRACKER_FILTER_VALUES = { all = true, tracked = true, current = true, instance = true, completed = true }
ns.TrackerSortOrder = { "blizzard", "distance", "level", "title" }
ns.TrackerFilterOrder = { "all", "tracked", "current", "instance", "completed" }
ns.TrackerSortLabels = {
    blizzard = L["Blizzard order"],
    distance = L["Distance"],
    level = L["Level"],
    title = L["Title"],
}
ns.TrackerFilterLabels = {
    all = L["All quests"],
    tracked = L["Tracked only"],
    current = L["Current zone only"],
    instance = L["Instance quests"],
    completed = L["Completed quests only"],
}
local trackerStringOptions = {
    trackerSort = ns.TRACKER_SORT_VALUES,
    trackerFilter = ns.TRACKER_FILTER_VALUES,
}

local optionChecks = {}
local pinCategoryOptions = {
    showWorldMapPins = true,
    showUnexplored = true,
    showNormal = true,
    showClass = true,
    showDungeon = true,
    showPvP = true,
    showProfession = true,
    showItemStart = true,
    showSeasonal = true,
    showWarEffort = true,
    showRepeatable = true,
    showBooks = true,
    showBookIcon = true,
}
local MIRROR_CVAR = "ForeverQuestPinsSettings"
local TRIVIAL_GAP_MIN, TRIVIAL_GAP_MAX = 3, 15
local HIGH_LEVEL_GAP_MIN, HIGH_LEVEL_GAP_MAX = 3, 15
local worldMapDropdownHooked = false

local AUTO_ACCEPT_OFFSET_MIN, AUTO_ACCEPT_OFFSET_MAX = -10, 5

local function NormalizeNumber(key, value)
    value = tonumber(value)
    if not value or value ~= value then
        return ns.defaults[key]
    end
    if key == "iconScale" then
        return math.max(50, math.min(150, math.floor(value + 0.5)))
    end
    if key == "bookIconScale" then
        return math.max(25, math.min(150, math.floor(value + 0.5)))
    end
    if key == "minimapButtonPosition" then
        value = value % 360
        if value < 0 then
            value = value + 360
        end
        return value
    end
    if key == "questFinderX" or key == "questFinderY" then
        return math.max(-5000, math.min(5000, math.floor(value + 0.5)))
    end
    if key == "trivialLevelGap" then
        return math.max(TRIVIAL_GAP_MIN, math.min(TRIVIAL_GAP_MAX, math.floor(value + 0.5)))
    end
    if key == "highLevelGap" then
        return math.max(HIGH_LEVEL_GAP_MIN, math.min(HIGH_LEVEL_GAP_MAX, math.floor(value + 0.5)))
    end
    if key == "autoAcceptMinLevelOffset" or key == "autoAcceptLevelOffset" then
        return math.max(AUTO_ACCEPT_OFFSET_MIN, math.min(AUTO_ACCEPT_OFFSET_MAX, math.floor(value + 0.5)))
    end
    if key == "trackerBottomInset" then
        return math.max(0, math.min(60, math.floor(value + 0.5)))
    end
    return math.max(-5, math.min(5, math.floor(value + 0.5)))
end

local function CopyDefaults(src, dest)
    dest = dest or {}
    for key, value in pairs(src) do
        if type(value) == "table" then
            dest[key] = CopyDefaults(value, dest[key])
        elseif dest[key] == nil then
            dest[key] = value
        end
    end
    return dest
end

local function MirrorReady()
    return C_CVar
        and type(C_CVar.GetCVar) == "function"
        and type(C_CVar.SetCVar) == "function"
        and type(C_CVar.RegisterCVar) == "function"
end

local function ReadMirror()
    if not MirrorReady() then
        return nil
    end
    local ok, text = pcall(C_CVar.GetCVar, MIRROR_CVAR)
    if not ok or text == nil then
        pcall(C_CVar.RegisterCVar, MIRROR_CVAR, "")
        ok, text = pcall(C_CVar.GetCVar, MIRROR_CVAR)
    end
    if not ok then
        return nil
    end
    return text
end

local function DecodeMirror()
    local text = ReadMirror()
    ns.settingsMirror = text
    if type(text) ~= "string" or text == "" then
        return nil
    end
    local mirror = {}
    local offset = tonumber(text:match("autoAcceptLevelOffset=([%-]?%d+)"))
    if offset and offset >= AUTO_ACCEPT_OFFSET_MIN and offset <= AUTO_ACCEPT_OFFSET_MAX then
        mirror.autoAcceptLevelOffset = offset
    end
    local minOffset = tonumber(text:match("autoAcceptMinLevelOffset=([%-]?%d+)"))
    if minOffset and minOffset >= AUTO_ACCEPT_OFFSET_MIN and minOffset <= AUTO_ACCEPT_OFFSET_MAX then
        mirror.autoAcceptMinLevelOffset = minOffset
    end
    local iconScale = tonumber(text:match("iconScale=(%d+)"))
    if iconScale and iconScale >= 50 and iconScale <= 150 then
        mirror.iconScale = iconScale
    end
    local bookIconScale = tonumber(text:match("bookIconScale=(%d+)"))
    if bookIconScale and bookIconScale >= 25 and bookIconScale <= 150 then
        mirror.bookIconScale = bookIconScale
    end
    local minimapButtonPosition = tonumber(text:match("minimapButtonPosition=(%d+)"))
    if minimapButtonPosition and minimapButtonPosition >= 0 and minimapButtonPosition <= 359 then
        mirror.minimapButtonPosition = minimapButtonPosition
    end
    local questFinderX = tonumber(text:match("questFinderX=([%-]?%d+)"))
    local questFinderY = tonumber(text:match("questFinderY=([%-]?%d+)"))
    if questFinderX and questFinderY then
        mirror.questFinderX = questFinderX
        mirror.questFinderY = questFinderY
    end
    local trivialLevelGap = tonumber(text:match("trivialLevelGap=(%d+)"))
    if trivialLevelGap and trivialLevelGap >= TRIVIAL_GAP_MIN and trivialLevelGap <= TRIVIAL_GAP_MAX then
        mirror.trivialLevelGap = trivialLevelGap
    end
    local highLevelGap = tonumber(text:match("highLevelGap=(%d+)"))
    if highLevelGap and highLevelGap >= HIGH_LEVEL_GAP_MIN and highLevelGap <= HIGH_LEVEL_GAP_MAX then
        mirror.highLevelGap = highLevelGap
    end
    local legacyHighLevelLimit = text:match("limitHighLevelQuests=([01])")
    if legacyHighLevelLimit then
        mirror.limitHighLevelQuests = legacyHighLevelLimit == "1"
    end
    mirror.waypointProvider = text:match("waypointProvider=(%a+)")
    local trackerSort = text:match("trackerSort=(%a+)")
    if trackerSort and ns.TRACKER_SORT_VALUES[trackerSort] then
        mirror.trackerSort = trackerSort
    end
    local trackerFilter = text:match("trackerFilter=(%a+)")
    if trackerFilter and ns.TRACKER_FILTER_VALUES[trackerFilter] then
        mirror.trackerFilter = trackerFilter
    end
    local trackerBottomInset = tonumber(text:match("trackerBottomInset=(%d+)"))
    if trackerBottomInset and trackerBottomInset >= 0 and trackerBottomInset <= 60 then
        mirror.trackerBottomInset = trackerBottomInset
    end
    mirror._revision = tonumber(text:match("revision=(%d+)")) or 0
    mirror._setupComplete = text:match("setupComplete=1") ~= nil
    mirror._newsVersion = text:match("newsVersion=([%d%.]+)")
    mirror._trackerBetaSeenV2 = text:match("trackerBetaSeen=1") ~= nil
    mirror._trackerCollapseResetV2 = text:match("trackerCollapseReset=1") ~= nil
    for key, raw in text:gmatch("([%w_]+)=([01])") do
        if type(ns.defaults[key]) == "boolean" then
            mirror[key] = raw == "1"
        end
    end
    return mirror
end

local function HasOptions(db)
    if type(db) ~= "table" then
        return false
    end
    for key in pairs(ns.defaults) do
        if db[key] ~= nil then
            return true
        end
    end
    return false
end

local function Revision(db)
    local revision = type(db) == "table" and tonumber(db._revision) or nil
    if not revision or revision < 0 then
        return 0
    end
    return math.floor(revision)
end

local function CopySettings(src, dest, revision)
    if type(src) ~= "table" or type(dest) ~= "table" then
        return
    end
    for key in pairs(ns.defaults) do
        if src[key] ~= nil then
            if type(ns.defaults[key]) == "number" then
                dest[key] = NormalizeNumber(key, src[key])
            elseif trackerStringOptions[key] then
                dest[key] = trackerStringOptions[key][src[key]] and src[key] or ns.defaults[key]
            elseif key == "waypointProvider" then
                dest[key] = src[key] == "tomtom" and "tomtom" or "blizzard"
            else
                dest[key] = src[key] and true or false
            end
        else
            dest[key] = ns.defaults[key]
        end
    end
    dest._revision = revision or Revision(src)
end

local function ChooseSettings(account, character, legacyAccount, legacyCharacter, mirror)
    local candidates = { account, character, legacyAccount, legacyCharacter, mirror }
    local newest
    local newestRevision = 0
    for i = 1, #candidates do
        local candidate = candidates[i]
        local revision = Revision(candidate)
        if HasOptions(candidate) and revision > newestRevision then
            newest = candidate
            newestRevision = revision
        end
    end
    if newest then
        return newest, newestRevision
    end
    -- One-time migration for stores written before revisions existed. The
    -- canonical account table wins when populated, followed by its character
    -- copy, the legacy stores, and finally the best-effort CVar mirror.
    for i = 1, #candidates do
        if HasOptions(candidates[i]) then
            return candidates[i], 1
        end
    end
    return account, 1
end

local function SaveMirror(db)
    db = db or ns.db
    if not db or not MirrorReady() then
        return
    end
    local keys = {}
    for key, value in pairs(ns.defaults) do
        if type(value) == "boolean" then
            keys[#keys + 1] = key
        end
    end
    table.sort(keys)
    local parts = { "revision=" .. tostring(Revision(db)), "waypointProvider=" .. db.waypointProvider }
    if db._setupComplete then parts[#parts + 1] = "setupComplete=1" end
    if db._newsVersion then parts[#parts + 1] = "newsVersion=" .. db._newsVersion end
    if db._trackerBetaSeenV2 then parts[#parts + 1] = "trackerBetaSeen=1" end
    if db._trackerCollapseResetV2 then parts[#parts + 1] = "trackerCollapseReset=1" end
    parts[#parts + 1] = "autoAcceptLevelOffset=" .. tostring(db.autoAcceptLevelOffset or 1)
    parts[#parts + 1] = "autoAcceptMinLevelOffset="
        .. tostring(db.autoAcceptMinLevelOffset or ns.defaults.autoAcceptMinLevelOffset)
    parts[#parts + 1] = "iconScale=" .. tostring(db.iconScale or 100)
    parts[#parts + 1] = "bookIconScale=" .. tostring(db.bookIconScale or ns.defaults.bookIconScale)
    parts[#parts + 1] = "minimapButtonPosition="
        .. tostring(math.floor((db.minimapButtonPosition or ns.defaults.minimapButtonPosition) % 360))
    parts[#parts + 1] = "questFinderX=" .. tostring(db.questFinderX or 0)
    parts[#parts + 1] = "questFinderY=" .. tostring(db.questFinderY or 0)
    parts[#parts + 1] = "trivialLevelGap=" .. tostring(db.trivialLevelGap or ns.defaults.trivialLevelGap)
    parts[#parts + 1] = "highLevelGap=" .. tostring(db.highLevelGap or ns.defaults.highLevelGap)
    parts[#parts + 1] = "trackerSort=" .. tostring(db.trackerSort or ns.defaults.trackerSort)
    parts[#parts + 1] = "trackerFilter=" .. tostring(db.trackerFilter or ns.defaults.trackerFilter)
    parts[#parts + 1] = "trackerBottomInset=" .. tostring(db.trackerBottomInset or ns.defaults.trackerBottomInset)
    for i = 1, #keys do
        local key = keys[i]
        parts[#parts + 1] = key .. "=" .. (db[key] and "1" or "0")
    end
    local text = table.concat(parts, ";")
    if pcall(C_CVar.SetCVar, MIRROR_CVAR, text) then
        ns.settingsMirror = text
    end
end

function ns.InitSettings()
    if ns.db then
        return ns.db
    end

    -- Keep the older stores declared so existing installs migrate without
    -- loss. Renaming stores does not fix Forever's SavedVariables loader bug.
    if type(ForeverQuestPinsDB) ~= "table" then
        ForeverQuestPinsDB = {}
    end
    if type(ForeverQuestPinsCharDB) ~= "table" then
        ForeverQuestPinsCharDB = {}
    end
    if type(ForeverQuestPinsDB_Settings) ~= "table" then
        ForeverQuestPinsDB_Settings = {}
    end
    if type(ForeverQuestPinsCharacterSettings) ~= "table" then
        ForeverQuestPinsCharacterSettings = {}
    end
    local account = ForeverQuestPinsDB
    local character = ForeverQuestPinsCharDB
    local legacyAccount = ForeverQuestPinsDB_Settings
    local legacyCharacter = ForeverQuestPinsCharacterSettings
    local mirror = DecodeMirror()
    local source, revision = ChooseSettings(
        account,
        character,
        legacyAccount,
        legacyCharacter,
        mirror
    )

    -- These markers do not participate in option revision selection.
    local stores = { account, character, legacyAccount, legacyCharacter, mirror or {} }
    local setupComplete, newsVersion = false, nil
    for i = 1, #stores do
        setupComplete = setupComplete or stores[i]._setupComplete == true
        local version = stores[i]._newsVersion
        if type(version) == "string" and version:match("^%d+%.%d+%.%d+$") then
            local major, minor, patch = version:match("^(%d+)%.(%d+)%.(%d+)$")
            local score = tonumber(major) * 100000000 + tonumber(minor) * 10000 + tonumber(patch)
            if not newsVersion or score > newsVersion.score then
                newsVersion = { value = version, score = score }
            end
        end
    end

    if source.limitHighLevelQuests ~= nil then
        if not source.limitHighLevelQuests then
            source.highLevelGap = HIGH_LEVEL_GAP_MAX
        end
        source.limitHighLevelQuests = nil
    end

    CopySettings(source, account, revision)
    CopyDefaults(ns.defaults, account)
    account._revision = revision
    CopySettings(account, character, revision)
    CopySettings(account, legacyAccount, revision)
    CopySettings(account, legacyCharacter, revision)

    -- The first tracker beta was removed in 1.1.7. Reset any stale opt-in once
    -- for every install, then respect a later player choice. This uses a new
    -- marker so the retired _trackerBetaSeen value cannot skip the reset.
    local trackerBetaSeen = false
    for i = 1, #stores do
        if stores[i]._trackerBetaSeenV2 then
            trackerBetaSeen = true
            break
        end
    end
    if not trackerBetaSeen then
        account.enhanceQuestTracker = false
        CopySettings(account, character, revision)
        CopySettings(account, legacyAccount, revision)
        CopySettings(account, legacyCharacter, revision)
    end
    for i = 1, 4 do
        stores[i]._trackerBetaSeenV2 = true
    end

    -- The retired beta also stored per-character collapsed zones. Clear that
    -- orphaned state once so the rebuilt tracker starts expanded; later
    -- collapses are preserved on this and future sessions.
    local collapseResetSeen = false
    for i = 1, #stores do
        if stores[i]._trackerCollapseResetV2 then
            collapseResetSeen = true
            break
        end
    end
    if not collapseResetSeen then
        account.trackerCollapsedZones = nil
    end
    for i = 1, 4 do
        stores[i]._trackerCollapseResetV2 = true
    end

    for i = 1, 4 do
        stores[i]._setupComplete = setupComplete or nil
        stores[i]._newsVersion = newsVersion and newsVersion.value or nil
    end
    ns.db = account
    ns.settingsSource = source == account and "account"
        or (source == character and "character"
        or (source == legacyAccount and "legacy-account"
        or (source == legacyCharacter and "legacy-character" or "cvar")))
    SaveMirror(account)
    return account
end

function ns.SaveWelcomeState(setupComplete, newsVersion)
    local db = ns.db or ns.InitSettings()
    for _, store in ipairs({ ForeverQuestPinsDB, ForeverQuestPinsCharDB, ForeverQuestPinsDB_Settings, ForeverQuestPinsCharacterSettings }) do
        if setupComplete then store._setupComplete = true end
        if newsVersion then store._newsVersion = newsVersion end
    end
    SaveMirror(db)
end

local function SyncSettings()
    local db = ns.db or ns.InitSettings()
    CopySettings(db, ForeverQuestPinsDB, Revision(db))
    CopySettings(db, ForeverQuestPinsCharDB, Revision(db))
    CopySettings(db, ForeverQuestPinsDB_Settings, Revision(db))
    CopySettings(db, ForeverQuestPinsCharacterSettings, Revision(db))
    SaveMirror(db)
    return db
end

function ns.FlushSettings()
    return SyncSettings()
end

function ns.WipeSettings()
    local db = ns.InitSettings()
    if ns.ClearWaypoint then ns.ClearWaypoint() end
    for key, value in pairs(ns.defaults) do
        db[key] = value
    end
    db.trackerCollapsedZones = nil
    db._revision = Revision(db) + 1
    SyncSettings()
    if ns.ApplySparkleSetting then
        if ns.GetOption("sparkleQuestItems") then
            ns.ApplySparkleSetting()
        elseif ns.DisableSparkleSetting then
            ns.DisableSparkleSetting()
        end
    end
    if ns.SyncSettingsCheckboxes then
        ns.SyncSettingsCheckboxes()
    end
    if ns.NotifyTrackerOptionsChanged then
        ns.NotifyTrackerOptionsChanged()
    end
end

function ns.GetSettings()
    return ns.db
end

function ns.GetOption(key)
    if key == "showInGameNavigation" then
        return C_CVar and type(C_CVar.GetCVar) == "function"
            and C_CVar.GetCVar("showInGameNavigation") == "1" or false
    end
    local settings = ns.db
    if settings and settings[key] ~= nil then
        return settings[key]
    end
    return ns.defaults[key]
end

ns.AUTO_ACCEPT_OFFSET_MIN, ns.AUTO_ACCEPT_OFFSET_MAX = AUTO_ACCEPT_OFFSET_MIN, AUTO_ACCEPT_OFFSET_MAX

-- One track with two handles for a level window. The game has no stock
-- two-handle slider, so this is built from a frame, textures and buttons.
-- getValues() returns the current (low, high); onChange(low, high) is called
-- only when the user moves a handle. Options can set ranges, endpoint labels,
-- label text, and per-handle bounds.
function ns.CreateLevelRangeSlider(parent, getValues, onChange, options)
    options = options or {}
    local minValue = options.min or AUTO_ACCEPT_OFFSET_MIN
    local maxValue = options.max or AUTO_ACCEPT_OFFSET_MAX
    local lowMin = options.lowMin or minValue
    local lowMax = options.lowMax or maxValue
    local highMin = options.highMin or minValue
    local highMax = options.highMax or maxValue
    local width = 240
    local frame = CreateFrame("Frame", nil, parent)
    frame:SetSize(width, 24)
    frame.isLevelRange = true
    local track = frame:CreateTexture(nil, "BACKGROUND")
    track:SetPoint("LEFT", frame, "LEFT", 0, 0)
    track:SetSize(width, 6)
    track:SetColorTexture(0, 0, 0, 0.6)
    local fill = frame:CreateTexture(nil, "BORDER")
    fill:SetHeight(6)
    fill:SetColorTexture(1, 0.82, 0, 0.7)
    local label = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    label:SetPoint("BOTTOM", frame, "TOP", 0, 2)
    frame.label = label
    local low = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    low:SetPoint("TOPLEFT", frame, "BOTTOMLEFT", 0, 2)
    low:SetText(options.lowLabel or ("%+d"):format(minValue))
    local high = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    high:SetPoint("TOPRIGHT", frame, "BOTTOMRIGHT", 0, 2)
    high:SetText(options.highLabel or ("%+d"):format(maxValue))
    local yours = frame:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    yours:SetPoint("TOP", track, "LEFT", (0 - minValue) / (maxValue - minValue) * width, -6)
    yours:SetText("0")
    if options.zeroLabel == false then
        yours:Hide()
    end

    local function X(value)
        return (value - minValue) / (maxValue - minValue) * width
    end
    local function Thumb()
        local thumb = CreateFrame("Button", nil, frame)
        thumb:SetSize(32, 32)
        local texture = thumb:CreateTexture(nil, "ARTWORK")
        texture:SetAllPoints()
        texture:SetTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
        return thumb
    end
    local lowThumb, highThumb = Thumb(), Thumb()
    frame.lowValue, frame.highValue = minValue, maxValue
    local lowActive, highActive = true, true

    local function Render()
        lowThumb:ClearAllPoints()
        lowThumb:SetPoint("CENTER", track, "LEFT", X(frame.lowValue), 0)
        highThumb:ClearAllPoints()
        highThumb:SetPoint("CENTER", track, "LEFT", X(frame.highValue), 0)
        fill:ClearAllPoints()
        fill:SetPoint("LEFT", track, "LEFT", X(frame.lowValue), 0)
        fill:SetWidth(math.max(1, X(frame.highValue) - X(frame.lowValue)))
        local playerLevel = UnitLevel and UnitLevel("player")
        local text
        if options.formatText then
            text = options.formatText(frame.lowValue, frame.highValue)
        else
            text = (L["Auto-accept quest levels: yours %+d to %+d"]):format(frame.lowValue, frame.highValue)
            if type(playerLevel) == "number" and playerLevel > 0 then
                text = text .. (" (%d-%d)"):format(
                    math.max(1, playerLevel + frame.lowValue), playerLevel + frame.highValue)
            end
        end
        label:SetText(text)
        frame.labelText = text
    end

    -- Moves one handle from user input, keeping low <= high.
    function frame:SetUserValue(which, value)
        value = math.max(minValue, math.min(maxValue, math.floor(value + 0.5)))
        if which == "low" then
            value = math.max(lowMin, math.min(lowMax, value))
            value = math.min(value, self.highValue)
            if value == self.lowValue then return end
            self.lowValue = value
        else
            value = math.max(highMin, math.min(highMax, value))
            value = math.max(value, self.lowValue)
            if value == self.highValue then return end
            self.highValue = value
        end
        Render()
        onChange(self.lowValue, self.highValue)
    end

    function frame:ApplySaved()
        local lowValue, highValue = getValues()
        self.lowValue = math.max(lowMin, math.min(lowMax, tonumber(lowValue) or lowMin))
        self.highValue = math.max(highMin, math.min(highMax, tonumber(highValue) or highMax))
        self.highValue = math.max(self.lowValue, self.highValue)
        Render()
    end

    function frame:SetActive(active)
        self.active = active and true or false
        self:EnableMouse(self.active)
        lowThumb:EnableMouse(self.active and lowActive)
        highThumb:EnableMouse(self.active and highActive)
        self:SetAlpha(self.active and 1 or 0.5)
    end

    function frame:SetLowActive(active)
        lowActive = active and true or false
        self.lowActive = lowActive
        lowThumb:EnableMouse(self.active and lowActive)
        lowThumb:SetAlpha(lowActive and 1 or 0.35)
    end

    function frame:SetHighActive(active)
        highActive = active and true or false
        self.highActive = highActive
        highThumb:EnableMouse(self.active and highActive)
        highThumb:SetAlpha(highActive and 1 or 0.35)
    end

    local dragging
    local function CursorValue()
        local x = GetCursorPosition()
        local scale = frame:GetEffectiveScale()
        local left = track:GetLeft()
        if not x or not scale or not left then return nil end
        return minValue + (x / scale - left) / width * (maxValue - minValue)
    end
    local function Drag()
        local value = CursorValue()
        if not value then return end
        local which = dragging
        -- When both handles share a value, the drag direction picks the handle.
        if frame.lowValue == frame.highValue then
            which = value < frame.lowValue and "low" or "high"
        end
        frame:SetUserValue(which, value)
    end
    local function StartDrag(which)
        if not frame.active or (which == "low" and not lowActive) or (which == "high" and not highActive) then
            return
        end
        dragging = which
        frame:SetScript("OnUpdate", Drag)
    end
    local function StopDrag()
        dragging = nil
        frame:SetScript("OnUpdate", nil)
    end
    lowThumb:SetScript("OnMouseDown", function() StartDrag("low") end)
    highThumb:SetScript("OnMouseDown", function() StartDrag("high") end)
    lowThumb:SetScript("OnMouseUp", StopDrag)
    highThumb:SetScript("OnMouseUp", StopDrag)
    frame:SetScript("OnHide", StopDrag)
    -- Clicking the track grabs the nearer handle.
    frame:SetScript("OnMouseDown", function()
        local value = CursorValue()
        if not value then return end
        local nearer = math.abs(value - frame.lowValue) <= math.abs(value - frame.highValue) and "low" or "high"
        if frame.lowValue == frame.highValue then nearer = value < frame.lowValue and "low" or "high" end
        if (nearer == "low" and not lowActive) or (nearer == "high" and not highActive) then return end
        StartDrag(nearer)
        Drag()
    end)
    frame:SetScript("OnMouseUp", StopDrag)
    frame:SetActive(true)
    return frame
end

-- Returns the auto-accept window as offsets from the player's level. The
-- minimum never exceeds the maximum, so a negative maximum still works.
function ns.GetAutoAcceptLevelRange()
    local maxOffset = tonumber(ns.GetOption("autoAcceptLevelOffset")) or ns.defaults.autoAcceptLevelOffset
    local minOffset = tonumber(ns.GetOption("autoAcceptMinLevelOffset")) or ns.defaults.autoAcceptMinLevelOffset
    return math.min(minOffset, maxOffset), maxOffset
end

function ns.SetOption(key, value)
    if key == "showInGameNavigation" then
        if not C_CVar or type(C_CVar.GetCVar) ~= "function"
            or type(C_CVar.SetCVar) ~= "function"
            or C_CVar.GetCVar("showInGameNavigation") == nil then
            print(L["|cff33ff99Forever Quest Pins:|r In-world navigation is unavailable on this client."])
            return
        end
        C_CVar.SetCVar("showInGameNavigation", value and "1" or "0")
        if ns.SyncSettingsCheckboxes then ns.SyncSettingsCheckboxes() end
        return
    end
    if trackerStringOptions[key] then
        if not trackerStringOptions[key][value] then
            return
        end
    elseif key == "waypointProvider" then
        if value ~= "blizzard" and value ~= "tomtom" then return end
        if value ~= ns.GetOption(key) and ns.ClearWaypoint then ns.ClearWaypoint() end
    elseif type(ns.defaults[key]) == "number" then
        if tonumber(value) == nil then
            return
        end
        value = NormalizeNumber(key, value)
    else
        value = value and true or false
    end
    local db = ns.db or ns.InitSettings()
    db[key] = value
    db._revision = Revision(db) + 1
    SyncSettings()
    if key == "enabled" and not value and ns.MapPins then
        ns.MapPins:Clear()
    end
    if key == "showNameplateIcons" and not value and ns.Nameplates then
        ns.Nameplates:Clear()
    end
    if key == "showMinimapButton" and ns.RefreshMinimapButton then
        ns.RefreshMinimapButton()
    end
    if ns.SyncSettingsCheckboxes then ns.SyncSettingsCheckboxes() end
    if key == "hideQuestTrackerInCombat" and ns.SyncQuestTrackerCombatVisibility then
        ns.SyncQuestTrackerCombatVisibility()
    end
    if key == "sparkleQuestItems" then
        if value then
            if ns.ApplySparkleSetting then ns.ApplySparkleSetting() end
        elseif ns.DisableSparkleSetting then
            ns.DisableSparkleSetting()
        end
    end
    local trackerOption = key == "enhanceQuestTracker"
        or key == "trackerSort"
        or key == "trackerFilter"
        or key == "trackerBottomInset"
        or key == "selectNearestQuest"
    if trackerOption then
        if ns.NotifyTrackerOptionsChanged then
            ns.NotifyTrackerOptionsChanged(key)
        end
    elseif ns.RequestRefresh then
        ns.RequestRefresh("settings")
    end
end

-- The map's own tracking menu is the one place players already look for
-- filter options. Register the addon's filters there instead of drawing a
-- second button and list over the map.
local WORLD_MAP_FILTERS = {
    { "enabled", L["Quest start"] },
    { "showWorldMapPins", L["World and continent quest pins"] },
    { "showUnexplored", L["Quests in unexplored areas"] },
    { "showNormal", L["Normal quest start"] },
    { "showClass", L["Class quest"] },
    { "showDungeon", L["Dungeon / raid quest"] },
    { "showPvP", L["PvP quest"] },
    { "showProfession", L["Profession quest"] },
    { "showItemStart", L["Item drop quest"] },
    { "showSeasonal", L["Seasonal / holiday quest"] },
    { "showWarEffort", L["AQ war effort"] },
    { "showWarEffortAlways", L["Always show AQ war effort pins"] },
    { "showRepeatable", L["Repeatable quest"] },
    { "showBooks", L["Collectible book quest"] },
    { "enablePinTracking", L["Click pins to track quest starts"] },
}

function ns.TryRegisterWorldMapDropdown()
    if worldMapDropdownHooked then
        return true
    end
    if not MenuUtil
        or type(MenuUtil.CreateCheckbox) ~= "function"
        or not Menu
        or type(Menu.ModifyMenu) ~= "function" then
        return false
    end

    local ok = pcall(Menu.ModifyMenu, "MENU_WORLD_MAP_TRACKING", function(_, rootDescription)
        rootDescription:CreateDivider()
        rootDescription:CreateTitle("Forever Quest Pins")
        for _, filter in ipairs(WORLD_MAP_FILTERS) do
            local key = filter[1]
            local button = MenuUtil.CreateCheckbox(filter[2], function()
                return ns.GetOption(key)
            end, function()
                ns.SetOption(key, not ns.GetOption(key))
            end)
            if pinCategoryOptions[key] then
                button:SetEnabled(function() return ns.GetOption("enabled") end)
            end
            rootDescription:Insert(button)
        end
    end)
    if not ok then
        return false
    end
    worldMapDropdownHooked = true
    return true
end

local function Print(message)
    print("|cffffd100Forever Quest Pins:|r " .. tostring(message))
end

local function ToggleFlag(key, label)
    local value = not ns.GetOption(key)
    ns.SetOption(key, value)
    Print(label .. ": " .. (value and L["on"] or L["off"]))
    return value
end

function ns.SlashCommand(msg)
    msg = (msg or ""):gsub("^%s+", ""):gsub("%s+$", ""):lower()
    if msg == "setup" and ns.ShowSetup then
        ns.ShowSetup()
        return
    end
    if msg == "finder" and ns.ShowQuestFinder then
        ns.ShowQuestFinder()
        return
    end
    if msg == "finderdebug" and ns.QuestFinder and ns.QuestFinder.Debug then
        ns.QuestFinder.Debug()
        return
    end
    if msg == "finderreset" and ns.QuestFinder and ns.QuestFinder.ResetPosition then
        ns.QuestFinder.ResetPosition()
        Print(L["Quest Finder position reset."])
        return
    end
    if msg == "options" and ns.OpenSettings then
        ns.OpenSettings()
        return
    end
    if msg == "" or msg == "help" then
        Print(L["Commands:"])
        print(L["  /fqp setup   Open the setup guide"])
        print(L["  /fqp finder  Open Quest Finder"])
        print(L["  /fqp finderreset Reset Quest Finder to the screen center"])
        print(L["  /fqp finderdebug Print Quest Finder counts and active filters"])
        print(L["  /fqp options Open addon settings"])
        print(L["  /fqp track <id> Track a quest start, objective, or turn-in"])
        print(L["  /fqp nearest  Select the nearest tracked quest"])
        print(L["  /fqp clear    Clear the addon waypoint"])
        print(L["  /fqp on       Enable quest-start pins"])
        print(L["  /fqp off      Disable quest-start pins"])
        print(L["  /fqp trivial  Toggle low-level/trivial pins (off by default)"])
        print((L["  /fqp trivial <%d-%d> Hide quests this many levels below you (default %d)"]):format(
            TRIVIAL_GAP_MIN, TRIVIAL_GAP_MAX, ns.defaults.trivialLevelGap))
        print((L["  /fqp highlevel <%d-%d> Hide quests this many levels above you (default %d means show all)"]):format(
            HIGH_LEVEL_GAP_MIN, HIGH_LEVEL_GAP_MAX, ns.defaults.highLevelGap))
        print(L["  /fqp repeatable Toggle repeatable quest pins (on by default)"])
        print(L["  /fqp books    Toggle collectible book quest pins (off by default)"])
        print(L["  /fqp spawns   Toggle grouped spawn pins (on by default)"])
        print(L["  /fqp seasonal Toggle holiday/seasonal pins (off by default)"])
        print(L["  /fqp pvp      Toggle PvP quest pins (off by default)"])
        print(L["  /fqp unexplored Toggle quest pins in unexplored areas (on by default)"])
        print(L["  /fqp wareffort Toggle AQ war effort pins in capitals (off by default)"])
        print(L["  /fqp wareffort always Always show AQ war effort pins"])
        print(L["  /fqp accept   Toggle auto-accept quests"])
        print(L["  /fqp turnin   Toggle auto-turn in quests"])
        print(L["  /fqp breadcrumb Toggle skipped-breadcrumb warnings"])
        print(L["  /fqp breadcrumbtest Preview the skipped-breadcrumb dialog"])
        print(L["  /fqp npctooltip Toggle quest accept and ready turn-in lines on NPC mouseover"])
        print(L["  /fqp nameplates Toggle quest icons on nameplates (on by default)"])
        print(L["  /fqp chatlinks Toggle clickable Questie chat links (on by default)"])
        print(L["  /fqp nameplatedebug Print visible nameplate icon state"])
        print(L["  /fqp hidden   List quest pins hidden with Shift-click on this character"])
        print(L["  /fqp unhide <id|all> Restore one or all hidden quest pins"])
        print(L["  /fqp debug    Toggle debug tooltips and chat diagnostics"])
        print(L["  /fqp refresh  Rebuild pins on the current map"])
        print(L["  /fqp stats    Print database and pin counts"])
        print(L["  /fqp settings Print saved option values (debug)"])
        print(L["  /fqp wipe     Reset options (only needed after an older broken build)"])
        print(L["  /fqp apis     Print which Forever map/quest APIs are present"])
        print(L["  /fqp taint    List Blizzard fields tainted by an addon (debug)"])
        print("  /fqp taint capture on  Record taint actions until reload (debug)")
        print("  /fqp taint capture hooks  Add write stacks, which can taint until reload (debug)")
        print(L["  /fqp why <id> Show why a quest is pinned or hidden"])
        print(L["  /fqp available List quests that should pin on this map"])
        return
    end

    local trackID = tonumber(msg:match("^track%s+(%d+)$"))
    if trackID and ns.TrackQuest then
        ns.TrackQuest(trackID)
        return
    end
    if msg == "clear" and ns.ClearWaypoint then
        ns.ClearWaypoint()
        return
    end
    if msg == "nearest" then
        if InputUtil and type(InputUtil.IsGamepadUIEnabled) == "function"
            and InputUtil.IsGamepadUIEnabled() then
            Print(L["The quest tracker is unavailable in gamepad UI."])
            return
        end
        if ns.AddOnActionsRestricted and ns.AddOnActionsRestricted() then
            Print(L["Select nearest quest is unavailable in combat."])
            return
        end
        if ns.SelectNearestQuest then
            if ns.SelectNearestQuest() then
                Print(L["Selected the nearest quest."])
            else
                Print(L["No tracked quest with a location was found."])
            end
        end
        return
    end
    if msg == "on" then
        ns.SetOption("enabled", true)
        Print(L["Pins enabled."])
        return
    end
    if msg == "off" then
        ns.SetOption("enabled", false)
        Print(L["Pins disabled."])
        if ns.MapPins then
            ns.MapPins:Clear()
        end
        return
    end
    if msg == "hidden" then
        ns.PrintHiddenQuests()
        return
    end
    if msg == "unhide" then
        ns.UnhideFromSlash("")
        return
    end
    local unhideArg = msg:match("^unhide%s+(.+)$")
    if unhideArg then
        ns.UnhideFromSlash(unhideArg)
        return
    end
    if msg == "npctooltip" or msg == "npctooltips" then
        ToggleFlag("showNPCTooltips", L["NPC quest tooltips"])
        return
    end
    if msg == "nameplates" or msg == "nameplate" then
        ToggleFlag("showNameplateIcons", L["Nameplate quest icons"])
        return
    end
    if msg == "chatlinks" then
        ToggleFlag("translateQuestieLinks", L["Make Questie chat links clickable"])
        return
    end
    if msg == "nameplatedebug" then
        if ns.Nameplates and ns.Nameplates.Debug then
            ns.Nameplates:Debug()
        else
            Print(L["Nameplates module not loaded."])
        end
        return
    end
    if msg == "debug" then
        ToggleFlag("debug", "Debug")
        return
    end
    if msg == "trivial" then
        ToggleFlag("showTrivial", L["Show trivial quests"])
        return
    end
    local trivialGap = msg:match("^trivial%s+(%d+)$")
    if trivialGap then
        ns.SetOption("trivialLevelGap", trivialGap)
        Print((L["Low-level pins: hiding quests %d+ levels below you."]):format(ns.GetOption("trivialLevelGap")))
        if ns.GetOption("showTrivial") then
            Print(L["Low-level pins are currently shown. Type /fqp trivial to hide them."])
        end
        return
    end
    local highLevelGap = msg:match("^highlevel%s+(%d+)$")
    if highLevelGap then
        ns.SetOption("highLevelGap", highLevelGap)
        local gap = ns.GetOption("highLevelGap")
        Print(gap == HIGH_LEVEL_GAP_MAX and L["Showing quests at every level above you."]
            or (L["Hiding quests %d+ levels above you."]):format(gap))
        return
    end
    if msg == "repeatable" then
        ToggleFlag("showRepeatable", L["Show repeatable quests"])
        return
    end
    if msg == "books" then
        ToggleFlag("showBooks", L["Show collectible book quest pins"])
        return
    end
    if msg == "spawns" or msg == "spawnclusters" then
        ToggleFlag("showSpawnClusters", L["Show spawn clusters"])
        return
    end
    if msg == "seasonal" then
        ToggleFlag("showSeasonal", L["Show seasonal/holiday pins"])
        return
    end
    if msg == "pvp" then
        ToggleFlag("showPvP", L["Show PvP quest pins"])
        return
    end
    if msg == "unexplored" then
        ToggleFlag("showUnexplored", L["Show quests in unexplored areas"])
        return
    end
    if msg == "wareffort always" or msg == "war always" then
        ToggleFlag("showWarEffortAlways", L["Always show AQ war effort pins"])
        return
    end
    if msg == "wareffort" or msg == "war" then
        ToggleFlag("showWarEffort", L["Show AQ war effort pins"])
        return
    end
    if msg == "accept" then
        ToggleFlag("autoAccept", L["Auto-accept quests"])
        return
    end
    if msg == "turnin" then
        ToggleFlag("autoTurnIn", L["Auto-turn in quests"])
        return
    end
    if msg == "breadcrumb" then
        ToggleFlag("warnSkippedBreadcrumb", L["Skipped breadcrumb warnings"])
        return
    end
    if msg == "breadcrumbtest" then
        if ns.Breadcrumbs and ns.Breadcrumbs.ShowPreview then
            ns.Breadcrumbs.ShowPreview()
        else
            Print(L["Breadcrumb warnings are not loaded."])
        end
        return
    end
    if msg == "refresh" then
        if ns.RefreshNow then
            ns.RefreshNow("slash")
        end
        Print(L["Refreshed."])
        return
    end
    if msg == "stats" then
        ns.PrintStats()
        return
    end
    if msg == "settings" then
        ns.PrintSettingsDebug()
        return
    end
    if msg == "trackerdebug" then
        if ns.PrintTrackerDebug then
            ns.PrintTrackerDebug()
        end
        return
    end
    if msg == "wipe" then
        ns.WipeSettings()
        Print(L["In-memory options reset to defaults."])
        Print(L["Only needed if you used a 0.1.10–0.1.16 build that left empty SavedVariables."])
        Print(L["Close the game completely, then delete:"])
        print("  WTF\\Account\\<account>\\SavedVariables\\ForeverQuestPins.lua")
        print("  WTF\\Account\\<account>\\<realm>\\<char>\\SavedVariables\\ForeverQuestPins.lua")
        print(L["  (and the .bak next to each)"])
        Print(L["Then start the client. New installs do not need this."])
        return
    end
    if msg == "apis" then
        ns.PrintAPIProbe()
        return
    end
    local taintCapture = msg:match("^taint%s+capture%s+(%a+)$")
    if taintCapture then
        if not ns.TaintWatch then
            return
        end
        if taintCapture == "on" then
            if ns.TaintWatch:Enable(false) then
                Print("Taint capture enabled until reload. Write hooks are off, so recording cannot add map or unit taint.")
            end
        elseif taintCapture == "hooks" then
            if ns.TaintWatch:Enable(true) then
                Print("Taint capture with write hooks enabled until reload. Hooks can add taint until the next reload.")
            end
        else
            ns.TaintWatch:Disable()
            Print("Taint capture disabled. Installed write hooks remain until reload.")
        end
        return
    end
    if msg == "taint" then
        ns.RunTaintScan()
        return
    end

    if msg == "available" then
        ns.PrintAvailableOnMap()
        return
    end

    local whyID = msg:match("^why%s+(%d+)$")
    if whyID then
        ns.PrintQuestWhy(tonumber(whyID))
        return
    end

    Print(L["Unknown command. Type /fqp help"])
end

function ns.PrintStats()
    local meta = ns.Metadata or {}
    local quests = ns.Quests or {}
    local byMap = ns.ByMap or {}
    local count = 0
    for _ in pairs(quests) do
        count = count + 1
    end
    local maps = 0
    for _ in pairs(byMap) do
        maps = maps + 1
    end
    if ns.QuestieDBError then
        Print(ns.QuestieDBError)
    end
    Print((L["QuestieDB %s | %d quests | %d maps"]):format(
        tostring(meta.artifact or meta.artifactCommit or meta.version or "?"),
        count,
        maps
    ))
    local stats = ns.QuestieBuildStats
    if stats and stats.buildErrors and stats.buildErrors > 0 then
        local first = stats.firstBuildError
        print(("  QuestieDB build errors: %d%s"):format(
            stats.buildErrors,
            first and (" (first quest %d)"):format(first.id) or ""
        ))
    end
    if ns.GetOption("debug") and stats and stats.buildTimeMs then
        print(("  QuestieDB build: %.1f ms | contract %s | %d coords"):format(
            stats.buildTimeMs,
            tostring(meta.contractVersion or "?"),
            stats.coordCount or 0
        ))
    end
    Print((L["  auto-accept %s | auto-turn-in %s"]):format(
        ns.GetOption("autoAccept") and L["on"] or L["off"],
        ns.GetOption("autoTurnIn") and L["on"] or L["off"]
    ))
    print((L["  hidden quest pins on this character: %d"]):format(#ns.HiddenQuestIDs()))
    if ns.settingsMode then
        print("  options UI: " .. tostring(ns.settingsMode))
    end
    if ns.MapPins and ns.MapPins.GetStatus then
        local status = ns.MapPins:GetStatus()
        print(("  viewed map %s | painted %s | mode %s | parent %s | hover dots %s"):format(
            tostring(status.viewedMap),
            tostring(status.count),
            tostring(status.mode),
            tostring(status.parent or "?"),
            tostring(status.cloudCount or 0)
        ))
        print(("  refreshes %s (last %s) | display skips %s | pin moves %s"):format(
            tostring(status.refreshes or 0),
            tostring(status.lastRefreshReason or "none"),
            tostring(status.displaySkips or 0),
            tostring(status.pinMoves or 0)
        ))
        if status.lastError then
            print("  last error: " .. tostring(status.lastError))
        end
        if status.icon then
            print("  pin icon: " .. tostring(status.icon))
        end
    end
end

function ns.PrintSettingsDebug()
    ns.InitSettings()
    local account = ForeverQuestPinsDB
    local character = ForeverQuestPinsCharDB
    Print("SavedVariables ForeverQuestPinsDB:")
    print(("  db=%s account=%s character=%s sameAsGlobal=%s mirror=%s source=%s"):format(
        tostring(ns.db ~= nil),
        tostring(type(account) == "table"),
        tostring(type(character) == "table"),
        tostring(ns.db ~= nil and ns.db == ForeverQuestPinsDB),
        tostring(ns.settingsMirror ~= nil and ns.settingsMirror ~= ""),
        tostring(ns.settingsSource or "?")
    ))
    print(("  revisions: account=%s character=%s"):format(
        tostring(Revision(account)),
        tostring(Revision(character))
    ))
    print("  Account, character, and CVar settings are synchronized; the newest revision wins.")
    for _, key in ipairs({
        "enabled",
        "showWorldMapPins",
        "showUnexplored",
        "showTrivial",
        "trivialLevelGap",
        "highLevelGap",
        "showRepeatable",
        "showBooks",
        "showBookIcon",
        "showSpawnClusters",
        "highlightNewQuests",
        "showSeasonal",
        "showPvP",
        "showWarEffort",
        "showWarEffortAlways",
        "autoAccept",
        "autoAcceptRangeEnabled",
        "autoAcceptLevelOffset",
        "autoAcceptMinLevelOffset",
        "autoAcceptSkipGrey",
        "iconScale",
        "waypointProvider",
        "warnSkippedBreadcrumb",
        "autoTurnIn",
        "hideQuestTrackerInCombat",
        "enhanceQuestTracker",
        "trackerSort",
        "trackerFilter",
        "trackerBottomInset",
        "selectNearestQuest",
        "showNPCTooltips",
        "showNameplateIcons",
        "sparkleQuestItems",
        "debug",
    }) do
        local raw = account and account[key]
        local effective = ns.GetOption(key)
        print(("  %s raw=%s effective=%s"):format(
            key,
            raw == nil and "nil" or tostring(raw),
            tostring(effective)
        ))
    end
    if ns.settingsMode then
        print("  options UI: " .. tostring(ns.settingsMode))
    end
end

local function FormatEventWindow(window)
    local startTuple = window and window[1]
    local endTuple = window and window[2]
    if not startTuple or not endTuple then
        return "?"
    end
    return ("%02d/%02d %02d:%02d-%02d/%02d %02d:%02d"):format(
        startTuple[2], startTuple[1], startTuple[3], startTuple[4],
        endTuple[2], endTuple[1], endTuple[3], endTuple[4]
    )
end

function ns.PrintQuestWhy(questID)
    if ns.InvalidateCompletionCache then
        ns.InvalidateCompletionCache()
    end
    if not questID then
        Print(L["Usage: /fqp why <questID>"])
        return
    end
    local data = ns.Quests and ns.Quests[questID]
    if not data then
        Print(L["Quest "] .. tostring(questID) .. L[" is not in the quest database."])
        return
    end
    local title = ns.GetQuestTitle and ns.GetQuestTitle(questID)
    local available, reason = ns.IsQuestAvailable(questID, data)
    Print((L["Quest %s%s: %s (%s)"]):format(
        tostring(questID),
        title and (" " .. title) or "",
        available and L["would pin"] or L["hidden"],
        tostring(reason)
    ))
    print(("  completed=%s in-log=%s"):format(
        tostring(not not ns.IsQuestFlaggedCompleted(questID)),
        tostring(not not ns.IsOnQuest(questID))
    ))
    local qg = data.qg or (data.qgs and data.qgs[1])
    print(("  map %s @ %.1f, %.1f qg=%s faction=%s minLevel=%s"):format(
        tostring(data.mapID),
        data.x or 0,
        data.y or 0,
        tostring(qg or "object"),
        tostring(data.faction or "-"),
        tostring(data.minLevel or "-")
    ))
    if ns.GetEventState then
        local eventActive, eventReason, eventDetail = ns.GetEventState(questID)
        if eventDetail and eventDetail.event then
            print(("  event %s: %s (%s)"):format(
                eventDetail.event,
                eventActive and "live" or "not live",
                tostring(eventReason)
            ))
            if eventDetail.window then
                print("  window " .. FormatEventWindow(eventDetail.window))
            end
            if eventDetail.override then
                print("  override " .. FormatEventWindow(eventDetail.override))
            end
            if eventDetail.now then
                print(("  server time %04d-%02d-%02d %02d:%02d from %s"):format(
                    eventDetail.now.year or 0,
                    eventDetail.now.month,
                    eventDetail.now.day,
                    eventDetail.now.hour,
                    eventDetail.now.minute,
                    tostring(eventDetail.now.source)
                ))
            end
        end
    end
    if ns.IsWarEffortQuest and ns.IsWarEffortQuest(questID, data) then
        local confirmed = ns.HasConfirmedWarEffort and ns.HasConfirmedWarEffort()
        print("  AQ war effort: " .. (confirmed and "phase confirmed this session"
            or "no war effort quest offered or in log"))
        if not ns.GetOption("showWarEffortAlways") then
            print("  use /fqp wareffort always to show these pins without confirmation")
        end
    end
    local viewedMapID = ns.GetViewedMapID and ns.GetViewedMapID()
    if available and ns.ProjectToViewedMap and viewedMapID then
        local nx, ny = ns.ProjectToViewedMap(data.mapID, data.x, data.y, viewedMapID)
        if nx and ny then
            print((L["  would paint on map %s at %.1f, %.1f"]):format(tostring(viewedMapID), nx * 100, ny * 100))
        else
            print(L["  would pin but coords do not project onto the viewed map"])
        end
    end
    if ns.MapPins and ns.MapPins.GetStatus then
        local status = ns.MapPins:GetStatus()
        local painted = status.paintedIDs and status.paintedIDs[questID]
        print("  painted last refresh: " .. (painted and "yes" or "no"))
        print("  map mode " .. tostring(status.mode) .. " parent " .. tostring(status.parent or "?") .. " icon " .. tostring(status.icon or "?"))
    end
    local sourceLists = {
        { "sourceQuestGroup", data.sourceQuestGroup },
        { "sourceQuestSingle", data.sourceQuestSingle },
        { "sourceQuests", data.sourceQuests },
    }
    local sources = {}
    for _, entry in ipairs(sourceLists) do
        local list = entry[2]
        if list and #list > 0 then
            print(("  %s: %s"):format(entry[1], table.concat(list, ", ")))
            for i = 1, #list do
                sources[#sources + 1] = list[i]
            end
        end
    end
    if #sources == 0 then
        print("  prerequisites: none")
        return
    end
    for i = 1, #sources do
        local srcID = sources[i]
        local src = ns.Quests and ns.Quests[srcID]
        print(("  source %s: flagged=%s in-log=%s object=%s treated-complete=%s"):format(
            tostring(srcID),
            tostring(not not ns.IsQuestFlaggedCompleted(srcID)),
            tostring(not not ns.IsOnQuest(srcID)),
            tostring((src and not ns.HasQuestGiver(src)) or false),
            tostring(not not ns.IsSourceSatisfied(srcID))
        ))
    end
end

function ns.PrintAvailableOnMap()
    local viewedMapID = ns.GetViewedMapID and ns.GetViewedMapID()
    if not viewedMapID then
        Print(L["No viewed map. Open the world map first."])
        return
    end
    if ns.InvalidateCompletionCache then
        ns.InvalidateCompletionCache()
    end
    local byMap = ns.ByMap or {}
    local quests = ns.Quests or {}
    local seen = {}
    local count = 0
    Print(L["Would pin on map "] .. tostring(viewedMapID) .. ":")
    local function consider(questID)
        if not questID or seen[questID] then
            return
        end
        seen[questID] = true
        local data = quests[questID]
        if not data then
            return
        end
        local available, reason = ns.IsQuestAvailable(questID, data)
        if not available then
            return
        end
        if ns.ProjectToViewedMap then
            local nx = ns.ProjectToViewedMap(data.mapID, data.x, data.y, viewedMapID)
            if not nx then
                return
            end
        elseif data.mapID ~= viewedMapID then
            return
        end
        count = count + 1
        local title = ns.GetQuestTitle and ns.GetQuestTitle(questID)
        print(("  %s %s @ %.1f, %.1f (%s)"):format(
            tostring(questID),
            title or "",
            data.x or 0,
            data.y or 0,
            tostring(reason)
        ))
    end
    local list = byMap[viewedMapID]
    if list then
        for i = 1, #list do
            consider(list[i])
        end
    end
    for mapID, ids in pairs(byMap) do
        if mapID ~= viewedMapID then
            for i = 1, #ids do
                consider(ids[i])
            end
        end
    end
    if ns.offeredQuestIDs then
        for questID in pairs(ns.offeredQuestIDs) do
            consider(questID)
        end
    end
    print(L["  count "] .. tostring(count))
end

function ns.PrintAPIProbe()
    local function has(value)
        return value and "yes" or "no"
    end
    Print("API probe (verify these on Interface 16001):")
    print("  C_QuestLog.IsQuestFlaggedCompleted: " .. has(C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted))
    print("  C_QuestLog.GetAllCompletedQuestIDs: " .. has(C_QuestLog and C_QuestLog.GetAllCompletedQuestIDs))
    print("  GetQuestsCompleted: " .. has(GetQuestsCompleted))
    print("  HasQuestCompletionAPI: " .. has(ns.HasQuestCompletionAPI and ns.HasQuestCompletionAPI()))
    print("  C_QuestLog.IsOnQuest: " .. has(C_QuestLog and C_QuestLog.IsOnQuest))
    print("  C_QuestLog.GetTitleForQuestID: " .. has(C_QuestLog and C_QuestLog.GetTitleForQuestID))
    print("  C_QuestLog.GetQuestDifficultyLevel: " .. has(C_QuestLog and C_QuestLog.GetQuestDifficultyLevel))
    print("  C_TooltipInfo.GetUnit: " .. has(C_TooltipInfo and C_TooltipInfo.GetUnit))
    print("  Enum.TooltipDataLineType.QuestObjective: " .. has(Enum and Enum.TooltipDataLineType and Enum.TooltipDataLineType.QuestObjective))
    print("  C_QuestLog.RequestLoadQuestByID: " .. has(C_QuestLog and C_QuestLog.RequestLoadQuestByID))
    print("  C_TooltipInfo.GetHyperlink: " .. has(C_TooltipInfo and C_TooltipInfo.GetHyperlink))
    print("  C_Map.SetUserWaypoint: " .. has(C_Map and C_Map.SetUserWaypoint))
    print("  C_Map.CanSetUserWaypointOnMap: " .. has(C_Map and C_Map.CanSetUserWaypointOnMap))
    print("  C_SuperTrack.SetSuperTrackedQuestID: " .. has(C_SuperTrack and C_SuperTrack.SetSuperTrackedQuestID))
    print("  C_QuestLog.GetNextWaypoint: " .. has(C_QuestLog and C_QuestLog.GetNextWaypoint))
    print("  C_Map.GetMapRectOnMap: " .. has(C_Map and C_Map.GetMapRectOnMap))
    print("  C_Map.GetMapChildrenInfo: " .. has(C_Map and C_Map.GetMapChildrenInfo))
    print("  WorldMapFrame.AddDataProvider: " .. has(WorldMapFrame and WorldMapFrame.AddDataProvider))
    print("  WorldMapFrame.SetPinPosition: " .. has(WorldMapFrame and WorldMapFrame.SetPinPosition))
    print("  WorldMapFrame.EnumeratePinsByTemplate: " .. has(WorldMapFrame and WorldMapFrame.EnumeratePinsByTemplate))
    print("  MapCanvasDataProviderMixin: " .. has(MapCanvasDataProviderMixin))
    print("  MapCanvasPinMixin: " .. has(MapCanvasPinMixin))
    print("  Settings API: " .. has(Settings and Settings.RegisterAddOnCategory))
    print("  C_CVar.GetCVar: " .. has(C_CVar and C_CVar.GetCVar))
    print("  C_CVar.SetCVar: " .. has(C_CVar and C_CVar.SetCVar))
    local sparkleCVar = ns.SPARKLE_CVAR or "outlineModeShowLootEffectWhenDisabled"
    local sparkleValue
    if C_CVar and type(C_CVar.GetCVar) == "function" then
        local ok, value = pcall(C_CVar.GetCVar, sparkleCVar)
        if ok then
            sparkleValue = value
        end
    end
    print("  " .. sparkleCVar .. ": " .. tostring(sparkleValue or "missing"))
    print("  GetQuestGreenRange: " .. has(GetQuestGreenRange))
    print("  C_DateAndTime.GetCurrentCalendarTime: " .. has(C_DateAndTime and C_DateAndTime.GetCurrentCalendarTime))
    print("  C_DateAndTime.GetTodaysDate: " .. has(C_DateAndTime and C_DateAndTime.GetTodaysDate))
    print("  date: " .. has(date))
    print("  C_GossipInfo.GetAvailableQuests: " .. has(C_GossipInfo and C_GossipInfo.GetAvailableQuests))
    print("  C_GossipInfo.GetActiveQuests: " .. has(C_GossipInfo and C_GossipInfo.GetActiveQuests))
    print("  AcceptQuest: " .. has(AcceptQuest))
    print("  GetQuestReward: " .. has(GetQuestReward))
    print("  C_Texture.GetAtlasInfo: " .. has(C_Texture and C_Texture.GetAtlasInfo))
    local atlas = C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo("QuestNormal")
    print("  QuestNormal atlas: " .. has(atlas))
    local repeatableAtlas = C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo("QuestDaily")
    print("  QuestDaily atlas: " .. has(repeatableAtlas))
    local turninAtlas = C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo("QuestTurnin")
    print("  QuestTurnin atlas: " .. has(turninAtlas))
    if ns.MapPins and ns.MapPins.GetStatus then
        local status = ns.MapPins:GetStatus()
        print("  pin icon: " .. tostring(status.icon or "not painted yet"))
        print("  pin parent: " .. tostring(status.parent or "not painted yet"))
    end
    local mapID = ns.GetViewedMapID and ns.GetViewedMapID()
    print("  viewed mapID: " .. tostring(mapID))
    local _, raceFile, raceID = UnitRace("player")
    local _, classFile, classID = UnitClass("player")
    print(("  player race=%s id=%s class=%s id=%s faction=%s level=%s"):format(
        tostring(raceFile),
        tostring(raceID),
        tostring(classFile),
        tostring(classID),
        tostring(UnitFactionGroup("player")),
        tostring(UnitLevel("player"))
    ))
end

-- Diagnostics for ADDON_ACTION_BLOCKED on the map. issecurevariable(table, key)
-- reports whether a field was last written by tainted code and which addon did
-- it, so this names the tainted value the client is blaming instead of guessing
-- from the blocked stack (which is all Blizzard code).
local TAINT_SCAN_GLOBALS = {
    "WorldMapFrame",
    "QuestObjectiveTracker",
    "ObjectiveTrackerFrame",
    "ProfessionsRecipeTracker",
    "QuestMapFrame",
    "QuestScrollFrame",
    "QuestLogFrame",
    "UIParent",
    "TargetFrame",
    "TargetFrameSpellBar",
    "MapCanvasPinMixin",
    "MapCanvasDataProviderMixin",
    "POIButtonHighlightManager",
    "QuestPOIHighlightManager",
}

local function TaintedBy(value, key)
    local ok, secure, by = pcall(issecurevariable, value, key)
    if not ok or secure then
        return nil
    end
    if by == nil or by == true then
        return "?"
    end
    return tostring(by)
end

function ns.RunTaintScan()
    if type(issecurevariable) ~= "function" then
        Print("Taint scan needs issecurevariable, which this client does not expose.")
        return
    end
    local found = {}
    local seen = {}
    local visited = 0
    local function scan(value, label, depth)
        if visited > 4000 or type(value) ~= "table" or seen[value] then
            return
        end
        seen[value] = true
        local keys = {}
        local ok = pcall(function()
            for key in pairs(value) do
                local kind = type(key)
                if kind == "string" or kind == "number" then
                    keys[#keys + 1] = key
                end
            end
        end)
        if not ok then
            return
        end
        table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
        for i = 1, #keys do
            if visited > 4000 then
                return
            end
            visited = visited + 1
            local key = keys[i]
            local by = TaintedBy(value, key)
            if by then
                found[#found + 1] = label .. "." .. tostring(key) .. " <- " .. by
            elseif depth > 1 then
                local child
                if pcall(function() child = value[key] end) and type(child) == "table" then
                    scan(child, label .. "." .. tostring(key), depth - 1)
                end
            end
        end
    end
    for i = 1, #TAINT_SCAN_GLOBALS do
        local name = TAINT_SCAN_GLOBALS[i]
        local by = TaintedBy(name)
        if by then
            found[#found + 1] = name .. " <- " .. by
        end
        scan(_G[name], name, 3)
    end
    -- The exact fields Blizzard's map refresh and tracker layout read before
    -- their protected calls. These are checked even when the generic walk did
    -- not reach them.
    if ns.TaintWatch and type(ns.TaintWatch.GetWatchedValues) == "function" then
        local values = ns.TaintWatch:GetWatchedValues()
        for i = 1, #values do
            local value = values[i]
            local ok, tbl = pcall(value.get)
            local by = ok and TaintedBy(tbl, value.key) or nil
            if by then
                found[#found + 1] = value.label .. " <- " .. by
            end
        end
    end
    -- Blizzard's map pins are pooled by template; the blob and quest pins carry
    -- the values the map refresh reads before its protected calls.
    if WorldMapFrame and WorldMapFrame.pinPools then
        for template in pairs(WorldMapFrame.pinPools) do
            local ok = pcall(function()
                if WorldMapFrame.EnumeratePinsByTemplate then
                    for pin in WorldMapFrame:EnumeratePinsByTemplate(template) do
                        scan(pin, "pin[" .. tostring(template) .. "]", 2)
                    end
                end
            end)
            if not ok then
                break
            end
        end
    end
    local inCombat = InCombatLockdown and InCombatLockdown() and true or false
    local unique, seenFound = {}, {}
    for i = 1, #found do
        if not seenFound[found[i]] then
            seenFound[found[i]] = true
            unique[#unique + 1] = found[i]
        end
    end
    found = unique
    Print(("Taint scan: %d tainted field(s), map %s, combat %s"):format(
        #found,
        tostring(ns.GetViewedMapID and ns.GetViewedMapID() or "?"),
        tostring(inCombat)))
    local limit = math.min(#found, 12)
    for i = 1, limit do
        print("  " .. found[i])
    end
    if #found > limit then
        print(("  ... %d more (all saved in ForeverQuestPinsDB._taintScan)"):format(#found - limit))
    end
    local report = ""
    if ns.TaintWatch then
        report = ns.TaintWatch:GetReport()
        if report ~= "" then
            print(report)
        end
        if not ns.TaintWatch:IsEnabled() then
            print("  Taint capture is off. Run /fqp taint capture on before reproducing to record the writer's stack and timeline.")
        end
    end
    if ns.db then
        ns.db._taintScan = table.concat(found, "\n")
        ns.db._taintCapture = report
    end
end

function ns.RegisterSlash()
    SLASH_FOREVERQUESTPINS1 = "/fqp"
    SLASH_FOREVERQUESTPINS2 = "/foreverquestpins"
    SlashCmdList.FOREVERQUESTPINS = function(msg)
        ns.SlashCommand(msg)
    end
end

local function CreateOptionCheckbox(parent, optionKey, label, tooltip)
    local box
    local ok, created = pcall(CreateFrame, "CheckButton", nil, parent, "UICheckButtonTemplate")
    if ok then
        box = created
    else
        box = CreateFrame("CheckButton", nil, parent)
    end
    box:SetSize(26, 26)
    local text = box.Text
    if not text then
        text = box:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
        text:SetPoint("LEFT", box, "RIGHT", 4, 1)
        box.Text = text
    end
    text:SetText(label)
    box.optionKey = optionKey
    local applying = false
    box:SetScript("OnClick", function(self)
        if applying then
            return
        end
        -- Do not trust GetChecked here: some templates have not flipped yet.
        local value = not ns.GetOption(optionKey)
        ns.SetOption(optionKey, value)
        applying = true
        self:SetChecked(value)
        applying = false
        if optionKey == "enabled" and not value and ns.MapPins then
            ns.MapPins:Clear()
        end
    end)
    box.ApplySaved = function(self)
        local script = self:GetScript("OnClick")
        self:SetScript("OnClick", nil)
        applying = true
        self:SetChecked(not not ns.GetOption(optionKey))
        if pinCategoryOptions[optionKey] then
            local enabled = ns.GetOption("enabled")
            self:SetEnabled(enabled)
            self.Text:SetAlpha(enabled and 1 or 0.5)
        end
        applying = false
        self:SetScript("OnClick", script)
    end
    box:SetScript("OnShow", function(self)
        self:ApplySaved()
    end)
    if tooltip then
        box:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(label, 1, 0.82, 0)
            GameTooltip:AddLine(tooltip, 1, 1, 1, true)
            GameTooltip:Show()
        end)
        box:SetScript("OnLeave", function()
            GameTooltip:Hide()
        end)
    end
    box:ApplySaved()
    optionChecks[#optionChecks + 1] = box
    return box
end

function ns.SyncSettingsCheckboxes()
    for i = 1, #optionChecks do
        local box = optionChecks[i]
        if box and box.ApplySaved then
            box:ApplySaved()
        end
    end
end

local function DimWithoutAutoAccept(box)
    local applySaved = box.ApplySaved
    box.ApplySaved = function(control)
        applySaved(control)
        local enabled = ns.GetOption("autoAccept") and true or false
        control:SetEnabled(enabled)
        control.Text:SetAlpha(enabled and 1 or 0.5)
    end
    box:ApplySaved()
end

local function NewSettingsPanel(build)
    local panel = CreateFrame("Frame")
    panel:Hide()
    panel:SetScript("OnShow", function(self)
        if not self.built then
            self.built = true
            build(self)
        end
        ns.SyncSettingsCheckboxes()
    end)
    return panel
end

local function CreateTrackerDropdown(parent, optionKey, label, order, labels)
    local caption = parent:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    caption:SetText(label)
    local dropdown = CreateFrame("DropdownButton", nil, parent, "WowStyle1DropdownTemplate")
    dropdown:SetSize(240, 24)
    dropdown.trackerOptionKey = optionKey
    dropdown:SetDefaultText(labels[ns.GetOption(optionKey)] or "")
    dropdown:SetupMenu(function(_, root)
        for i = 1, #order do
            local value = order[i]
            root:CreateRadio(labels[value],
                function() return ns.GetOption(optionKey) == value end,
                function() ns.SetOption(optionKey, value) end,
                value)
        end
    end)
    dropdown.ApplySaved = function(control)
        control:SetDefaultText(labels[ns.GetOption(optionKey)] or "")
        control:GenerateMenu()
    end
    optionChecks[#optionChecks + 1] = dropdown
    return caption, dropdown
end

local function DimWithoutTracker(control, captions)
    local applySaved = control.ApplySaved
    control.ApplySaved = function(self)
        applySaved(self)
        local gamepad = InputUtil
            and type(InputUtil.IsGamepadUIEnabled) == "function"
            and InputUtil.IsGamepadUIEnabled()
        local enabled = ns.GetOption("enhanceQuestTracker") and not gamepad and true or false
        self:SetEnabled(enabled)
        self:SetAlpha(enabled and 1 or 0.5)
        for i = 1, #captions do
            captions[i]:SetAlpha(enabled and 1 or 0.5)
        end
    end
    control:ApplySaved()
end

local function DimInGamepad(control)
    local applySaved = control.ApplySaved
    control.ApplySaved = function(self)
        applySaved(self)
        local gamepad = InputUtil
            and type(InputUtil.IsGamepadUIEnabled) == "function"
            and InputUtil.IsGamepadUIEnabled()
        self:SetEnabled(not gamepad)
        if self.Text then
            self.Text:SetAlpha(gamepad and 0.5 or 1)
        end
    end
    control:ApplySaved()
end

local function BuildGeneralSettings(self)
    local title = self:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 16, -16)
    title:SetText("Forever Quest Pins")
    local help = self:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    help:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
    help:SetWidth(520)
    help:SetJustifyH("LEFT")
    help:SetText(L["Quest starts on your world map. Click a marker to track its location."])

    local pins = CreateOptionCheckbox(
        self,
        "enabled",
        L["Show quest start pins"],
        L["Start markers on the world map for unaccepted quests."]
    )
    pins:SetPoint("TOPLEFT", help, "BOTTOMLEFT", -4, -16)

    local debugBox = CreateOptionCheckbox(
        self,
        "debug",
        L["Debug tooltips"],
        L["Show quest IDs, NPC IDs, map coordinates, and pin-parent diagnostics on hover."]
    )
    debugBox:SetPoint("TOPLEFT", pins, "BOTTOMLEFT", 0, 0)

    local resetHidden = CreateFrame("Button", nil, self, "UIPanelButtonTemplate")
    resetHidden:SetPoint("TOPLEFT", debugBox, "BOTTOMLEFT", 4, -8)
    resetHidden:SetSize(200, 22)
    resetHidden:SetText(L["Reset hidden quest pins"])
    local resetHiddenCaption = self:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    resetHiddenCaption:SetPoint("TOPLEFT", resetHidden, "BOTTOMLEFT", 0, -4)
    resetHiddenCaption:SetWidth(320)
    resetHiddenCaption:SetJustifyH("LEFT")
    resetHidden.ApplySaved = function(control)
        local count = #ns.HiddenQuestIDs()
        resetHiddenCaption:SetText((L["%d hidden on this character. Shift-click a map pin to hide it."]):format(count))
        control:SetEnabled(count > 0)
    end
    resetHidden:SetScript("OnClick", function()
        ns.ResetHiddenQuestPins()
    end)
    resetHidden:SetScript("OnEnter", function(control)
        GameTooltip:SetOwner(control, "ANCHOR_RIGHT")
        GameTooltip:SetText(L["Reset hidden quest pins"], 1, 0.82, 0)
        GameTooltip:AddLine(L["Show every quest pin you hid with Shift-click on this character. Other characters keep their hidden pins."], 1, 1, 1, true)
        GameTooltip:Show()
    end)
    resetHidden:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
    optionChecks[#optionChecks + 1] = resetHidden

    local slash = self:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    slash:SetPoint("TOPLEFT", resetHiddenCaption, "BOTTOMLEFT", 0, -12)
    slash:SetText(L["Type /fqp for commands and troubleshooting."])
end

local function CreateScrollableContent(panel)
    local viewport = CreateFrame("ScrollFrame", nil, panel)
    viewport:SetPoint("TOPLEFT", 0, 0)
    viewport:SetPoint("BOTTOMRIGHT", -8, 12)
    local content = CreateFrame("Frame", nil, viewport)
    content:SetPoint("TOPLEFT", viewport, "TOPLEFT", 0, 0)
    viewport:SetScrollChild(content)

    local scrollbar
    if ScrollUtil and ScrollUtil.InitScrollFrameWithScrollBar then
        scrollbar = CreateFrame("EventFrame", nil, panel, "MinimalScrollBar")
        scrollbar:SetPoint("TOPRIGHT", 0, 0)
        scrollbar:SetPoint("BOTTOMRIGHT", 0, 12)
        ScrollUtil.InitScrollFrameWithScrollBar(viewport, scrollbar)
        viewport:EnableMouseWheel(true)
        viewport:SetScript("OnMouseWheel", function(_, delta)
            scrollbar:ScrollStepInDirection(-delta)
        end)
    end
    return viewport, content, scrollbar
end

local function FitScrollContent(viewport, content, scrollbar)
    local width = viewport:GetWidth() or 0
    if width <= 0 then
        local parent = viewport:GetParent()
        width = parent and parent:GetWidth() or 0
    end
    if width > 0 then
        content:SetWidth(width)
    end

    local top = content:GetTop()
    local height = 0
    if top then
        local bottom = top
        local function include(region)
            local regionBottom = region and region:GetBottom()
            if regionBottom and regionBottom < bottom then
                bottom = regionBottom
            end
        end
        for _, child in ipairs({ content:GetChildren() }) do
            include(child)
        end
        for _, region in ipairs({ content:GetRegions() }) do
            include(region)
        end
        height = top - bottom
    end

    local viewportHeight = viewport:GetHeight() or 0
    local contentHeight = math.max(height + 48, viewportHeight)
    content:SetHeight(contentHeight)
    if viewport.UpdateScrollChildRect then
        viewport:UpdateScrollChildRect()
    end
    if scrollbar then
        scrollbar:SetShown(contentHeight > viewportHeight)
    end
    local offset = viewport:GetVerticalScroll() or 0
    viewport:SetVerticalScroll(math.min(offset, math.max(0, contentHeight - viewportHeight)))
end

local function BuildMapPinsSettings(panel)
    local viewport, self, scrollbar = CreateScrollableContent(panel)
    panel:HookScript("OnSizeChanged", function()
        FitScrollContent(viewport, self, scrollbar)
    end)
    local heading = self:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    heading:SetPoint("TOPLEFT", 16, -16)
    heading:SetText(L["Map pins"])
    local help = self:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    help:SetPoint("TOPLEFT", heading, "BOTTOMLEFT", 0, -8)
    help:SetWidth(520)
    help:SetJustifyH("LEFT")
    help:SetText(L["Start markers on the world map for unaccepted quests."])

    local worldPins = CreateOptionCheckbox(self, "showWorldMapPins",
        L["Show quest pins on world and continent maps"],
        L["When off, quest starts remain visible on zone, city, and dungeon maps."])
    worldPins:SetPoint("TOPLEFT", help, "BOTTOMLEFT", -4, -12)

    local unexplored = CreateOptionCheckbox(self, "showUnexplored",
        L["Show quests in unexplored areas"],
        L["When off, quest start pins in areas you have not discovered are hidden."])
    unexplored:SetPoint("TOPLEFT", worldPins, "BOTTOMLEFT", 0, 0)

    local normal = CreateOptionCheckbox(self, "showNormal", L["Show normal quest start pins"],
        L["Ordinary quest starts without repeatable, seasonal, AQ, class, profession, or dungeon / raid categories."])
    normal:SetPoint("TOPLEFT", unexplored, "BOTTOMLEFT", 0, 0)
    local class = CreateOptionCheckbox(self, "showClass", L["Show class quest pins"],
        L["Class-restricted quest starts, except dungeon / raid quests."])
    class:SetPoint("TOPLEFT", normal, "BOTTOMLEFT", 0, 0)
    local dungeon = CreateOptionCheckbox(self, "showDungeon", L["Show dungeon / raid quest pins"],
        L["Dungeon, raid, and attunement quest starts."])
    dungeon:SetPoint("TOPLEFT", class, "BOTTOMLEFT", 0, 0)

    local pvp = CreateOptionCheckbox(self, "showPvP", L["Show PvP quest pins"],
        L["Player versus player quest starts, such as battleground call to arms."])
    pvp:SetPoint("TOPLEFT", dungeon, "BOTTOMLEFT", 0, 0)

    local profession = CreateOptionCheckbox(self, "showProfession", L["Show profession quest pins"],
        L["Profession-restricted quest starts, except class and dungeon / raid quests."])
    profession:SetPoint("TOPLEFT", pvp, "BOTTOMLEFT", 0, 0)
    local itemStart = CreateOptionCheckbox(self, "showItemStart", L["Show item drop quest pins"],
        L["Quests you start by looting an item, except class, profession, and dungeon / raid quests."])
    itemStart:SetPoint("TOPLEFT", profession, "BOTTOMLEFT", 0, 0)
    local seasonal = CreateOptionCheckbox(
        self,
        "showSeasonal",
        L["Show seasonal / holiday quest pins"],
        L["Event quests appear only while the event is live. Darkmoon Faire stays hidden on Forever."]
    )
    seasonal:SetPoint("TOPLEFT", itemStart, "BOTTOMLEFT", 0, 0)

    local warEffort = CreateOptionCheckbox(
        self,
        "showWarEffort",
        L["Show AQ war effort pins"],
        L["Commodity turn-ins at Orgrimmar / Ironforge, shown after a war effort quest is offered or in your log."]
    )
    warEffort:SetPoint("TOPLEFT", seasonal, "BOTTOMLEFT", 0, 0)

    local warEffortAlways = CreateOptionCheckbox(
        self,
        "showWarEffortAlways",
        L["Always show AQ war effort pins"],
        L["Show AQ war effort pins even before a war effort quest confirms the phase."]
    )
    warEffortAlways:SetPoint("TOPLEFT", warEffort, "BOTTOMLEFT", 0, 0)

    local repeatable = CreateOptionCheckbox(
        self,
        "showRepeatable",
        L["Show repeatable quest pins"],
        L["Blue start markers for repeatable, daily, weekly, and monthly quests."]
    )
    repeatable:SetPoint("TOPLEFT", warEffortAlways, "BOTTOMLEFT", 0, 0)

    local books = CreateOptionCheckbox(
        self,
        "showBooks",
        L["Show collectible book quest pins"],
        L["Library book pickup quests. Off hides their pins, NPC tooltips, nameplate icons, and auto-accept."]
    )
    books:SetPoint("TOPLEFT", repeatable, "BOTTOMLEFT", 0, 0)

    local bookIcon = CreateOptionCheckbox(
        self,
        "showBookIcon",
        L["Show book icon for book quest pins"],
        L["Replaces the yellow marker with a book icon when every quest on the pin is a library book pickup."]
    )
    bookIcon:SetPoint("TOPLEFT", books, "BOTTOMLEFT", 0, 0)

    local spawnClusters = CreateOptionCheckbox(
        self,
        "showSpawnClusters",
        L["Show spawn clusters"],
        L["Group nearby spawn points into one pin. Hovering shows the spawn count and every location on the map. When off, show one pin per quest."]
    )
    spawnClusters:SetPoint("TOPLEFT", bookIcon, "BOTTOMLEFT", 0, 0)

    local highlightNew = CreateOptionCheckbox(
        self,
        "highlightNewQuests",
        L["Show tint for quests new in WoW Forever"],
        L["Yellow start markers for quests that were not in original Classic get the Forever yellow-to-blue gradient."]
    )
    highlightNew:SetPoint("TOPLEFT", spawnClusters, "BOTTOMLEFT", 0, 0)

    local trivial = CreateOptionCheckbox(
        self,
        "showTrivial",
        L["Show low-level quests"],
        L["When off, hides pins for quests too far below your level. Set how far with the slider below."]
    )
    trivial:SetPoint("TOPLEFT", highlightNew, "BOTTOMLEFT", 0, 0)

    local levelFilter = ns.CreateLevelRangeSlider(self, function()
        local lowGap = tonumber(ns.GetOption("trivialLevelGap")) or ns.defaults.trivialLevelGap
        local highGap = tonumber(ns.GetOption("highLevelGap")) or ns.defaults.highLevelGap
        return -lowGap, highGap
    end, function(lowValue, highValue)
        local lowGap = -lowValue
        if lowGap ~= ns.GetOption("trivialLevelGap") then
            ns.SetOption("trivialLevelGap", lowGap)
        end
        if highValue ~= ns.GetOption("highLevelGap") then
            ns.SetOption("highLevelGap", highValue)
        end
    end, {
        min = -TRIVIAL_GAP_MAX,
        max = HIGH_LEVEL_GAP_MAX,
        lowMin = -TRIVIAL_GAP_MAX,
        lowMax = -TRIVIAL_GAP_MIN,
        highMin = HIGH_LEVEL_GAP_MIN,
        highMax = HIGH_LEVEL_GAP_MAX,
        lowLabel = tostring(-TRIVIAL_GAP_MAX),
        highLabel = L["All"],
        zeroLabel = false,
        formatText = function(low, high)
            local lowText = ns.GetOption("showTrivial")
                and L["Show all quests below you"]
                or (L["Hide quests %d+ levels below you"]):format(-low)
            local highText = high == HIGH_LEVEL_GAP_MAX
                and L["Show all quests above you"]
                or (L["Hide quests %d+ levels above you"]):format(high)
            return lowText .. "\n" .. highText
        end,
    })
    levelFilter:SetPoint("TOPLEFT", trivial, "BOTTOMLEFT", 12, -30)
    local applyLevelFilter = levelFilter.ApplySaved
    levelFilter.ApplySaved = function(control)
        applyLevelFilter(control)
        control:SetLowActive(not ns.GetOption("showTrivial"))
    end
    levelFilter:ApplySaved()
    optionChecks[#optionChecks + 1] = levelFilter

    local iconScale = CreateFrame("Slider", nil, self, "OptionsSliderTemplate")
    iconScale:SetPoint("TOPLEFT", levelFilter, "BOTTOMLEFT", -12, -26)
    iconScale:SetSize(240, 16)
    iconScale:SetMinMaxValues(50, 150)
    iconScale:SetValueStep(5)
    if iconScale.Low then iconScale.Low:SetText("50%") end
    if iconScale.High then iconScale.High:SetText("150%") end
    local iconScaleLabel = iconScale:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    iconScaleLabel:SetPoint("BOTTOM", iconScale, "TOP", 0, 4)
    iconScale.ApplySaved = function(control)
        control.syncing = true
        local value = ns.GetOption("iconScale")
        control:SetValue(value)
        iconScaleLabel:SetText((L["Pin size: %d%%"]):format(value))
        control.syncing = false
    end
    iconScale:SetScript("OnValueChanged", function(control, value)
        if control.syncing then return end
        ns.SetOption("iconScale", value)
        control:ApplySaved()
    end)
    optionChecks[#optionChecks + 1] = iconScale

    local bookScale = CreateFrame("Slider", nil, self, "OptionsSliderTemplate")
    bookScale:SetPoint("TOPLEFT", iconScale, "TOPLEFT", 270, 0)
    bookScale:SetSize(220, 16)
    bookScale:SetMinMaxValues(25, 150)
    bookScale:SetValueStep(5)
    if bookScale.Low then bookScale.Low:SetText("25%") end
    if bookScale.High then bookScale.High:SetText("150%") end
    local bookScaleLabel = bookScale:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    bookScaleLabel:SetPoint("BOTTOM", bookScale, "TOP", 0, 4)
    bookScale.ApplySaved = function(control)
        control.syncing = true
        local value = ns.GetOption("bookIconScale")
        control:SetValue(value)
        bookScaleLabel:SetText((L["Book icon size: %d%%"]):format(value))
        control.syncing = false
    end
    bookScale:SetScript("OnValueChanged", function(control, value)
        if control.syncing then return end
        ns.SetOption("bookIconScale", value)
        control:ApplySaved()
    end)
    optionChecks[#optionChecks + 1] = bookScale

    FitScrollContent(viewport, self, scrollbar)
    if C_Timer and C_Timer.After then
        C_Timer.After(0, function()
            FitScrollContent(viewport, self, scrollbar)
        end)
    end
end

local function BuildAutomationSettings(self)
    local heading = self:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    heading:SetPoint("TOPLEFT", 16, -16)
    heading:SetText(L["Quest automation"])
    local help = self:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    help:SetPoint("TOPLEFT", heading, "BOTTOMLEFT", 0, -8)
    help:SetWidth(360)
    help:SetJustifyH("LEFT")
    help:SetText(L["Hold Shift at an NPC to skip automation once."])

    local accept = CreateOptionCheckbox(
        self,
        "autoAccept",
        L["Auto-accept quests"],
        L["Accept quests automatically when you talk to an NPC. Hold Shift to skip."]
    )
    accept:SetPoint("TOPLEFT", help, "BOTTOMLEFT", -4, -8)

    local breadcrumb = CreateOptionCheckbox(
        self,
        "warnSkippedBreadcrumb",
        L["Warn on skipped breadcrumbs"],
        L["Show a dialog when you accept a quest before you complete or pick up its breadcrumb quest."]
    )
    breadcrumb:SetPoint("TOPLEFT", accept, "BOTTOMLEFT", 0, 0)

    local range = CreateOptionCheckbox(self, "autoAcceptRangeEnabled",
        L["Limit auto-accept quest level"], L["Only auto-accept quests within the level range around your level. Unknown quest levels are left for manual acceptance."])
    range:SetPoint("TOPLEFT", breadcrumb, "BOTTOMLEFT", 0, 0)
    DimWithoutAutoAccept(range)

    local levelRange = ns.CreateLevelRangeSlider(self, function()
        return ns.GetAutoAcceptLevelRange()
    end, function(lowValue, highValue)
        ns.SetOption("autoAcceptMinLevelOffset", lowValue)
        ns.SetOption("autoAcceptLevelOffset", highValue)
    end)
    levelRange:SetPoint("TOPLEFT", range, "BOTTOMLEFT", 12, -22)
    local applyRange = levelRange.ApplySaved
    levelRange.ApplySaved = function(control)
        applyRange(control)
        control:SetActive(ns.GetOption("autoAccept") and ns.GetOption("autoAcceptRangeEnabled"))
    end
    levelRange:ApplySaved()
    optionChecks[#optionChecks + 1] = levelRange

    local skipGrey = CreateOptionCheckbox(self, "autoAcceptSkipGrey",
        L["Don't auto-accept grey quests"],
        L["Skip quests the game shows as grey (trivial) for your level. You can still accept them manually."])
    skipGrey:SetPoint("TOPLEFT", levelRange, "BOTTOMLEFT", -12, -16)
    DimWithoutAutoAccept(skipGrey)

    local turnin = CreateOptionCheckbox(
        self,
        "autoTurnIn",
        L["Auto-turn in quests"],
        L["Turn in completed quests automatically. Does not pick when there are multiple rewards. Hold Shift to skip."]
    )
    turnin:SetPoint("TOPLEFT", skipGrey, "BOTTOMLEFT", 0, 0)

    local hideTracker = CreateOptionCheckbox(
        self,
        "hideQuestTrackerInCombat",
        L["Hide quest tracker in combat"],
        L["Makes the default objective tracker transparent while you are in combat and restores its opacity afterward. Keeps your manual collapse setting."]
    )
    hideTracker:SetPoint("TOPLEFT", turnin, "BOTTOMLEFT", 0, 0)
end

local function BuildNavigationSettings(self)
    local heading = self:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    heading:SetPoint("TOPLEFT", 16, -16)
    heading:SetText(L["Navigation"])
    local providerLabel = self:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    providerLabel:SetPoint("TOPLEFT", heading, "BOTTOMLEFT", 0, -12)
    providerLabel:SetText(L["Waypoint provider"])
    local provider = CreateFrame("DropdownButton", nil, self, "WowStyle1DropdownTemplate")
    provider:SetPoint("TOPLEFT", providerLabel, "BOTTOMLEFT", 0, -6)
    provider:SetSize(240, 24)
    provider:SetDefaultText(L["Blizzard Map Pins"])
    provider:SetupMenu(function(_, root)
        local function IsSelected(value) return ns.GetOption("waypointProvider") == value end
        local function SetSelected(value) ns.SetOption("waypointProvider", value) end
        root:CreateRadio(L["Blizzard Map Pins"], IsSelected, SetSelected, "blizzard")
        root:CreateRadio(L["TomTom (optional addon)"], IsSelected, SetSelected, "tomtom")
    end)
    provider.ApplySaved = function(control) control:GenerateMenu() end
    optionChecks[#optionChecks + 1] = provider

    local navigationAvailable = C_CVar
        and type(C_CVar.GetCVar) == "function"
        and C_CVar.GetCVar("showInGameNavigation") ~= nil
    local lastNavigation
    if navigationAvailable then
        local inWorld = CreateOptionCheckbox(
            self,
            "showInGameNavigation",
            L["Show in-world destination marker"],
            L["Show Blizzard's floating destination marker and distance for the tracked quest or map pin. This changes the game's shared navigation setting."]
        )
        inWorld:SetPoint("TOPLEFT", provider, "BOTTOMLEFT", -4, -8)
        lastNavigation = inWorld
    else
        local note = self:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
        note:SetPoint("TOPLEFT", provider, "BOTTOMLEFT", 0, -12)
        note:SetWidth(380)
        note:SetJustifyH("LEFT")
        note:SetText(L["|cff33ff99Forever Quest Pins:|r In-world navigation is unavailable on this client."])
        lastNavigation = note
    end

    local tracking = CreateOptionCheckbox(self, "enablePinTracking", L["Click pins to track quest starts"],
        L["When off, clicks pass through quest start pins to the map. Tooltips remain available, but Shift-click hiding is unavailable. By default, tracking is available on zone maps."])
    tracking:SetPoint("TOPLEFT", lastNavigation, "BOTTOMLEFT", 0, navigationAvailable and 0 or -4)
    local worldTracking = CreateOptionCheckbox(self, "trackOnWorldMaps", L["Track from world and continent maps"],
        L["Allow clicks on quest start pins to track them on world and continent maps. When off, tooltips remain available, but Shift-click hiding is unavailable on those maps."])
    worldTracking:SetPoint("TOPLEFT", tracking, "BOTTOMLEFT", 0, 0)
end

local function BuildTrackerSettings(self)
    local heading = self:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    heading:SetPoint("TOPLEFT", 16, -16)
    heading:SetText(L["Quest tracker"] .. " (BETA)")
    local help = self:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    help:SetPoint("TOPLEFT", heading, "BOTTOMLEFT", 0, -8)
    help:SetWidth(520)
    help:SetJustifyH("LEFT")
    help:SetText(L["Group tracked quests by zone and add sort and filter options to Blizzard's tracker."])

    local gamepadNote = self:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    gamepadNote:SetPoint("TOPLEFT", help, "BOTTOMLEFT", 0, -6)
    gamepadNote:SetWidth(520)
    gamepadNote:SetJustifyH("LEFT")
    gamepadNote:SetText(L["The quest tracker is unavailable in gamepad UI."])

    local enhance = CreateOptionCheckbox(
        self,
        "enhanceQuestTracker",
        L["Enhance quest tracker"] .. " (BETA)",
        L["Group tracked quests by zone and add sort and filter options to Blizzard's tracker."]
    )
    enhance:SetPoint("TOPLEFT", gamepadNote, "BOTTOMLEFT", -4, -10)
    DimInGamepad(enhance)

    local sortCaption, sortDropdown = CreateTrackerDropdown(
        self, "trackerSort", L["Sort quests"], ns.TrackerSortOrder, ns.TrackerSortLabels)
    sortCaption:SetPoint("TOPLEFT", enhance, "BOTTOMLEFT", 4, -6)
    sortDropdown:SetPoint("TOPLEFT", sortCaption, "BOTTOMLEFT", 0, -4)
    local filterCaption, filterDropdown = CreateTrackerDropdown(
        self, "trackerFilter", L["Show quests"], ns.TrackerFilterOrder, ns.TrackerFilterLabels)
    filterCaption:SetPoint("TOPLEFT", sortDropdown, "BOTTOMLEFT", 0, -10)
    filterDropdown:SetPoint("TOPLEFT", filterCaption, "BOTTOMLEFT", 0, -4)
    DimWithoutTracker(sortDropdown, { sortCaption })
    DimWithoutTracker(filterDropdown, { filterCaption })

    local insetSlider = CreateFrame("Slider", nil, self, "OptionsSliderTemplate")
    insetSlider:SetPoint("TOPLEFT", filterDropdown, "BOTTOMLEFT", 8, -24)
    insetSlider:SetSize(240, 16)
    insetSlider:SetMinMaxValues(0, 60)
    insetSlider:SetValueStep(1)
    if insetSlider.Low then insetSlider.Low:SetText("0") end
    if insetSlider.High then insetSlider.High:SetText("60") end
    local insetLabel = self:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    insetLabel:SetPoint("BOTTOM", insetSlider, "TOP", 0, 4)
    insetSlider.ApplySaved = function(control)
        control.syncing = true
        local value = ns.GetOption("trackerBottomInset")
        control:SetValue(value)
        insetLabel:SetText((L["Bottom spacing: %dpx"]):format(value))
        control.syncing = false
    end
    insetSlider:SetScript("OnValueChanged", function(control, value)
        if control.syncing then
            return
        end
        local normalized = math.max(0, math.min(60, math.floor(value + 0.5)))
        if normalized == ns.GetOption("trackerBottomInset") then
            return
        end
        ns.SetOption("trackerBottomInset", normalized)
        control:ApplySaved()
    end)
    optionChecks[#optionChecks + 1] = insetSlider
    DimWithoutTracker(insetSlider, { insetLabel })

    local nearest = CreateOptionCheckbox(
        self,
        "selectNearestQuest",
        L["Select nearest quest"],
        L["Super-track the closest tracked quest and update it as you move."]
    )
    nearest:SetPoint("TOPLEFT", insetSlider, "BOTTOMLEFT", -8, -18)
    DimInGamepad(nearest)
end

local function BuildInterfaceSettings(self)
    local heading = self:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    heading:SetPoint("TOPLEFT", 16, -16)
    heading:SetText(L["Interface"])
    local minimap = CreateOptionCheckbox(
        self,
        "showMinimapButton",
        L["Show minimap button"],
        L["The minimap button opens Quest Finder on left-click and addon settings on right-click."]
    )
    minimap:SetPoint("TOPLEFT", heading, "BOTTOMLEFT", -4, -12)
    local npcTooltips = CreateOptionCheckbox(
        self,
        "showNPCTooltips",
        L["Show quests on NPC tooltips"],
        L["List quests you can accept or turn in from this NPC (accept eligibility matches start pins; turn-ins require an active, complete quest)."]
    )
    npcTooltips:SetPoint("TOPLEFT", minimap, "BOTTOMLEFT", 0, 0)
    local nameplateIcons = CreateOptionCheckbox(
        self,
        "showNameplateIcons",
        L["Show quest icons on nameplates"],
        L["Show a quest start, turn-in, or objective icon beside NPC nameplates."]
    )
    nameplateIcons:SetPoint("TOPLEFT", npcTooltips, "BOTTOMLEFT", 0, 0)
    local sparkles = CreateOptionCheckbox(
        self,
        "sparkleQuestItems",
        L["Show quest item sparkles"],
        L["Keeps the game's quest item sparkle on. The same setting also makes quest givers sparkle. Turning it off requires a full game restart; /reload is not enough."]
    )
    sparkles:SetPoint("TOPLEFT", nameplateIcons, "BOTTOMLEFT", 0, 0)
    local chatLinks = CreateOptionCheckbox(
        self,
        "translateQuestieLinks",
        L["Make Questie chat links clickable"],
        L["Turns Questie's plain-text quest links into the game's own clickable quest links. Does nothing while Questie is loaded."]
    )
    chatLinks:SetPoint("TOPLEFT", sparkles, "BOTTOMLEFT", 0, 0)
end

function ns.TryRegisterSettings()
    if ns.settingsRegistered then
        return true
    end
    if not Settings or not Settings.RegisterCanvasLayoutCategory
        or type(Settings.RegisterCanvasLayoutSubcategory) ~= "function" then
        return false
    end

    local general = NewSettingsPanel(BuildGeneralSettings)
    general.name = "Forever Quest Pins"
    local category = Settings.RegisterCanvasLayoutCategory(general, "Forever Quest Pins")
    if not category then
        return false
    end
    Settings.RegisterAddOnCategory(category)
    ns.settingsCategory = category

    local sections = {
        { L["Map pins"], BuildMapPinsSettings },
        { L["Quest automation"], BuildAutomationSettings },
        { L["Navigation"], BuildNavigationSettings },
        { L["Quest tracker"], BuildTrackerSettings },
        { L["Interface"], BuildInterfaceSettings },
    }
    for i = 1, #sections do
        local panel = NewSettingsPanel(sections[i][2])
        panel.name = sections[i][1]
        Settings.RegisterCanvasLayoutSubcategory(category, panel, sections[i][1])
    end

    ns.settingsRegistered = true
    ns.settingsMode = "canvas"
    return true
end

function ns.OpenSettings()
    ns.TryRegisterSettings()
    local category = ns.settingsCategory
    if category and Settings and type(Settings.OpenToCategory) == "function" then
        local ok = pcall(Settings.OpenToCategory, category:GetID())
        if ok then
            return true
        end
    end
    if type(InterfaceOptionsFrame_OpenToCategory) == "function" then
        local ok = pcall(InterfaceOptionsFrame_OpenToCategory, "Forever Quest Pins")
        if ok then
            return true
        end
    end
    if ns.ShowSetup then
        ns.ShowSetup()
        return true
    end
    return false
end
