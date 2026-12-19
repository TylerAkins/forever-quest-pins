local _, ns = ...
local L = ns.L or setmetatable({}, { __index = function(_, key) return key end })

-- Quest Finder is a Blizzard-dialog-styled window with three views:
-- breadcrumbs, quests available in a zone, and dungeon quests with their
-- required pre-quest chains. Rows with a usable start location set a Blizzard
-- map pin through ns.TrackQuest, so they use the player's configured waypoint
-- provider.

local FRAME_WIDTH = 780
local FRAME_HEIGHT = 580
local MIN_FRAME_WIDTH = 560
local MIN_FRAME_HEIGHT = 420
local SCREEN_MARGIN = 24
local PADDING = 24
local TAB_HEIGHT = 28
local TAB_WIDTH = 150
local ROW_HEIGHT = 52
local HEADER_HEIGHT = 36
local EMPTY_HEADER_HEIGHT = 72
local NOTICE_HEIGHT = 56
local MAX_ALL_ZONE_ROWS = 800
local MAX_VISIBLE_TAGS = 3

local DUNGEON_R, DUNGEON_G, DUNGEON_B = 1.00, 0.32, 0.08
local REPEATABLE_R, REPEATABLE_G, REPEATABLE_B = 0.12, 0.72, 1.00
local PROFESSION_R, PROFESSION_G, PROFESSION_B = 0.90, 0.55, 0.30

local frame
local tabs = {}
local activeTab = 1
local rows = {}
local zoneList
local zoneSelection = "current"
local dungeonSelection
local searchText = ""
local searchRefreshToken = 0
local progressToken = 0
local showAll = { false, false, false }
local expandedDungeons = {}
local pinnedQuestID
local lastViewKey
local entryCache = {}
local focusTargets = {}
local focusIndex = 0
local focusedFrame
local RefreshRows
local ShowTab
local SelectZone
local SelectDungeon
local ScheduleSearchRefresh
local InvalidateEntryCache
local UpdateRowSelection
local DungeonLabel

local mapInfoCache = {}

local function MapInfo(mapID)
    if not mapID or not C_Map or type(C_Map.GetMapInfo) ~= "function" then
        return nil
    end
    local cached = mapInfoCache[mapID]
    if cached then
        return cached
    end
    local ok, info = pcall(C_Map.GetMapInfo, mapID)
    if ok and info then
        mapInfoCache[mapID] = info
        return info
    end
    return nil
end

local function MapName(mapID)
    local info = MapInfo(mapID)
    if info and type(info.name) == "string" and info.name ~= "" then
        return info.name
    end
    return L["Unknown zone"]
end

local function IsDungeonMap(mapID)
    local info = MapInfo(mapID)
    return info ~= nil and info.mapType == 4
end

local function CurrentMapID()
    if C_Map and type(C_Map.GetBestMapForUnit) == "function" then
        local ok, mapID = pcall(C_Map.GetBestMapForUnit, "player")
        if ok then
            return mapID
        end
    end
    return nil
end

local function IsZoneMap(mapID)
    local info = MapInfo(mapID)
    if not info then
        return false
    end
    local mapType = info.mapType
    -- Zone, dungeon, and micro maps have quest pins. World and continent maps
    -- are projections of those zones, so they do not need their own entry.
    return mapType == nil or mapType >= 3
end

local zoneRanges

local function BuildZoneRanges()
    local ranges = {}
    for _, data in pairs(ns.Quests or {}) do
        local level = data.minLevel
        if type(level) == "number" and level > 0 then
            local seen = {}
            local function add(mapID)
                if type(mapID) ~= "number" or seen[mapID] then
                    return
                end
                seen[mapID] = true
                local range = ranges[mapID]
                if not range then
                    ranges[mapID] = { min = level, max = level }
                else
                    if level < range.min then range.min = level end
                    if level > range.max then range.max = level end
                end
            end
            add(data.mapID)
            for _, coord in ipairs(data.coords or {}) do
                add(coord[3])
            end
        end
    end
    return ranges
end

local function ZoneLevelRange(mapID)
    if type(mapID) ~= "number" then
        return nil
    end
    local leatrix = ns.ZoneLevels and ns.ZoneLevels[mapID]
    if leatrix ~= nil then
        if leatrix and leatrix.min and leatrix.max then
            return { min = leatrix.min, max = leatrix.max }
        end
        return nil
    end
    if not zoneRanges then
        zoneRanges = BuildZoneRanges()
    end
    return zoneRanges[mapID]
end

local function FormatRange(range)
    if not range then
        return nil
    end
    if range.min == range.max then
        return tostring(range.min)
    end
    return range.min .. "-" .. range.max
end

local function AddMap(mapID, seen, list)
    if type(mapID) ~= "number" or seen[mapID] or not IsZoneMap(mapID) then
        return
    end
    seen[mapID] = true
    local info = MapInfo(mapID)
    list[#list + 1] = {
        id = mapID,
        name = MapName(mapID),
        mapType = info and info.mapType,
        levelRange = FormatRange(ZoneLevelRange(mapID)),
    }
end

local function BuildZoneList()
    local seen = {}
    local list = {}
    AddMap(CurrentMapID(), seen, list)
    for mapID in pairs(ns.ByMap or {}) do
        AddMap(mapID, seen, list)
    end
    for _, data in pairs(ns.Quests or {}) do
        AddMap(data.mapID, seen, list)
        if data.coords then
            for i = 1, #data.coords do
                AddMap(data.coords[i][3], seen, list)
            end
        end
    end
    local dungeons = ns.DungeonChains and ns.DungeonChains.dungeons or {}
    for _, dungeon in pairs(dungeons) do
        for _, quest in ipairs(dungeon.quests or {}) do
            AddMap(quest.mapID, seen, list)
            for _, step in ipairs(quest.chain or {}) do
                AddMap(step.mapID, seen, list)
            end
        end
    end
    table.sort(list, function(a, b)
        if a.name == b.name then
            return a.id < b.id
        end
        return a.name < b.name
    end)
    return list
end

local function QuestLocations(questID, data)
    local list = {}
    local seen = {}
    local function add(mapID, x, y)
        if type(mapID) ~= "number" or type(x) ~= "number" or type(y) ~= "number" then
            return
        end
        local key = mapID .. ":" .. x .. ":" .. y
        if seen[key] then
            return
        end
        seen[key] = true
        list[#list + 1] = { mapID = mapID, x = x, y = y }
    end
    if data then
        add(data.mapID, data.x, data.y)
        if data.coords then
            for i = 1, #data.coords do
                local coord = data.coords[i]
                add(coord[3], coord[1], coord[2])
            end
        end
    end
    return list
end

local function HasCoordinates(location)
    -- QuestieDB and DungeonChains store coordinates as percentages (0-100).
    return location ~= nil
        and type(location.mapID) == "number"
        and type(location.x) == "number"
        and type(location.y) == "number"
        and location.x >= 0 and location.x <= 100
        and location.y >= 0 and location.y <= 100
end

local function HasAnyCoordinates(locations)
    for i = 1, #(locations or {}) do
        if HasCoordinates(locations[i]) then
            return true
        end
    end
    return false
end

local function LocationExplored(location)
    if not location or ns.GetOption("showUnexplored") then
        return true
    end
    return ns.IsMapPositionExplored(location.mapID, location.x, location.y)
end

-- The finder lists thousands of quests at once. Do not ask the client to load
-- a difficulty record for every one of them; use the database minimum level
-- and the same category and prerequisite filters.
local function IsFinderAvailable(questID, data)
    return ns.IsQuestAvailable(questID, data, { skipLevelRequest = true })
end

local followUpsBySource

local function BuildFollowUps()
    local index = {}
    local function add(source, followUp)
        local list = index[source]
        if not list then
            list = {}
            index[source] = list
        end
        list[#list + 1] = followUp
    end
    for questID, data in pairs(ns.Quests or {}) do
        for _, source in ipairs(data.sourceQuestSingle or {}) do
            add(source, questID)
        end
        for _, source in ipairs(data.sourceQuestGroup or {}) do
            add(source, questID)
        end
    end
    return index
end

local function FollowUpsFor(questID)
    if not followUpsBySource then
        followUpsBySource = BuildFollowUps()
    end
    return followUpsBySource[questID] or {}
end

local function TargetMapIDs(questID)
    local maps = {}
    local seen = {}
    local function add(mapID)
        if type(mapID) ~= "number" or seen[mapID] then
            return
        end
        seen[mapID] = true
        maps[#maps + 1] = mapID
    end
    local function addQuestMaps(id)
        local data = ns.Quests and ns.Quests[id]
        if not data then
            return
        end
        add(data.mapID)
        for _, coord in ipairs(data.coords or {}) do
            add(coord[3])
        end
    end
    local override = ns.BreadcrumbTargets and ns.BreadcrumbTargets[questID]
    if type(override) == "number" then
        add(override)
    elseif type(override) == "table" then
        for i = 1, #override do
            add(override[i])
        end
    end
    local data = ns.Quests and ns.Quests[questID]
    local targetID = data and tonumber(data.breadcrumbForQuestId)
    if targetID and targetID > 0 and targetID ~= questID then
        addQuestMaps(targetID)
    end
    local followUps = FollowUpsFor(questID)
    for i = 1, #followUps do
        addQuestMaps(followUps[i])
    end
    return maps
end

local function TargetZoneNames(questID)
    local maps = TargetMapIDs(questID)
    local names = {}
    local seen = {}
    for i = 1, #maps do
        local name = MapName(maps[i])
        if name and name ~= L["Unknown zone"] and not seen[name] then
            seen[name] = true
            names[#names + 1] = name
        end
    end
    return names
end

local function StartZoneNames(locations)
    local names = {}
    local seen = {}
    for i = 1, #locations do
        local name = MapName(locations[i].mapID)
        if name and name ~= L["Unknown zone"] and not seen[name] then
            seen[name] = true
            names[#names + 1] = name
        end
    end
    return names
end

local function PickLocation(locations, mapID)
    if not locations or #locations == 0 then
        return nil
    end
    if type(mapID) == "number" then
        for i = 1, #locations do
            if locations[i].mapID == mapID then
                return locations[i]
            end
        end
    end
    local current = CurrentMapID()
    if current then
        for i = 1, #locations do
            if locations[i].mapID == current then
                return locations[i]
            end
        end
    end
    return locations[1]
end

local function QuestLevel(questID, data)
    if C_QuestLog and type(C_QuestLog.GetQuestDifficultyLevel) == "function" then
        local ok, level = pcall(C_QuestLog.GetQuestDifficultyLevel, questID)
        if ok and type(level) == "number" and level > 0 then
            return level
        end
    end
    return data and data.minLevel
end

local function ColorText(text, r, g, b)
    return string.format("|cff%02x%02x%02x%s|r",
        math.floor((r or 1) * 255),
        math.floor((g or 1) * 255),
        math.floor((b or 1) * 255),
        tostring(text))
end

local UNAVAILABLE_REASONS = {
    ["prereq-and"] = L["Requires another quest first."],
    ["prereq-count"] = L["Requires another quest first."],
    ["prereq-single"] = L["Requires another quest first."],
    ["low-level"] = L["Requires a higher level."],
    ["faction"] = L["Not available to your faction."],
    ["class"] = L["Not available to your class."],
    ["profession"] = L["Requires a profession."],
    ["trivial"] = L["Too low level for your character."],
    ["high-level"] = L["Above your configured level range."],
    ["category-hidden"] = L["Hidden by the current map filters."],
    ["alt-completed"] = L["Another version of this quest was completed."],
    ["follow-up-completed"] = L["Its follow-up quest is complete or in your quest log."],
    ["follow-up-in-log"] = L["Its follow-up quest is complete or in your quest log."],
    ["user-hidden"] = L["Hidden with Shift-click."],
    ["excluded"] = L["Excluded from quest pins."],
    ["book"] = L["Book quests are hidden."],
    ["repeatable"] = L["Repeatable quest pins are hidden."],
    ["seasonal"] = L["Seasonal quest pins are hidden."],
    ["war-effort"] = L["War effort quest pins are hidden."],
    ["war-effort-unconfirmed"] = L["The war effort phase is not confirmed."],
    ["event-unknown"] = L["The event window is unknown."],
}

local function UnavailableReason(reason)
    return UNAVAILABLE_REASONS[reason] or L["Not available yet."]
end

local function QuestStatus(questID, data, checkAvailable)
    if ns.IsQuestFlaggedCompleted and ns.IsQuestFlaggedCompleted(questID) then
        return L["Complete"], 0.55, 0.55, 0.55
    end
    if ns.IsOnQuest and ns.IsOnQuest(questID) then
        return L["In log"], 0.35, 0.95, 0.45
    end
    if not data and not (ns.Quests and ns.Quests[questID]) then
        return L["Unknown"], 0.65, 0.65, 0.65
    end
    if checkAvailable and data then
        local available, reason = ns.IsQuestAcceptable(questID, data)
        if not available then
            return L["Unavailable"], 0.80, 0.55, 0.55, reason
        end
    end
    return L["Available"], 1, 1, 1
end

local function StatusSortOrder(status)
    if status == L["In log"] then
        return 1
    end
    if status == L["Available"] then
        return 2
    end
    if status == L["Unavailable"] then
        return 3
    end
    if status == L["Complete"] then
        return 4
    end
    return 5
end

local function GroupStatusOrder(status)
    if status == L["Complete"] then
        return 1
    end
    if status == L["In log"] then
        return 2
    end
    if status == L["Available"] then
        return 3
    end
    if status == L["Unavailable"] then
        return 4
    end
    return 5
end

local function GroupQuestStatus(group, includeAll)
    local bestStatus, bestR, bestG, bestB, bestReason, bestOrder
    for i = 1, #group.questIDs do
        local questID = group.questIDs[i]
        local data = ns.Quests and ns.Quests[questID]
        local status, r, g, b, reason = QuestStatus(questID, data, includeAll)
        local order = GroupStatusOrder(status)
        if not bestOrder or order < bestOrder then
            bestStatus, bestR, bestG, bestB, bestReason, bestOrder =
                status, r, g, b, reason, order
        end
    end
    if not bestStatus then
        return QuestStatus(group.questID, group.data, includeAll)
    end
    return bestStatus, bestR, bestG, bestB, bestReason
end

local function QuestTagParts(questID, data)
    local parts = {}
    if ns.IsInstanceQuest and ns.IsInstanceQuest(questID, data) then
        parts[#parts + 1] = { L["Dungeon"], DUNGEON_R, DUNGEON_G, DUNGEON_B }
    end
    if data and data.repeatable then
        parts[#parts + 1] = { L["Repeatable"], REPEATABLE_R, REPEATABLE_G, REPEATABLE_B }
    end
    if data and data.requireSkill then
        parts[#parts + 1] = { L["Profession"], PROFESSION_R, PROFESSION_G, PROFESSION_B }
    end
    if data and data.classes and #data.classes > 0 then
        parts[#parts + 1] = { L["Class"], 0.85, 0.75, 1.00 }
    end
    if ns.IsPvPQuest and ns.IsPvPQuest(questID, data) then
        parts[#parts + 1] = { L["PvP"], 1.00, 0.25, 0.25 }
    end
    if data and data.isBreadcrumb then
        parts[#parts + 1] = { L["Breadcrumb"], 0.95, 0.85, 0.45 }
    end
    if data and (data.isYearly or data.event) then
        parts[#parts + 1] = { L["Seasonal"], 0.55, 0.90, 0.55 }
    end
    if ns.IsBookQuest and ns.IsBookQuest(questID) then
        parts[#parts + 1] = { L["Book"], 0.80, 0.65, 0.45 }
    end
    if data and data.faction and data.faction ~= "Both" then
        parts[#parts + 1] = { data.faction, 0.75, 0.75, 0.75 }
    end
    return parts
end

local function ColorTag(part)
    return string.format("|cff%02x%02x%02x%s|r",
        math.floor(part[2] * 255), math.floor(part[3] * 255), math.floor(part[4] * 255),
        tostring(part[1]))
end

local function TagText(parts)
    local text = {}
    for i = 1, #parts do
        text[#text + 1] = ColorTag(parts[i])
    end
    return table.concat(text, " |cff6b6b6b·|r ")
end

local function VisibleTagText(parts)
    local text = {}
    local limit = math.min(#parts, MAX_VISIBLE_TAGS)
    for i = 1, limit do
        text[#text + 1] = ColorTag(parts[i])
    end
    if #parts > limit then
        text[#text + 1] = string.format("|cff9d9d9d+%d|r", #parts - limit)
    end
    return table.concat(text, " |cff6b6b6b·|r ")
end

local function StatusRailColor(status)
    if status == L["In log"] then
        return 0.35, 0.95, 0.45
    end
    if status == L["Complete"] then
        return 0.55, 0.55, 0.55
    end
    if status == L["Unavailable"] then
        return 0.80, 0.55, 0.55
    end
    if status == L["Unknown"] then
        return 0.65, 0.65, 0.65
    end
    return 1, 0.82, 0
end

local function MetaLine(pieces)
    local text = {}
    for i = 1, #pieces do
        if pieces[i] and pieces[i] ~= "" then
            text[#text + 1] = pieces[i]
        end
    end
    return table.concat(text, "  |cff6b6b6b·|r  ")
end

local function ChainText(questID)
    local chains = ns.DungeonChains
        and ns.DungeonChains.quests
        and ns.DungeonChains.quests[questID]
        and ns.DungeonChains.quests[questID].chains
    if not chains or #chains == 0 then
        return nil
    end
    local parts = {}
    for i = 1, #chains do
        local chain = chains[i]
        local text = string.format(L["Chain #%d of %d"], chain.index, chain.total)
        if chain.dungeon then
            text = text .. " |cff9d9d9d(" .. chain.dungeon .. ")|r"
        end
        parts[#parts + 1] = text
    end
    return table.concat(parts, "  ")
end

local function SetStatus(message, isError)
    if not frame or not frame.status then
        return
    end
    frame.status:SetText(message or "")
    if isError then
        frame.status:SetTextColor(1, 0.35, 0.35)
    else
        frame.status:SetTextColor(0.65, 0.65, 0.65)
    end
end

local function SetPinAt(entry, location)
    local data = {
        mapID = location.mapID,
        x = location.x,
        y = location.y,
        title = entry.title,
    }
    local ok, message = ns.TrackQuest(entry.questID, data, true)
    if ok then
        pinnedQuestID = entry.questID
        UpdateRowSelection()
        SetStatus((L["Map pin set for %s."]):format(entry.title or tostring(entry.questID)))
    else
        SetStatus(message or L["Could not create a map pin for this quest."], true)
    end
end

local function UniqueLocationsByMap(locations)
    local choices = {}
    local seen = {}
    for i = 1, #locations do
        local location = locations[i]
        if not seen[location.mapID] then
            seen[location.mapID] = true
            choices[#choices + 1] = location
        end
    end
    local current = CurrentMapID()
    table.sort(choices, function(a, b)
        if a.mapID == current then
            return true
        end
        if b.mapID == current then
            return false
        end
        return MapName(a.mapID) < MapName(b.mapID)
    end)
    return choices
end

local function SetPin(entry, owner)
    if not entry or not entry.questID or entry.pinEnabled == false then
        return
    end
    local locations = entry.locations
    if not locations or #locations == 0 then
        locations = entry.location and { entry.location } or {}
    end
    if #locations == 0 then
        return
    end
    local choices = UniqueLocationsByMap(locations)
    if #choices > 1 and owner and MenuUtil
        and type(MenuUtil.CreateContextMenu) == "function" then
        local ok = pcall(MenuUtil.CreateContextMenu, owner, function(_, root)
            root:CreateTitle(entry.title or "")
            for i = 1, #choices do
                local location = choices[i]
                root:CreateButton(string.format(L["Set pin: %s"], MapName(location.mapID)), function()
                    SetPinAt(entry, location)
                end)
            end
        end)
        if ok then
            return
        end
    end
    SetPinAt(entry, entry.location or choices[1])
end

local function ScrollBy(delta)
    local scroll = frame and frame.scroll
    if not scroll then
        return
    end
    local range = scroll:GetVerticalScrollRange() or 0
    local value = (scroll:GetVerticalScroll() or 0) - delta * 36
    scroll:SetVerticalScroll(math.max(0, math.min(range, value)))
end

local function ApplyRowState(row, entry)
    local pinned = entry.questID ~= nil and entry.questID == pinnedQuestID
    if pinned then
        row.bg:SetColorTexture(1, 0.82, 0, 0.14)
    else
        row.bg:SetColorTexture(entry.bgR or 0, entry.bgG or 0, entry.bgB or 0, entry.bgA or 0)
    end
    row.selected:SetShown(pinned and entry.kind == "quest")

    if entry.kind == "header" then
        local canCollapse = entry.dungeon and not entry.focused and searchText == ""
        row.status:Show()
        row.status:SetText(canCollapse and (entry.expanded and "v" or ">") or "")
        row.status:SetTextColor(DUNGEON_R, DUNGEON_G, DUNGEON_B)
        row.statusBar:Show()
        row.statusBar:SetColorTexture(DUNGEON_R, DUNGEON_G, DUNGEON_B, 0.9)
        row.divider:Hide()
    elseif entry.kind == "quest" then
        row.status:Hide()
        row.statusBar:Show()
        local r, g, b = StatusRailColor(entry.status)
        row.statusBar:SetColorTexture(r, g, b, 0.9)
        row.divider:Show()
    else
        row.status:Hide()
        row.statusBar:Hide()
        row.divider:Hide()
    end

    if row.pin then
        local showPin = entry.kind == "quest"
        row.pin:SetShown(showPin)
        if showPin then
            local enabled = entry.pinEnabled ~= false
            row.pin:SetEnabled(enabled)
            row.pin:SetAlpha(enabled and 1 or 0.35)
        end
    end

    row.rail:SetShown(entry.rail == true)
end

local function SetRowText(row, entry)
    local indent = entry.indent or 0
    row.title:ClearAllPoints()
    row.meta:ClearAllPoints()
    local emptyHeader = entry.kind == "header" and entry.empty == true
    local wrappedMeta = entry.kind == "quest" or emptyHeader
    row.meta:SetWordWrap(wrappedMeta)
    row.meta:SetHeight(emptyHeader and 30 or (wrappedMeta and 22 or 12))
    row.title:SetText(entry.title or "")
    row.meta:SetText(entry.subtitle or "")

    if entry.kind == "header" then
        row.title:SetFontObject("GameFontNormal")
        row.title:SetWordWrap(entry.empty == true)
        row.title:SetTextColor(entry.r or 1, entry.g or 0.82, entry.b or 0)
        row.status:ClearAllPoints()
        row.status:SetPoint("TOPLEFT", 12, -5)
        row.title:SetPoint("TOPLEFT", entry.dungeon and 30 or 12, -4)
        row.title:SetPoint("TOPRIGHT", -12, -4)
        row.title:SetHeight(entry.empty and 34 or 18)
        row.meta:SetWordWrap(entry.empty == true)
        row.meta:SetPoint("TOPLEFT", row.title, "BOTTOMLEFT", 0, -2)
        row.meta:SetPoint("TOPRIGHT", row.title, "BOTTOMRIGHT", 0, -2)
        row.meta:SetTextColor(0.72, 0.72, 0.72)
    elseif entry.kind == "notice" then
        row.title:SetFontObject("GameFontNormal")
        row.title:SetWordWrap(true)
        row.title:SetTextColor(1, 0.82, 0)
        row.title:SetPoint("TOPLEFT", 12, -6)
        row.title:SetPoint("TOPRIGHT", -12, -6)
        row.title:SetHeight(40)
        row.meta:SetText("")
    elseif entry.kind == "action" then
        row.title:SetFontObject("GameFontNormal")
        row.title:SetWordWrap(false)
        row.title:SetTextColor(0.4, 0.85, 1)
        row.title:SetPoint("LEFT", 12, 0)
        row.title:SetPoint("RIGHT", -12, 0)
        row.title:SetHeight(20)
        row.meta:SetText("")
    else
        row.title:SetFontObject("GameFontNormal")
        row.status:ClearAllPoints()
        row.status:SetPoint("TOPLEFT", 12, -6)
        row.title:SetWordWrap(true)
        if row.title.SetMaxLines then
            pcall(row.title.SetMaxLines, row.title, 2)
        end
        local r, g, b = ns.GetQuestDifficultyRGB(entry.level)
        if entry.dim then
            r, g, b = 0.58, 0.58, 0.58
        end
        row.title:SetTextColor(r or 1, g or 0.82, b or 0)
        row.title:SetPoint("TOPLEFT", 16 + indent, -4)
        row.title:SetPoint("TOPRIGHT", -34, -4)
        row.title:SetHeight(24)
        row.meta:SetPoint("TOPLEFT", row.title, "BOTTOMLEFT", 0, -1)
        row.meta:SetPoint("TOPRIGHT", row.title, "BOTTOMRIGHT", 0, -1)
        row.meta:SetTextColor(0.72, 0.72, 0.72)
        row.rail:ClearAllPoints()
        row.rail:SetPoint("TOPLEFT", 10 + indent, -4)
        row.rail:SetPoint("BOTTOMLEFT", 10 + indent, 4)
        row.rail:SetWidth(1)
    end

    ApplyRowState(row, entry)
end

local function RunEntryAction(entry)
    if entry.action == "clearSearch" then
        if frame and frame.search then
            frame.search:SetText("")
            frame.search:SetFocus()
        end
        searchText = ""
        RefreshRows()
    elseif entry.action == "showAll" then
        showAll[activeTab] = true
        RefreshRows()
    elseif entry.action == "allDungeons" then
        SelectDungeon(nil)
    elseif entry.action == "allZones" then
        SelectZone("all")
    end
end

local function ActivateRow(row, mouseButton)
    local entry = row and row.entry
    if not entry then
        return
    end
    if entry.kind == "header" then
        if entry.dungeon and activeTab == 3 and dungeonSelection == nil
            and searchText == "" then
            expandedDungeons[entry.dungeon] = not expandedDungeons[entry.dungeon]
            RefreshRows()
        end
        return
    end
    if entry.kind == "action" then
        RunEntryAction(entry)
        return
    end
    if entry.kind == "quest" then
        if mouseButton == "RightButton"
            and entry.questID
            and ns.ShowWowheadQuestURL then
            ns.ShowWowheadQuestURL(entry.questID)
            return
        end
        if entry.pinEnabled ~= false then
            SetPin(entry, row)
        end
    end
end

local function CreateRow(index)
    local row = CreateFrame("Button", nil, frame.scrollChild, "BackdropTemplate")
    row.isQuestRow = true
    row:SetHeight(ROW_HEIGHT)
    row:SetPoint("LEFT", 0, 0)
    row:SetPoint("RIGHT", 0, 0)
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    row:EnableMouse(true)
    row:EnableMouseWheel(true)
    row:SetBackdrop({ edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
    row:SetBackdropBorderColor(1, 0.82, 0, 0)

    row.bg = row:CreateTexture(nil, "BACKGROUND")
    row.bg:SetAllPoints()
    row.bg:SetColorTexture(0, 0, 0, 0)

    row.selected = row:CreateTexture(nil, "ARTWORK")
    row.selected:SetPoint("TOPLEFT", 0, 0)
    row.selected:SetPoint("BOTTOMLEFT", 0, 0)
    row.selected:SetWidth(4)
    row.selected:SetColorTexture(1, 0.82, 0, 0.9)
    row.selected:Hide()

    row.statusBar = row:CreateTexture(nil, "ARTWORK")
    row.statusBar:SetPoint("TOPLEFT", 4, 0)
    row.statusBar:SetPoint("BOTTOMLEFT", 4, 0)
    row.statusBar:SetWidth(3)
    row.statusBar:Hide()

    row.status = row:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    row.status:SetPoint("TOPLEFT", 12, -5)
    row.status:SetWidth(16)
    row.status:SetJustifyH("CENTER")

    row.divider = row:CreateTexture(nil, "BACKGROUND")
    row.divider:SetPoint("BOTTOMLEFT", 0, 0)
    row.divider:SetPoint("BOTTOMRIGHT", 0, 0)
    row.divider:SetHeight(1)
    row.divider:SetColorTexture(1, 1, 1, 0.05)
    row.divider:Hide()

    row.rail = row:CreateTexture(nil, "ARTWORK")
    row.rail:SetColorTexture(0.8, 0.61, 0.3, 0.35)
    row.rail:Hide()

    row.title = row:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    row.title:SetJustifyH("LEFT")
    row.title:SetWordWrap(true)

    row.meta = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    row.meta:SetJustifyH("LEFT")
    row.meta:SetWordWrap(false)

    row.pin = CreateFrame("Button", nil, row, "BackdropTemplate")
    row.pin:SetSize(24, 24)
    row.pin:SetPoint("RIGHT", -4, 0)
    row.pin:EnableMouse(true)
    row.pin:RegisterForClicks("LeftButtonUp")
    row.pin:SetBackdrop({
        edgeFile = "Interface\\Buttons\\WHITE8X8",
        edgeSize = 1,
    })
    row.pin:SetBackdropBorderColor(1, 0.82, 0, 0)
    row.pin.icon = row.pin:CreateTexture(nil, "ARTWORK")
    row.pin.icon:SetSize(16, 16)
    row.pin.icon:SetPoint("CENTER", 0, 0)
    row.pin.icon:SetTexture("Interface\\Icons\\INV_Misc_Map_01")
    row.pin.icon:SetDesaturated(true)
    row.pin.icon:SetVertexColor(0.92, 0.84, 0.66)
    row.pin:SetScript("OnEnter", function(self)
        local parent = self:GetParent()
        local entry = parent and parent.entry
        local enabled = self:IsEnabled()
        if enabled then
            self:SetBackdropBorderColor(1, 0.82, 0, 0.7)
            self.icon:SetVertexColor(1, 0.88, 0.55)
        end
        if GameTooltip then
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            if enabled then
                GameTooltip:SetText(L["Pin"], 1, 0.82, 0)
                GameTooltip:AddLine(L["Click to set a Blizzard map pin."], 1, 1, 1, true)
            elseif entry then
                GameTooltip:SetText(entry.title or L["Pin"], 1, 0.82, 0)
                if entry.tooltip then
                    GameTooltip:AddLine(entry.tooltip, 1, 1, 1, true)
                end
            end
            GameTooltip:Show()
        end
    end)
    row.pin:SetScript("OnLeave", function(self)
        self:SetBackdropBorderColor(1, 0.82, 0, 0)
        self.icon:SetVertexColor(0.92, 0.84, 0.66)
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)
    row.pin:SetScript("OnClick", function(self)
        local parent = self:GetParent()
        if parent and parent.entry then
            SetPin(parent.entry, parent)
        end
    end)
    row.pin:Hide()

    row.hover = row:CreateTexture(nil, "HIGHLIGHT")
    row.hover:SetAllPoints()
    row.hover:SetColorTexture(1, 1, 1, 0.06)

    row:SetScript("OnClick", function(self, mouseButton)
        ActivateRow(self, mouseButton)
    end)
    row:SetScript("OnMouseWheel", function(_, delta)
        ScrollBy(delta)
    end)
    row:SetScript("OnEnter", function(self)
        local entry = self.entry
        if not entry or not GameTooltip then
            return
        end
        if entry.kind == "action" then
            return
        end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(entry.title or "", 1, 0.82, 0)
        if entry.subtitle and entry.subtitle ~= "" then
            GameTooltip:AddLine(entry.subtitle, 1, 1, 1, true)
        end
        if entry.tagText then
            GameTooltip:AddLine(entry.tagText, 1, 1, 1, true)
        end
        if entry.tooltip then
            GameTooltip:AddLine(entry.tooltip, 1, 1, 1, true)
        end
        if entry.kind == "header" then
            if entry.dungeon and activeTab == 3 and dungeonSelection == nil
                and searchText == "" then
                GameTooltip:AddLine(entry.expanded
                    and L["Click to collapse this dungeon."]
                    or L["Click to expand this dungeon."], 0.8, 0.8, 0.8)
            end
        elseif entry.insideDungeon then
            -- The reason is already in entry.tooltip.
        elseif entry.multiLocation then
            GameTooltip:AddLine(L["Click to choose a start zone."], 0.8, 0.8, 0.8)
        elseif entry.pinEnabled ~= false and entry.location then
            GameTooltip:AddLine(L["Click to set a Blizzard map pin."], 0.8, 0.8, 0.8)
        elseif entry.kind == "quest" then
            GameTooltip:AddLine(L["No map location is available for this quest."], 0.8, 0.6, 0.6, true)
        end
        if entry.kind == "quest" and entry.questID and ns.ShowWowheadQuestURL then
            GameTooltip:AddLine(L["Right-click to open the Wowhead URL."], 0.8, 0.8, 0.8)
        end
        GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)

    rows[index] = row
    return row
end

UpdateRowSelection = function()
    for i = 1, #rows do
        local row = rows[i]
        if row:IsShown() and row.entry then
            SetRowText(row, row.entry)
        end
    end
end

local function HideRowsFrom(count)
    for i = count + 1, #rows do
        rows[i]:Hide()
    end
end

local function AddEntry(entries, entry)
    entries[#entries + 1] = entry
end

local function ZoneNamesForMaps(maps)
    local names = {}
    local seen = {}
    for i = 1, #maps do
        local name = MapName(maps[i])
        if name and name ~= L["Unknown zone"] and not seen[name] then
            seen[name] = true
            names[#names + 1] = name
        end
    end
    return names
end

local function BreadcrumbEntries(mapID, includeAll)
    local groups = {}
    for questID, data in pairs(ns.Quests or {}) do
        if data.isBreadcrumb and ns.PlayerMatches(data, nil) then
            local include = includeAll
            if not includeAll then
                local altActive = false
                for _, altID in ipairs(data.altQuests or {}) do
                    if altID ~= questID and ns.IsOnQuest(altID) then
                        altActive = true
                        break
                    end
                end
                include = not ns.IsQuestFlaggedCompleted(questID)
                    and not ns.IsOnQuest(questID)
                    and not (ns.IsQuestHidden and ns.IsQuestHidden(questID))
                    and not altActive
                    and IsFinderAvailable(questID, data)
            end
            if include then
                local locations = QuestLocations(questID, data)
                local startLocations = {}
                for i = 1, #locations do
                    if includeAll or LocationExplored(locations[i]) then
                        startLocations[#startLocations + 1] = locations[i]
                    end
                end
                local targetMaps = TargetMapIDs(questID)
                local matchesStart, matchesTarget
                if mapID == nil then
                    matchesStart = #startLocations > 0
                    matchesTarget = #targetMaps > 0
                else
                    for i = 1, #startLocations do
                        if startLocations[i].mapID == mapID then
                            matchesStart = true
                            break
                        end
                    end
                    for i = 1, #targetMaps do
                        if targetMaps[i] == mapID then
                            matchesTarget = true
                            break
                        end
                    end
                end
                if matchesStart or matchesTarget then
                    local sortedTargets = {}
                    for i = 1, #targetMaps do
                        sortedTargets[i] = targetMaps[i]
                    end
                    table.sort(sortedTargets)
                    local targetKey = table.concat(sortedTargets, ",")
                    local title = data.title or ns.GetQuestTitle(questID) or tostring(questID)
                    local key = title .. "|" .. targetKey
                    local group = groups[key]
                    if not group then
                        group = {
                            title = title,
                            questID = questID,
                            questIDs = {},
                            level = QuestLevel(questID, data),
                            data = data,
                            startLocations = {},
                            startSeen = {},
                            targetMaps = {},
                            targetSeen = {},
                        }
                        groups[key] = group
                    end
                    group.questIDs[#group.questIDs + 1] = questID
                    if not group.level then
                        group.level = QuestLevel(questID, data)
                    end
                    for i = 1, #startLocations do
                        local location = startLocations[i]
                        local locationKey = location.mapID .. ":" .. location.x .. ":" .. location.y
                        if not group.startSeen[locationKey] then
                            group.startSeen[locationKey] = true
                            group.startLocations[#group.startLocations + 1] = location
                        end
                    end
                    for i = 1, #targetMaps do
                        local target = targetMaps[i]
                        if not group.targetSeen[target] then
                            group.targetSeen[target] = true
                            group.targetMaps[#group.targetMaps + 1] = target
                        end
                    end
                end
            end
        end
    end

    local entries = {}
    for _, group in pairs(groups) do
        local location = PickLocation(group.startLocations, mapID)
        local insideDungeon = false
        for i = 1, #group.startLocations do
            if IsDungeonMap(group.startLocations[i].mapID) then
                insideDungeon = true
                break
            end
        end
        local parts = QuestTagParts(group.questID, group.data)
        local visibleParts = {}
        for i = 1, #parts do
            if parts[i][1] ~= L["Breadcrumb"] then
                visibleParts[#visibleParts + 1] = parts[i]
            end
        end
        parts = visibleParts
        local status, statusR, statusG, statusB, statusReason = GroupQuestStatus(
            group, includeAll)
        local startNames = StartZoneNames(group.startLocations)
        local startText = #startNames > 0 and table.concat(startNames, ", ") or L["No start map"]
        local targetNames = ZoneNamesForMaps(group.targetMaps)
        local visibleTargets = {}
        local startNameSet = {}
        for i = 1, #startNames do
            startNameSet[startNames[i]] = true
        end
        for i = 1, #targetNames do
            if not startNameSet[targetNames[i]] then
                visibleTargets[#visibleTargets + 1] = targetNames[i]
            end
        end
        local pieces = {}
        if group.level then
            pieces[#pieces + 1] = "[" .. group.level .. "]"
        end
        pieces[#pieces + 1] = ColorText(status, statusR, statusG, statusB)
        pieces[#pieces + 1] = "|cff9d9d9d" .. startText .. "|r"
        if #group.startLocations > 1 then
            pieces[#pieces + 1] = "|cff9d9d9d(" .. (#group.startLocations) .. " "
                .. L["locations"] .. ")|r"
        end
        if #parts > 0 then
            pieces[#pieces + 1] = VisibleTagText(parts)
        end
        if #visibleTargets > 0 then
            pieces[#pieces + 1] = "|cff9d9d9d"
                .. string.format(L["Leads to %s"], table.concat(visibleTargets, ", ")) .. "|r"
        end
        if insideDungeon then
            pieces[#pieces + 1] = "|cff9d9d9d" .. L["In dungeon"] .. "|r"
        end
        local tooltipParts = {}
        local chain = ChainText(group.questID)
        if chain then
            tooltipParts[#tooltipParts + 1] = chain
        end
        if #targetNames > 0 then
            tooltipParts[#tooltipParts + 1] = string.format(L["Leads to %s."],
                table.concat(targetNames, ", "))
        end
        if statusReason then
            tooltipParts[#tooltipParts + 1] = UnavailableReason(statusReason)
        end
        if insideDungeon then
            tooltipParts[#tooltipParts + 1] =
                L["This quest starts inside the dungeon, so a map pin is not available."]
        end
        entries[#entries + 1] = {
            kind = "quest",
            questID = group.questID,
            questIDs = group.questIDs,
            title = group.title,
            subtitle = MetaLine(pieces),
            level = group.level,
            location = location,
            locations = group.startLocations,
            multiLocation = #UniqueLocationsByMap(group.startLocations) > 1,
            insideDungeon = insideDungeon,
            pinEnabled = not insideDungeon and HasAnyCoordinates(group.startLocations),
            status = status,
            statusR = statusR,
            statusG = statusG,
            statusB = statusB,
            dim = status == L["Complete"],
            tagText = #parts > MAX_VISIBLE_TAGS and TagText(parts) or nil,
            tooltip = #tooltipParts > 0 and table.concat(tooltipParts, "\n") or nil,
        }
    end
    table.sort(entries, function(a, b)
        if a.title == b.title then
            return a.questID < b.questID
        end
        return a.title < b.title
    end)
    return entries
end
local function AvailableEntries(mapID)
    local entries = {}
    for questID, data in pairs(ns.Quests or {}) do
        if IsFinderAvailable(questID, data) then
            local locations = QuestLocations(questID, data)
            local usable = {}
            for i = 1, #locations do
                local location = locations[i]
                if (mapID == nil or location.mapID == mapID) and LocationExplored(location) then
                    usable[#usable + 1] = location
                end
            end
            if #usable > 0 then
                local location = PickLocation(usable, mapID)
                local insideDungeon = IsDungeonMap(location.mapID)
                local level = QuestLevel(questID, data)
                local parts = QuestTagParts(questID, data)
                local status, statusR, statusG, statusB = QuestStatus(questID, data, false)
                local pieces = {}
                if level then
                    pieces[#pieces + 1] = "[" .. level .. "]"
                end
                pieces[#pieces + 1] = ColorText(status, statusR, statusG, statusB)
                if mapID == nil or location.mapID ~= mapID then
                    pieces[#pieces + 1] = "|cff9d9d9d" .. MapName(location.mapID) .. "|r"
                end
                if #parts > 0 then
                    pieces[#pieces + 1] = VisibleTagText(parts)
                end
                local chain = ChainText(questID)
                if chain then
                    pieces[#pieces + 1] = chain
                end
                if insideDungeon then
                    pieces[#pieces + 1] = "|cff9d9d9d" .. L["In dungeon"] .. "|r"
                end
                AddEntry(entries, {
                    kind = "quest",
                    questID = questID,
                    title = data.title or ns.GetQuestTitle(questID) or tostring(questID),
                    subtitle = MetaLine(pieces),
                    level = level,
                    location = location,
                    locations = usable,
                    multiLocation = #UniqueLocationsByMap(usable) > 1,
                    insideDungeon = insideDungeon,
                    pinEnabled = not insideDungeon and HasAnyCoordinates(usable),
                    status = status,
                    statusR = statusR,
                    statusG = statusG,
                    statusB = statusB,
                    dim = status == L["Complete"],
                    tagText = #parts > MAX_VISIBLE_TAGS and TagText(parts) or nil,
                    tooltip = insideDungeon
                        and L["This quest starts inside the dungeon, so a map pin is not available."]
                        or nil,
                })
            end
        end
    end
    entries.totalCount = #entries
    table.sort(entries, function(a, b)
        local aLevel = a.level or 999
        local bLevel = b.level or 999
        if aLevel ~= bLevel then
            return aLevel < bLevel
        end
        if a.title == b.title then
            return a.questID < b.questID
        end
        return a.title < b.title
    end)
    return entries
end

local function IsDungeonQuestAvailable(questID, data, quest)
    if data then
        return ns.IsQuestAcceptable(questID, data)
    end
    if ns.IsQuestFlaggedCompleted and ns.IsQuestFlaggedCompleted(questID) then
        return false
    end
    if ns.IsOnQuest and ns.IsOnQuest(questID) then
        return false
    end
    return true
end

-- The full dungeon view keeps quests that are locked behind progression, but
-- opposite-faction, wrong-race, and wrong-class steps are never relevant.
local function DungeonNamesForQuest(questID)
    local info = ns.DungeonChains
        and ns.DungeonChains.quests
        and ns.DungeonChains.quests[questID]
    return info and info.dungeons
end

local function StartsInsideDungeon(questID, location)
    if location and IsDungeonMap(location.mapID) then
        return true
    end
    if location then
        return false
    end
    local dungeons = DungeonNamesForQuest(questID)
    return dungeons ~= nil and #dungeons > 0
end

local zoneQuestIndex

local function BuildZoneQuestIndex()
    local index = {}
    for questID, data in pairs(ns.Quests or {}) do
        local include = not data.repeatable
            and not data.isMonthly
            and not data.isYearly
            and not data.event
            and not data.requireSkill
        if include and ns.PlayerMatches(data, nil) then
            local seen = {}
            local function addMap(mapID)
                if type(mapID) ~= "number" or seen[mapID] then
                    return
                end
                seen[mapID] = true
                local list = index[mapID]
                if not list then
                    list = {}
                    index[mapID] = list
                end
                list[#list + 1] = questID
            end
            if type(data.zone) == "number" and data.zone > 0 then
                -- Questie's assigned quest zone is authoritative for Loremaster
                -- counting, even when the quest has no start coordinates.
                addMap(data.zone)
            else
                addMap(data.mapID)
                for _, coord in ipairs(data.coords or {}) do
                    addMap(coord[3])
                end
            end
        end
    end
    return index
end

local function ZoneQuestProgress(mapID)
    if type(mapID) ~= "number" then
        return nil
    end
    if not zoneQuestIndex then
        zoneQuestIndex = BuildZoneQuestIndex()
    end
    local questIDs = zoneQuestIndex[mapID]
    if not questIDs or #questIDs == 0 then
        return nil
    end
    local completed = 0
    for i = 1, #questIDs do
        if ns.IsQuestFlaggedCompleted(questIDs[i]) then
            completed = completed + 1
        end
    end
    return { completed = completed, total = #questIDs }
end

local function ZoneProgress(mapID)
    return ZoneQuestProgress(mapID)
end

local function ZoneQuestIDs(mapID)
    if type(mapID) ~= "number" then
        return {}
    end
    if not zoneQuestIndex then
        zoneQuestIndex = BuildZoneQuestIndex()
    end
    return zoneQuestIndex[mapID] or {}
end

local function ZoneQuestEntries(mapID)
    local entries = {}
    local questIDs = ZoneQuestIDs(mapID)
    for i = 1, #questIDs do
        local questID = questIDs[i]
        local data = ns.Quests and ns.Quests[questID]
        if data then
            local locations = QuestLocations(questID, data)
            if #locations == 0 and data.mapID then
                locations[1] = { mapID = data.mapID, x = data.x, y = data.y }
            end
            local location = PickLocation(locations, mapID)
            local insideDungeon = location and IsDungeonMap(location.mapID) or false
            local status, statusR, statusG, statusB, statusReason = QuestStatus(questID, data, true)
            local level = QuestLevel(questID, data)
            local parts = QuestTagParts(questID, data)
            local pieces = {}
            if level then
                pieces[#pieces + 1] = "[" .. level .. "]"
            end
            pieces[#pieces + 1] = ColorText(status, statusR, statusG, statusB)
            if not location then
                pieces[#pieces + 1] = "|cff9d9d9d" .. L["No start map"] .. "|r"
            elseif location.mapID ~= mapID then
                pieces[#pieces + 1] = "|cff9d9d9d" .. MapName(location.mapID) .. "|r"
            end
            if #parts > 0 then
                pieces[#pieces + 1] = VisibleTagText(parts)
            end
            if insideDungeon then
                pieces[#pieces + 1] = "|cff9d9d9d" .. L["In dungeon"] .. "|r"
            end
            local tooltip = statusReason and UnavailableReason(statusReason)
                or (insideDungeon
                    and L["This quest starts inside the dungeon, so a map pin is not available."])
                or (not location and L["No map location is available for this quest."])
                or L["Click to set a Blizzard map pin."]
            AddEntry(entries, {
                kind = "quest",
                questID = questID,
                title = data.title or ns.GetQuestTitle(questID) or tostring(questID),
                subtitle = MetaLine(pieces),
                level = level,
                location = location,
                locations = locations,
                multiLocation = #UniqueLocationsByMap(locations) > 1,
                insideDungeon = insideDungeon,
                pinEnabled = not insideDungeon and HasCoordinates(location),
                status = status,
                statusR = statusR,
                statusG = statusG,
                statusB = statusB,
                dim = status == L["Complete"],
                tagText = #parts > MAX_VISIBLE_TAGS and TagText(parts) or nil,
                statusOrder = StatusSortOrder(status),
                tooltip = tooltip,
            })
        end
    end
    table.sort(entries, function(a, b)
        if a.statusOrder ~= b.statusOrder then
            return a.statusOrder < b.statusOrder
        end
        local aLevel = a.level or 999
        local bLevel = b.level or 999
        if aLevel ~= bLevel then
            return aLevel < bLevel
        end
        if a.title == b.title then
            return a.questID < b.questID
        end
        return a.title < b.title
    end)
    return entries
end

local function AddDungeonQuestRows(entries, dungeon, quest, includeChains, includeUnavailable, includeCompleted)
    local questID = quest.id
    local data = ns.Quests and ns.Quests[questID]
    if not ns.PlayerMatches(data, quest.faction) then
        return
    end
    if not includeUnavailable and not IsDungeonQuestAvailable(questID, data, quest) then
        return
    end
    if includeUnavailable and not includeCompleted and ns.IsQuestFlaggedCompleted(questID) then
        return
    end
    local visibleChain = {}
    for _, step in ipairs(quest.chain or {}) do
        local stepData = ns.Quests and ns.Quests[step.id]
        if ns.PlayerMatches(stepData, step.faction or quest.faction)
            and (includeCompleted or not ns.IsQuestFlaggedCompleted(step.id)) then
            visibleChain[#visibleChain + 1] = { step = step, data = stepData }
        end
    end
    local total = #visibleChain + 1

    if includeChains then
        for index, item in ipairs(visibleChain) do
            local step = item.step
            local stepData = item.data
            local stepID = step.id
            local stepLocations = QuestLocations(stepID, stepData)
            if #stepLocations == 0 and step.mapID then
                stepLocations[1] = { mapID = step.mapID, x = step.x, y = step.y }
            end
            local stepLocation = PickLocation(stepLocations, CurrentMapID())
            local stepInsideDungeon = step.startsInDungeon
                or (stepLocation and IsDungeonMap(stepLocation.mapID))
                or (not stepLocation and step.needsDungeon)
            local stepLevel = step.level or QuestLevel(stepID, stepData)
            local stepStatus, stepR, stepG, stepB, stepReason =
                QuestStatus(stepID, stepData, true)
            local pieces = {
                string.format(L["Step %d of %d"], index, total),
                ColorText(stepStatus, stepR, stepG, stepB),
            }
            if stepLevel then
                pieces[#pieces + 1] = "[" .. stepLevel .. "]"
            end
            if stepLocation then
                pieces[#pieces + 1] = "|cff9d9d9d" .. MapName(stepLocation.mapID) .. "|r"
            end
            if stepInsideDungeon then
                pieces[#pieces + 1] = "|cff9d9d9d" .. L["In dungeon"] .. "|r"
            end
            local stepTooltip = stepInsideDungeon
                and L["This quest starts inside the dungeon, so a map pin is not available."]
                or (stepReason and UnavailableReason(stepReason))
                or string.format(L["Required pre-quest %d of %d for %s."], index, total, quest.name or "")
            AddEntry(entries, {
                kind = "quest",
                questID = stepID,
                title = step.name or tostring(stepID),
                subtitle = MetaLine(pieces),
                level = stepLevel,
                location = stepLocation,
                insideDungeon = stepInsideDungeon,
                pinEnabled = not stepInsideDungeon and HasCoordinates(stepLocation),
                status = stepStatus,
                statusR = stepR,
                statusG = stepG,
                statusB = stepB,
                dim = stepStatus == L["Complete"],
                indent = 44,
                rail = true,
                chainStep = index,
                chainTotal = total,
                tooltip = stepTooltip,
            })
        end
    end

    local locations = QuestLocations(questID, data)
    if #locations == 0 and quest.mapID then
        locations[1] = { mapID = quest.mapID, x = quest.x, y = quest.y }
    end
    local location = PickLocation(locations, CurrentMapID())
    local insideDungeon = StartsInsideDungeon(questID, location)
    local level = quest.level or QuestLevel(questID, data)
    local status, statusR, statusG, statusB, statusReason = QuestStatus(questID, data, includeUnavailable)
    local pieces = {}
    if level then
        pieces[#pieces + 1] = "[" .. level .. "]"
    end
    pieces[#pieces + 1] = ColorText(status, statusR, statusG, statusB)
    if location then
        pieces[#pieces + 1] = "|cff9d9d9d" .. MapName(location.mapID) .. "|r"
    end
    if quest.faction and quest.faction ~= "Both" then
        pieces[#pieces + 1] = "|cff9d9d9d" .. quest.faction .. "|r"
    end
    if #visibleChain > 0 then
        local preQuests = #visibleChain == 1 and L["1 pre-quest"]
            or string.format(L["%d pre-quests"], #visibleChain)
        pieces[#pieces + 1] = "|cff9d9d9d" .. preQuests .. "|r"
    end
    if insideDungeon then
        pieces[#pieces + 1] = "|cff9d9d9d" .. L["In dungeon"] .. "|r"
    end
    local tooltip = insideDungeon
        and L["This quest starts inside the dungeon, so a map pin is not available."]
        or (statusReason and UnavailableReason(statusReason))
        or (#visibleChain > 0
            and string.format(L["Dungeon chain step %d of %d."], total, total)
            or L["Dungeon quest."])
    AddEntry(entries, {
        kind = "quest",
        questID = questID,
        title = quest.name or tostring(questID),
        subtitle = MetaLine(pieces),
        level = level,
        location = location,
        insideDungeon = insideDungeon,
        pinEnabled = not insideDungeon and HasCoordinates(location),
        status = status,
        statusR = statusR,
        statusG = statusG,
        statusB = statusB,
        dim = status == L["Complete"],
        indent = 24,
        chainStep = total,
        chainTotal = total,
        tooltip = tooltip,
    })
end
local function CountsAsAvailable(questID, data, quest)
    if not data and not (ns.Quests and ns.Quests[questID]) then
        return false
    end
    return IsDungeonQuestAvailable(questID, data, quest)
end

local function DungeonQuestCounts(dungeon, includeUnavailable, includeCompleted, includeChains)
    local available, total = 0, 0
    for _, quest in ipairs(dungeon.quests or {}) do
        local data = ns.Quests and ns.Quests[quest.id]
        if ns.PlayerMatches(data, quest.faction)
            and (includeCompleted or not ns.IsQuestFlaggedCompleted(quest.id)) then
            local acceptable = IsDungeonQuestAvailable(quest.id, data, quest)
            if includeUnavailable or acceptable then
                total = total + 1
                if CountsAsAvailable(quest.id, data, quest) then
                    available = available + 1
                end
                if includeChains then
                    for _, step in ipairs(quest.chain or {}) do
                        local stepData = ns.Quests and ns.Quests[step.id]
                        if ns.PlayerMatches(stepData, step.faction or quest.faction)
                            and (includeCompleted or not ns.IsQuestFlaggedCompleted(step.id)) then
                            total = total + 1
                            if CountsAsAvailable(step.id, stepData, step) then
                                available = available + 1
                            end
                        end
                    end
                end
            end
        end
    end
    return available, total
end

local function DungeonCountSubtitle(levelText, availableCount, totalCount)
    local subtitle
    if availableCount ~= totalCount then
        subtitle = availableCount .. " " .. L["available"]
            .. "  |cff6b6b6b·|r  "
            .. totalCount .. " " .. (totalCount == 1 and L["quest"] or L["quests"])
    else
        subtitle = totalCount .. " " .. (totalCount == 1 and L["quest"] or L["quests"])
    end
    if levelText then
        subtitle = string.format(L["Level %s"], levelText) .. "  |cff6b6b6b·|r  " .. subtitle
    end
    return subtitle
end

local function DungeonHeader(dungeonName, dungeon, availableCount, totalCount, expanded, focused)
    return {
        kind = "header",
        dungeon = dungeonName,
        title = dungeonName,
        subtitle = DungeonCountSubtitle(dungeon.level, availableCount, totalCount),
        expanded = expanded,
        focused = focused,
        count = totalCount,
        levelText = dungeon.level,
        r = 0.95, g = 0.95, b = 0.92,
        bgR = 0.14, bgG = 0.10, bgB = 0.06, bgA = 0.25,
    }
end

local function AllDungeonEntries(includeAll, expanded)
    expanded = expanded or expandedDungeons
    local entries = {}
    local dungeons = ns.DungeonChains and ns.DungeonChains.dungeons or {}
    local order = ns.DungeonChains and ns.DungeonChains.order or {}
    for i = 1, #order do
        local name = order[i]
        local dungeon = dungeons[name]
        if dungeon then
            local available, total = DungeonQuestCounts(dungeon, includeAll, includeAll, true)
            if total > 0 then
                local isExpanded = expanded[name] and true or false
                AddEntry(entries, DungeonHeader(name, dungeon, available, total, isExpanded, false))
                if isExpanded then
                    for _, quest in ipairs(dungeon.quests or {}) do
                        AddDungeonQuestRows(entries, dungeon, quest, true, includeAll, includeAll)
                    end
                end
            end
        end
    end
    return entries
end

local function DungeonQuestEntries(dungeonName, includeAll)
    local dungeon = ns.DungeonChains
        and ns.DungeonChains.dungeons
        and ns.DungeonChains.dungeons[dungeonName]
    if not dungeon then
        return {}
    end
    local entries = {}
    local available, total = DungeonQuestCounts(dungeon, true, includeAll, true)
    AddEntry(entries, DungeonHeader(dungeonName, dungeon, available, total, true, true))
    for _, quest in ipairs(dungeon.quests or {}) do
        AddDungeonQuestRows(entries, dungeon, quest, true, true, includeAll)
    end
    return entries
end
local function CurrentZoneID()
    if zoneSelection == "all" then
        return nil
    end
    if type(zoneSelection) == "number" then
        return zoneSelection
    end
    return CurrentMapID()
end

local function ZoneSelectionKey(selection, currentMapID)
    if selection == "all" then
        return "all"
    end
    if type(selection) == "number" then
        return tostring(selection)
    end
    return "current:" .. tostring(currentMapID)
end

local function ZoneKey()
    return ZoneSelectionKey(zoneSelection, CurrentZoneID())
end

local function ViewKeyFor(tab, zoneKey, dungeon, allValue)
    return table.concat({
        tostring(tab),
        tostring(zoneKey),
        tostring(dungeon),
        tostring(allValue and true or false),
    }, "|")
end

local function ViewKey()
    return ViewKeyFor(activeTab, ZoneKey(), dungeonSelection, showAll[activeTab])
end

local function ExpandedKey()
    local names = {}
    for name in pairs(expandedDungeons) do
        if expandedDungeons[name] then
            names[#names + 1] = name
        end
    end
    table.sort(names)
    return table.concat(names, ",")
end

local function ShouldResetScroll(previousKey, currentKey)
    return previousKey ~= currentKey
end

local function ApplyScrollState(scroll, previousKey, currentKey)
    if not scroll then
        return
    end
    if ShouldResetScroll(previousKey, currentKey) then
        scroll:SetVerticalScroll(0)
        return
    end
    local range = scroll:GetVerticalScrollRange() or 0
    local value = scroll:GetVerticalScroll() or 0
    if value > range then
        scroll:SetVerticalScroll(range)
    end
end

InvalidateEntryCache = function()
    entryCache = {}
end

local function BuildEntries(searchActive)
    local key = ViewKey() .. "|" .. (searchActive and "search" or ExpandedKey())
    local cached = entryCache[key]
    if cached then
        return cached
    end
    local entries
    if activeTab == 1 then
        entries = BreadcrumbEntries(CurrentZoneID(), showAll[1])
    elseif activeTab == 2 then
        local mapID = CurrentZoneID()
        if showAll[2] and mapID then
            entries = ZoneQuestEntries(mapID)
        else
            entries = AvailableEntries(mapID)
        end
    elseif dungeonSelection and dungeonSelection ~= "all" then
        entries = DungeonQuestEntries(dungeonSelection, showAll[3])
    else
        local expanded = expandedDungeons
        if searchActive then
            expanded = {}
            for _, name in ipairs((ns.DungeonChains and ns.DungeonChains.order) or {}) do
                expanded[name] = true
            end
        end
        entries = AllDungeonEntries(showAll[3], expanded)
    end
    entryCache[key] = entries
    return entries
end

local function UpdateCount(entries)
    local quests = 0
    local groupQuests = 0
    for i = 1, #entries do
        local entry = entries[i]
        if entry.kind == "quest" then
            quests = quests + 1
        elseif entry.kind == "header" and entry.count then
            groupQuests = groupQuests + entry.count
        end
    end
    if activeTab == 3 and searchText == "" and groupQuests > 0 then
        quests = groupQuests
    elseif quests == 0 then
        quests = groupQuests
    end
    if frame and frame.count then
        local showCount = not (activeTab == 2 and CurrentZoneID() ~= nil)
        frame.count:SetText(showCount
            and (quests .. " " .. (quests == 1 and L["quest"] or L["quests"]))
            or "")
        frame.count:SetShown(showCount)
    end
end

local function EmptyEntries(query)
    local zone = CurrentZoneID()
    local zoneName = zone and MapName(zone) or nil
    local title
    local subtitle
    local actionLabel
    local action

    if query and query ~= "" then
        title = string.format(L["No matches for %s."], '"' .. query .. '"')
        subtitle = L["Clear the search to see the current list again."]
        actionLabel = L["Clear search"]
        action = "clearSearch"
    elseif activeTab == 1 then
        local all = BreadcrumbEntries(zone, true)
        if #all > 0 and not showAll[1] then
            title = zone and L["The current filters hide this zone's breadcrumbs."]
                or L["No breadcrumbs match these filters."]
            subtitle = L["Show all breadcrumbs to include completed and in-log breadcrumbs."]
            actionLabel = L["Show all breadcrumbs"]
            action = "showAll"
        else
            title = zoneName and string.format(L["No breadcrumbs lead to %s."], zoneName)
                or L["No breadcrumbs match these filters."]
            subtitle = L["Choose another zone."]
            if zone then
                actionLabel = L["All zones"]
                action = "allZones"
            end
        end
    elseif activeTab == 2 then
        local progress = zone and ZoneProgress(zone)
        if zone and not showAll[2] and progress and progress.total and progress.total > 0 then
            title = string.format(L["No available quests in %s."], zoneName)
            subtitle = L["Turn on Show low-level quests, or use Show all zone quests, to see every quest assigned to this zone."]
            actionLabel = L["Show all zone quests"]
            action = "showAll"
        else
            title = zoneName and string.format(L["No available quests in %s."], zoneName)
                or L["No available quests match these filters."]
            subtitle = L["Choose another zone."]
            if zone then
                actionLabel = L["All zones"]
                action = "allZones"
            end
        end
    else
        if dungeonSelection and dungeonSelection ~= "all" then
            local dungeon = ns.DungeonChains
                and ns.DungeonChains.dungeons
                and ns.DungeonChains.dungeons[dungeonSelection]
            local allRows = dungeon and select(2, DungeonQuestCounts(dungeon, true, true, true)) or 0
            if not showAll[3] and allRows > 0 then
                title = L["No dungeon quests match these filters."]
                subtitle = L["Turn on Show all dungeon quests."]
                actionLabel = L["Show all dungeon quests"]
                action = "showAll"
            else
                title = L["No dungeon quests are available for your character."]
                subtitle = L["Choose another dungeon."]
                actionLabel = L["All dungeons"]
                action = "allDungeons"
            end
        elseif not showAll[3] then
            title = L["No dungeon quests match these filters."]
            subtitle = L["Turn on Show all dungeon quests."]
            actionLabel = L["Show all dungeon quests"]
            action = "showAll"
        else
            title = L["No dungeon quests match these filters."]
            subtitle = L["Choose another dungeon."]
        end
    end

    local result = {
        {
            kind = "header",
            title = title,
            subtitle = subtitle,
            empty = true,
            r = 0.7, g = 0.7, b = 0.7,
        },
    }
    if actionLabel then
        result[#result + 1] = {
            kind = "action",
            title = actionLabel,
            action = action,
            bgR = 0.06, bgG = 0.05, bgB = 0.04, bgA = 0.8,
        }
    end
    return result
end

local function LimitAllZoneEntries(entries, limit)
    limit = limit or MAX_ALL_ZONE_ROWS
    local total = entries.totalCount or #entries
    if total <= limit then
        return entries
    end
    local limited = {
        {
            kind = "notice",
            title = string.format(
                L["Showing first %d of %d quests. Choose a zone or narrow the search."],
                limit, total),
            tooltip = L["The all-zones list is capped. Choose a zone or search to find quests beyond the first results."],
        },
    }
    local count = math.min(limit, #entries)
    for i = 1, count do
        limited[#limited + 1] = entries[i]
    end
    limited.totalCount = total
    return limited
end

local function ApplyAllZoneLimit(entries, tab, mapID)
    if tab == 2 and mapID == nil then
        return LimitAllZoneEntries(entries)
    end
    return entries
end

local function FilterEntries(entries, query)
    if not query or query == "" then
        return entries
    end
    local needle = query:lower()
    local result = {}
    local header
    local headerMatch = false
    local group = {}
    local matched = {}
    local function flush()
        if header then
            local visible = headerMatch and group or matched
            if headerMatch or #matched > 0 then
                local output = header
                if header.count ~= nil then
                    local available = 0
                    for i = 1, #visible do
                        if visible[i].status == L["Available"] then
                            available = available + 1
                        end
                    end
                    output = {}
                    for key, value in pairs(header) do
                        output[key] = value
                    end
                    output.count = #visible
                    output.subtitle = DungeonCountSubtitle(header.levelText, available, #visible)
                end
                result[#result + 1] = output
                for i = 1, #visible do
                    result[#result + 1] = visible[i]
                end
            end
        else
            for i = 1, #matched do
                result[#result + 1] = matched[i]
            end
        end
        header = nil
        headerMatch = false
        group = {}
        matched = {}
    end
    for i = 1, #entries do
        local entry = entries[i]
        if entry.kind == "header" then
            flush()
            header = entry
            headerMatch = entry.title
                and entry.title:lower():find(needle, 1, true) ~= nil
        elseif entry.kind ~= "notice" and entry.kind ~= "action" then
            local text = ((entry.title or "") .. " "
                .. (entry.subtitle or "") .. " "
                .. (entry.tagText or "") .. " "
                .. (entry.tooltip or "")):lower()
            group[#group + 1] = entry
            if text:find(needle, 1, true) then
                matched[#matched + 1] = entry
            end
        end
    end
    flush()
    result.totalCount = #result
    return result
end

local function UpdateContext(entries, unfilteredEntries)
    if not frame or not frame.contextLabel then
        return
    end
    local focusedDungeon = activeTab == 3 and dungeonSelection ~= nil
        and dungeonSelection ~= "all"
    frame.contextLabel:ClearAllPoints()
    if focusedDungeon then
        frame.contextLabel:SetPoint("TOPLEFT", frame.backButton, "TOPRIGHT", 8, -4)
    else
        frame.contextLabel:SetPoint("TOPLEFT", PADDING, -100)
    end
    frame.contextLabel:SetPoint("TOPRIGHT", frame.count, "TOPLEFT", -12, -6)
    frame.backButton:SetShown(focusedDungeon)

    local zone = CurrentZoneID()
    local text
    if activeTab == 2 and zone then
        local range = FormatRange(ZoneLevelRange(zone))
        text = MapName(zone) .. (range and (" (" .. range .. ")") or "")
        local progress = ZoneProgress(zone)
        if progress and progress.total and progress.total > 0 then
            local available = 0
            local source = unfilteredEntries or entries
            for i = 1, #source do
                if source[i].kind == "quest" and source[i].status == L["Available"] then
                    available = available + 1
                end
            end
            text = text .. "  |cff6b6b6b·|r  "
                .. string.format(L["%d available of %d in zone"], available, progress.total)
        end
    elseif activeTab == 3 then
        text = dungeonSelection and dungeonSelection ~= "all"
            and DungeonLabel(dungeonSelection) or L["All dungeons"]
    else
        text = zone and MapName(zone) or L["All zones"]
        local range = zone and FormatRange(ZoneLevelRange(zone))
        if range then
            text = text .. " (" .. range .. ")"
        end
    end
    frame.contextLabel:SetText(text)

    local bar = frame.progressBar
    if not bar then
        return
    end
    if activeTab ~= 2 or not zone then
        bar:Hide()
        return
    end
    local progress = ZoneProgress(zone)
    if not progress or not progress.total or progress.total <= 0 then
        bar:Hide()
        return
    end
    bar:SetMinMaxValues(0, progress.total)
    bar:SetValue(progress.completed)
    local percent = math.floor((progress.completed / progress.total) * 100 + 0.5)
    bar.label:SetText(string.format("%s %d / %d (%d%%)",
        L["Loremaster"], progress.completed, progress.total, percent))
    bar.tooltip = string.format(
        L["Loremaster progress for %s. %d of %d quests completed. Counts quests assigned to the zone that match your faction, race, and class. Repeatable, monthly, seasonal, and profession quests are excluded."],
        MapName(zone), progress.completed, progress.total)
    bar:Show()
end

local SHOW_ALL_TOOLTIPS = {
    L["Lists all breadcrumbs for the zone, including completed and in-log breadcrumbs."],
    L["Lists every Loremaster quest assigned to the zone, including quests in your log, chain-locked quests, and quests that start in other zones."],
    L["Lists every dungeon quest, including completed and unavailable quests."],
}

local function UpdateShowAllControl()
    local control = frame and frame.showAll
    if not control then
        return
    end
    control.Text:SetText(L["Show all"])
    control:SetShown(true)
    local enabled = activeTab ~= 2 or CurrentZoneID() ~= nil
    control:SetChecked(enabled and (showAll[activeTab] and true or false) or false)
    control:SetEnabled(enabled)
    control.Text:SetAlpha(enabled and 1 or 0.5)
    control.tooltip = SHOW_ALL_TOOLTIPS[activeTab]
end

local function HasRows(entries)
    for i = 1, #entries do
        local entry = entries[i]
        if entry.kind ~= "header" or entry.count == nil or entry.count ~= 0 then
            return true
        end
    end
    return false
end

local function EnsureFocusHighlight(target)
    if not target.focusHighlight then
        local highlight = target:CreateTexture(nil, "OVERLAY")
        highlight:SetAllPoints()
        highlight:SetColorTexture(1, 0.82, 0, 0.12)
        target.focusHighlight = highlight
    end
    return target.focusHighlight
end

local function ClearFocusHighlight()
    if not focusedFrame then
        return
    end
    if focusedFrame.focusHighlight then
        focusedFrame.focusHighlight:Hide()
    end
    if focusedFrame.isQuestRow then
        focusedFrame:SetBackdropBorderColor(1, 0.82, 0, 0)
    end
    if focusedFrame == (frame and frame.search) and focusedFrame.ClearFocus then
        pcall(focusedFrame.ClearFocus, focusedFrame)
    end
end

local function ScrollRowIntoView(row)
    local scroll = frame and frame.scroll
    if not scroll or not row then
        return
    end
    local range = scroll:GetVerticalScrollRange() or 0
    if range <= 0 then
        return
    end
    local top = scroll:GetTop()
    local bottom = scroll:GetBottom()
    local rowTop = row:GetTop()
    local rowBottom = row:GetBottom()
    if not top or not bottom or not rowTop or not rowBottom then
        return
    end
    local value = scroll:GetVerticalScroll() or 0
    if rowTop > top then
        scroll:SetVerticalScroll(math.max(0, math.min(range, value - (rowTop - top))))
    elseif rowBottom < bottom then
        scroll:SetVerticalScroll(math.max(0, math.min(range, value + (bottom - rowBottom))))
    end
end

local function SetFocusIndex(index)
    ClearFocusHighlight()
    if #focusTargets == 0 then
        focusIndex = 0
        focusedFrame = nil
        return
    end
    if index < 1 then
        index = #focusTargets
    elseif index > #focusTargets then
        index = 1
    end
    focusIndex = index
    local target = focusTargets[index]
    focusedFrame = target.frame
    EnsureFocusHighlight(focusedFrame):Show()
    if target.kind == "row" then
        focusedFrame:SetBackdropBorderColor(1, 0.82, 0, 0.9)
        ScrollRowIntoView(focusedFrame)
    elseif target.kind == "search" and focusedFrame.SetFocus then
        pcall(focusedFrame.SetFocus, focusedFrame)
    end
end

local function RowFocusPositions()
    local positions = {}
    for i = 1, #focusTargets do
        if focusTargets[i].kind == "row" then
            positions[#positions + 1] = i
        end
    end
    return positions
end

local function MoveRowFocus(delta)
    local positions = RowFocusPositions()
    if #positions == 0 then
        return
    end
    local current
    for i = 1, #positions do
        if positions[i] == focusIndex then
            current = i
            break
        end
    end
    if not current then
        SetFocusIndex(delta > 0 and positions[1] or positions[#positions])
        return
    end
    local nextPosition = current + delta
    if nextPosition < 1 then
        nextPosition = 1
    elseif nextPosition > #positions then
        nextPosition = #positions
    end
    SetFocusIndex(positions[nextPosition])
end

local function FocusRowEdge(first)
    local positions = RowFocusPositions()
    if #positions == 0 then
        return
    end
    SetFocusIndex(first and positions[1] or positions[#positions])
end

local function CycleFocus(delta)
    if #focusTargets == 0 then
        return
    end
    if focusIndex == 0 then
        SetFocusIndex(delta > 0 and 1 or #focusTargets)
        return
    end
    SetFocusIndex(focusIndex + delta)
end

local function ActivateFocused()
    local target = focusTargets[focusIndex]
    if not target then
        return
    end
    if target.kind == "row" then
        ActivateRow(target.frame, "LeftButton")
    elseif target.kind == "tab" then
        ShowTab(target.tabIndex)
    elseif target.kind == "search" then
        if target.frame.SetFocus then
            pcall(target.frame.SetFocus, target.frame)
        end
    elseif target.kind == "toggle" then
        local button = target.frame
        if button.SetChecked and button.GetChecked then
            button:SetChecked(not button:GetChecked())
        end
        local onClick = button.GetScript and button:GetScript("OnClick")
        if onClick then
            pcall(onClick, button)
        end
    elseif target.kind == "dropdown" then
        if target.frame.OpenMenu then
            pcall(target.frame.OpenMenu, target.frame)
        elseif target.frame.Click then
            pcall(target.frame.Click, target.frame)
        end
    elseif target.kind == "button" then
        if target.frame.Click then
            pcall(target.frame.Click, target.frame)
        end
    end
end

local function HandleKey(key)
    if not frame or not frame:IsShown() then
        return false
    end
    local search = frame.search
    if search and search.HasFocus and search:HasFocus() then
        if key == "ESCAPE" then
            pcall(search.ClearFocus, search)
            return true
        elseif key == "TAB" then
            pcall(search.ClearFocus, search)
            CycleFocus((IsShiftKeyDown and IsShiftKeyDown()) and -1 or 1)
            return true
        end
        return false
    end
    if key == "TAB" then
        CycleFocus((IsShiftKeyDown and IsShiftKeyDown()) and -1 or 1)
    elseif key == "DOWN" then
        MoveRowFocus(1)
    elseif key == "UP" then
        MoveRowFocus(-1)
    elseif key == "HOME" then
        FocusRowEdge(true)
    elseif key == "END" then
        FocusRowEdge(false)
    elseif key == "PAGEDOWN" or key == "NEXT" then
        MoveRowFocus(5)
    elseif key == "PAGEUP" or key == "PRIOR" then
        MoveRowFocus(-5)
    elseif key == "ENTER" or key == "RETURN" then
        ActivateFocused()
    elseif key == "ESCAPE" then
        frame:Hide()
    else
        return false
    end
    return true
end

local function RebuildFocusTargets()
    local previous = focusTargets[focusIndex] and focusTargets[focusIndex].frame
    focusTargets = {}
    for i = 1, #tabs do
        focusTargets[#focusTargets + 1] = { frame = tabs[i], kind = "tab", tabIndex = i }
    end
    if frame.zoneControl and frame.zoneControl:IsShown() and frame.zoneDropdown then
        focusTargets[#focusTargets + 1] = { frame = frame.zoneDropdown, kind = "dropdown" }
    end
    if frame.dungeonControl and frame.dungeonControl:IsShown() and frame.dungeonDropdown then
        focusTargets[#focusTargets + 1] = { frame = frame.dungeonDropdown, kind = "dropdown" }
    end
    if frame.search then
        focusTargets[#focusTargets + 1] = { frame = frame.search, kind = "search" }
    end
    if frame.showAll and frame.showAll:IsShown() and frame.showAll:IsEnabled() then
        focusTargets[#focusTargets + 1] = { frame = frame.showAll, kind = "toggle" }
    end
    if frame.backButton and frame.backButton:IsShown() then
        focusTargets[#focusTargets + 1] = { frame = frame.backButton, kind = "button" }
    end
    for i = 1, #rows do
        if rows[i]:IsShown() and rows[i].entry and rows[i].entry.kind ~= "notice" then
            focusTargets[#focusTargets + 1] = { frame = rows[i], kind = "row" }
        end
    end
    if previous then
        for i = 1, #focusTargets do
            if focusTargets[i].frame == previous then
                focusIndex = i
                return
            end
        end
    end
    focusIndex = math.min(focusIndex, #focusTargets)
    if focusIndex > 0 then
        SetFocusIndex(focusIndex)
    else
        ClearFocusHighlight()
        focusedFrame = nil
    end
end

local function RenderRows()
    if not frame then
        return
    end
    local builtEntries = BuildEntries(searchText ~= "")
    local entries = FilterEntries(builtEntries, searchText)
    entries = ApplyAllZoneLimit(entries, activeTab, CurrentZoneID())
    if not HasRows(entries) then
        entries = EmptyEntries(searchText)
    end
    local y = 0
    for i = 1, #entries do
        local entry = entries[i]
        local row = rows[i] or CreateRow(i)
        row.entry = entry
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", 0, -y)
        row:SetPoint("TOPRIGHT", 0, -y)
        if entry.kind == "header" then
            local height = entry.empty and EMPTY_HEADER_HEIGHT or HEADER_HEIGHT
            row:SetHeight(height)
            y = y + height + 4
        elseif entry.kind == "notice" then
            row:SetHeight(NOTICE_HEIGHT)
            y = y + NOTICE_HEIGHT + 4
        else
            row:SetHeight(ROW_HEIGHT)
            y = y + ROW_HEIGHT + 2
        end
        SetRowText(row, entry)
        row:Show()
    end
    HideRowsFrom(#entries)
    frame.scrollChild:SetHeight(math.max(y, 1))
    local key = ViewKey()
    ApplyScrollState(frame.scroll, lastViewKey, key)
    lastViewKey = key
    UpdateCount(entries)
    UpdateContext(entries, builtEntries)

    if frame.zoneControl then
        frame.zoneControl:SetShown(activeTab ~= 3)
    end
    if frame.dungeonControl then
        frame.dungeonControl:SetShown(activeTab == 3)
    end
    if frame.backButton then
        frame.backButton:SetShown(activeTab == 3 and dungeonSelection ~= nil
            and dungeonSelection ~= "all")
    end
    UpdateShowAllControl()
    RebuildFocusTargets()
end

RefreshRows = function()
    local ok, err = pcall(RenderRows)
    if not ok then
        SetStatus(L["Quest Finder error: "] .. tostring(err), true)
        if ns.GetOption("debug") then
            print("|cffffd100Forever Quest Pins:|r Quest Finder: " .. tostring(err))
        end
    end
end

ScheduleSearchRefresh = function()
    searchRefreshToken = searchRefreshToken + 1
    local token = searchRefreshToken
    if C_Timer and type(C_Timer.After) == "function" then
        C_Timer.After(0.12, function()
            if token == searchRefreshToken and frame and frame:IsShown() then
                RefreshRows()
            end
        end)
    elseif frame and frame:IsShown() then
        RefreshRows()
    end
end

local function ZoneLabel(mapID)
    local name = MapName(mapID)
    local range = FormatRange(ZoneLevelRange(mapID))
    if range then
        return name .. " (" .. range .. ")"
    end
    return name
end

DungeonLabel = function(name)
    local dungeon = ns.DungeonChains
        and ns.DungeonChains.dungeons
        and ns.DungeonChains.dungeons[name]
    if dungeon and dungeon.level then
        return name .. " (" .. dungeon.level .. ")"
    end
    return name
end

local function UpdateZoneText()
    local dropdown = frame and frame.zoneDropdown
    if not dropdown then
        return
    end
    if type(zoneSelection) == "number" then
        dropdown:SetDefaultText(ZoneLabel(zoneSelection))
    elseif zoneSelection == "all" then
        dropdown:SetDefaultText(L["All zones"])
    else
        local current = CurrentMapID()
        if current then
            dropdown:SetDefaultText(L["Current zone"] .. ": " .. ZoneLabel(current))
        else
            dropdown:SetDefaultText(L["Current zone"])
        end
    end
    dropdown:GenerateMenu()
end

local function UpdateDungeonText()
    local dropdown = frame and frame.dungeonDropdown
    if not dropdown then
        return
    end
    dropdown:SetDefaultText(dungeonSelection and dungeonSelection ~= "all"
        and DungeonLabel(dungeonSelection) or L["All dungeons"])
    dropdown:GenerateMenu()
end

SelectZone = function(value)
    zoneSelection = value
    UpdateZoneText()
    RefreshRows()
end

SelectDungeon = function(value)
    dungeonSelection = value
    UpdateDungeonText()
    RefreshRows()
end
local function CreateDropdown(parent, width, buildMenu)
    local dropdown = CreateFrame("DropdownButton", nil, parent, "WowStyle1DropdownTemplate")
    dropdown:SetSize(width, 26)
    dropdown:SetupMenu(function(_, root)
        buildMenu(root)
    end)
    return dropdown
end

ShowTab = function(index)
    activeTab = index
    for i = 1, #tabs do
        local tab = tabs[i]
        local selected = i == index
        if PanelTemplates_SelectTab and PanelTemplates_DeselectTab then
            pcall(selected and PanelTemplates_SelectTab or PanelTemplates_DeselectTab, tab)
        else
            if tab.SetButtonState then
                pcall(tab.SetButtonState, tab, selected and "PUSHED" or "NORMAL", true)
            end
            local text = tab:GetFontString()
            if text then
                if selected then
                    text:SetTextColor(1, 0.82, 0)
                else
                    text:SetTextColor(0.9, 0.9, 0.9)
                end
            end
        end
    end
    if frame and frame.tabUnderline then
        local tab = tabs[index]
        if tab then
            frame.tabUnderline:ClearAllPoints()
            frame.tabUnderline:SetPoint("TOPLEFT", tab, "BOTTOMLEFT", 0, -2)
            frame.tabUnderline:SetPoint("TOPRIGHT", tab, "BOTTOMRIGHT", 0, -2)
            frame.tabUnderline:SetHeight(2)
            frame.tabUnderline:Show()
        else
            frame.tabUnderline:Hide()
        end
    end
    RefreshRows()
end

local function SavedPosition()
    local db = ns.db
    if type(db) ~= "table" then
        return 0, 0
    end
    return tonumber(db.questFinderX) or 0, tonumber(db.questFinderY) or 0
end

local function SavePosition(panel)
    local centerX, centerY = panel:GetCenter()
    local uiX, uiY = UIParent:GetCenter()
    local scale = UIParent:GetEffectiveScale() or 1
    if not centerX or not centerY or not uiX or not uiY then
        return
    end
    local x = math.floor(((centerX - uiX) / scale) + 0.5)
    local y = math.floor(((centerY - uiY) / scale) + 0.5)
    if ns.SetOption then
        ns.SetOption("questFinderX", x)
        ns.SetOption("questFinderY", y)
    elseif type(ns.db) == "table" then
        ns.db.questFinderX = x
        ns.db.questFinderY = y
    end
end

local function UnregisterTabEvents(tab)
    if tab and tab.UnregisterAllEvents then
        tab:UnregisterAllEvents()
    end
end

local function LayoutFrame(panel)
    local uiWidth = UIParent and UIParent:GetWidth() or FRAME_WIDTH
    local uiHeight = UIParent and UIParent:GetHeight() or FRAME_HEIGHT
    local maxWidth = uiWidth - SCREEN_MARGIN * 2
    local maxHeight = uiHeight - SCREEN_MARGIN * 2
    local width = math.min(FRAME_WIDTH, maxWidth)
    local height = math.min(FRAME_HEIGHT, maxHeight)
    if width < MIN_FRAME_WIDTH then
        width = math.max(320, maxWidth)
    end
    if height < MIN_FRAME_HEIGHT then
        height = math.max(280, maxHeight)
    end
    panel:SetSize(width, height)
    if panel.scrollChild then
        panel.scrollChild:SetWidth(math.max(200, width - PADDING - 52))
    end
    local selectorWidth = math.max(180, math.min(300, width * 0.38))
    if panel.zoneControl then
        panel.zoneControl:SetWidth(selectorWidth)
        panel.zoneDropdown:SetWidth(selectorWidth)
    end
    if panel.dungeonControl then
        panel.dungeonControl:SetWidth(selectorWidth)
        panel.dungeonDropdown:SetWidth(selectorWidth)
    end
end

local function EnsureFrame()
    if frame then
        return frame
    end
    local panel = CreateFrame("Frame", "ForeverQuestPinsQuestFinder", UIParent, "BackdropTemplate")
    panel:SetSize(FRAME_WIDTH, FRAME_HEIGHT)
    local savedX, savedY = SavedPosition()
    panel:SetPoint("CENTER", UIParent, "CENTER", savedX, savedY)
    panel:SetFrameStrata("DIALOG")
    panel:SetClampedToScreen(true)
    panel:SetMovable(true)
    panel:EnableMouse(true)
    panel:EnableMouseWheel(true)
    panel:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 32,
        insets = { left = 11, right = 12, top = 12, bottom = 11 },
    })
    panel:SetBackdropBorderColor(0.8, 0.61, 0.3, 1)
    local background = panel:CreateTexture(nil, "BACKGROUND", nil, -8)
    background:SetPoint("TOPLEFT", 12, -12)
    background:SetPoint("BOTTOMRIGHT", -12, 12)
    background:SetColorTexture(0.055, 0.045, 0.035, 1)

    local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", PADDING, -10)
    title:SetText("|cffffd100Quest|r |cff65b9ffFinder|r")

    local close = CreateFrame("Button", nil, panel, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -5, -5)
    close:SetScript("OnClick", function() panel:Hide() end)

    local drag = CreateFrame("Frame", nil, panel)
    drag:SetPoint("TOPLEFT", 14, -10)
    drag:SetPoint("TOPRIGHT", close, "TOPLEFT", -4, 0)
    drag:SetHeight(24)
    drag:EnableMouse(true)
    drag:RegisterForDrag("LeftButton")
    drag:SetScript("OnDragStart", function()
        panel:StartMoving()
    end)
    drag:SetScript("OnDragStop", function()
        panel:StopMovingOrSizing()
        SavePosition(panel)
    end)
    panel.dragHandle = drag

    local tabNames = { L["Breadcrumbs"], L["Available quests"], L["Dungeon quests"] }
    panel.tabUnderline = panel:CreateTexture(nil, "ARTWORK")
    panel.tabUnderline:SetColorTexture(1, 0.82, 0, 0.8)
    panel.tabUnderline:Hide()

    for i = 1, #tabNames do
        local created, tab = pcall(CreateFrame, "Button", "ForeverQuestPinsQuestFinderTab" .. i, panel, "PanelTabButtonTemplate")
        if not created or not tab then
            tab = CreateFrame("Button", "ForeverQuestPinsQuestFinderTab" .. i, panel, "UIPanelButtonTemplate")
            tab:SetSize(TAB_WIDTH, TAB_HEIGHT)
        end
        UnregisterTabEvents(tab)
        if tab.Text then
            tab.Text:SetText(tabNames[i])
        else
            tab:SetText(tabNames[i])
        end
        tab:SetScript("OnLoad", nil)
        tab:SetScript("OnShow", nil)
        local tabIndex = i
        tab:SetScript("OnClick", function() ShowTab(tabIndex) end)
        if PanelTemplates_TabResize then
            pcall(PanelTemplates_TabResize, tab, 0)
        end
        if not tab:GetWidth() or tab:GetWidth() < 1 then
            tab:SetSize(TAB_WIDTH, TAB_HEIGHT)
        end
        if i == 1 then
            tab:SetPoint("TOPLEFT", PADDING, -34)
        else
            tab:SetPoint("TOPLEFT", tabs[i - 1], "TOPRIGHT", 4, 0)
        end
        tabs[i] = tab
    end

    panel.zoneControl = CreateFrame("Frame", nil, panel)
    panel.zoneControl:SetPoint("TOPLEFT", PADDING, -68)
    panel.zoneControl:SetSize(220, 28)
    panel.zoneDropdown = CreateDropdown(panel.zoneControl, 220, function(root)
        root:CreateRadio(L["Current zone"], function() return zoneSelection == "current" end,
            function() SelectZone("current") end, "current")
        root:CreateRadio(L["All zones"], function() return zoneSelection == "all" end,
            function() SelectZone("all") end, "all")
        for i = 1, #(zoneList or {}) do
            local zone = zoneList[i]
            local label = zone.levelRange and (zone.name .. " (" .. zone.levelRange .. ")") or zone.name
            root:CreateRadio(label, function() return zoneSelection == zone.id end,
                function() SelectZone(zone.id) end, zone.id)
        end
    end)
    panel.zoneDropdown:SetPoint("TOPLEFT", panel.zoneControl, "TOPLEFT", 0, 0)

    panel.dungeonControl = CreateFrame("Frame", nil, panel)
    panel.dungeonControl:SetPoint("TOPLEFT", PADDING, -68)
    panel.dungeonControl:SetSize(220, 28)
    panel.dungeonDropdown = CreateDropdown(panel.dungeonControl, 220, function(root)
        root:CreateRadio(L["All dungeons"], function() return dungeonSelection == nil end,
            function() SelectDungeon(nil) end, "all")
        for _, name in ipairs((ns.DungeonChains and ns.DungeonChains.order) or {}) do
            root:CreateRadio(DungeonLabel(name), function() return dungeonSelection == name end,
                function() SelectDungeon(name) end, name)
        end
    end)
    panel.dungeonDropdown:SetPoint("TOPLEFT", panel.dungeonControl, "TOPLEFT", 0, 0)

    local searchCreated, search = pcall(CreateFrame, "EditBox",
        "ForeverQuestPinsQuestFinderSearch", panel, "SearchBoxTemplate")
    if not searchCreated or not search then
        search = CreateFrame("EditBox", "ForeverQuestPinsQuestFinderSearch", panel, "InputBoxTemplate")
    end
    search:SetHeight(26)
    search:SetPoint("TOPLEFT", panel.zoneControl, "TOPRIGHT", 8, 0)
    search:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -PADDING, -68)
    search:SetAutoFocus(false)
    search:SetMaxLetters(80)
    local originalFocusGained = search:GetScript("OnEditFocusGained")
    local originalFocusLost = search:GetScript("OnEditFocusLost")
    search:SetScript("OnEditFocusGained", function(self)
        if originalFocusGained then
            pcall(originalFocusGained, self)
        end
        EnsureFocusHighlight(self):Show()
        focusedFrame = self
        for i = 1, #focusTargets do
            if focusTargets[i].frame == self then
                focusIndex = i
                break
            end
        end
    end)
    search:SetScript("OnEditFocusLost", function(self)
        if originalFocusLost then
            pcall(originalFocusLost, self)
        end
        if focusedFrame == self then
            if self.focusHighlight then
                self.focusHighlight:Hide()
            end
            focusedFrame = nil
            focusIndex = 0
        end
    end)
    search:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
    end)
    search:SetScript("OnTextChanged", function(self)
        if type(SearchBoxTemplate_OnTextChanged) == "function" then
            SearchBoxTemplate_OnTextChanged(self)
        end
        searchText = self:GetText() or ""
        ScheduleSearchRefresh()
    end)
    panel.search = search

    panel.contextLabel = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    panel.contextLabel:SetPoint("TOPLEFT", PADDING, -100)
    panel.contextLabel:SetJustifyH("LEFT")
    panel.contextLabel:SetWordWrap(false)

    local progress = CreateFrame("StatusBar", nil, panel, "BackdropTemplate")
    progress:SetPoint("TOPLEFT", PADDING, -116)
    progress:SetSize(180, 14)
    progress:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8")
    progress:SetStatusBarColor(0.72, 0.53, 0.20)
    progress:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 8, edgeSize = 8,
        insets = { left = 1, right = 1, top = 1, bottom = 1 },
    })
    progress:SetBackdropColor(0.12, 0.10, 0.07, 0.9)
    progress:SetBackdropBorderColor(0.8, 0.61, 0.3, 0.7)
    progress:SetMinMaxValues(0, 1)
    progress:SetValue(0)
    progress.label = progress:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    progress.label:SetPoint("LEFT", progress, "RIGHT", 6, 0)
    progress.label:SetJustifyH("LEFT")
    progress.label:SetShadowColor(0, 0, 0, 0.85)
    progress.label:SetShadowOffset(1, -1)
    progress.label:SetWordWrap(false)
    progress:SetScript("OnEnter", function(self)
        if not GameTooltip or not self.tooltip then
            return
        end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(self.label:GetText() or "", 1, 0.82, 0)
        GameTooltip:AddLine(self.tooltip, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    progress:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)
    progress:Hide()
    panel.progressBar = progress

    panel.count = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    panel.count:SetJustifyH("RIGHT")

    local showAllButton = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
    showAllButton:SetSize(24, 24)
    showAllButton:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -PADDING, -94)
    local showAllText = showAllButton.Text
    if not showAllText then
        showAllText = showAllButton:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
        showAllButton.Text = showAllText
    end
    showAllText:ClearAllPoints()
    showAllText:SetPoint("RIGHT", showAllButton, "LEFT", -4, 1)
    showAllText:SetJustifyH("RIGHT")
    panel.count:SetPoint("TOPRIGHT", showAllText, "TOPLEFT", -12, 1)
    panel.showAll = showAllButton
    showAllButton:SetScript("OnClick", function(self)
        showAll[activeTab] = self:GetChecked() and true or false
        RefreshRows()
    end)
    showAllButton:SetScript("OnEnter", function(self)
        if not GameTooltip then
            return
        end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(showAllText:GetText() or "", 1, 0.82, 0)
        if self.tooltip then
            GameTooltip:AddLine(self.tooltip, 1, 1, 1, true)
        end
        GameTooltip:Show()
    end)
    showAllButton:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)
    showAllButton:Hide()

    panel.backButton = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    panel.backButton:SetSize(104, 20)
    panel.backButton:SetPoint("TOPLEFT", PADDING, -96)
    panel.backButton:SetText(L["All dungeons"])
    panel.backButton:SetScript("OnClick", function()
        SelectDungeon(nil)
    end)
    panel.backButton:Hide()

    local scroll = CreateFrame("ScrollFrame", nil, panel, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", PADDING, -134)
    scroll:SetPoint("BOTTOMRIGHT", -44, 54)
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(_, delta) ScrollBy(delta) end)
    panel.scroll = scroll

    local scrollChild = CreateFrame("Frame", nil, scroll)
    scrollChild:SetWidth(FRAME_WIDTH - PADDING - 52)
    scrollChild:SetHeight(1)
    scroll:SetScrollChild(scrollChild)
    panel.scrollChild = scrollChild

    local listBackground = panel:CreateTexture(nil, "BACKGROUND", nil, -6)
    listBackground:SetPoint("TOPLEFT", PADDING - 4, -132)
    listBackground:SetPoint("BOTTOMRIGHT", -40, 52)
    listBackground:SetColorTexture(0.03, 0.025, 0.02, 0.6)

    local listTop = panel:CreateTexture(nil, "ARTWORK")
    listTop:SetPoint("TOPLEFT", PADDING - 4, -132)
    listTop:SetPoint("TOPRIGHT", -40, -132)
    listTop:SetHeight(1)
    listTop:SetColorTexture(1, 0.82, 0, 0.18)

    local divider = panel:CreateTexture(nil, "ARTWORK")
    divider:SetPoint("BOTTOMLEFT", PADDING, 44)
    divider:SetPoint("BOTTOMRIGHT", -PADDING, 44)
    divider:SetHeight(1)
    divider:SetColorTexture(1, 0.82, 0, 0.25)

    panel.status = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    panel.status:SetPoint("BOTTOMLEFT", PADDING, 20)
    panel.status:SetPoint("BOTTOMRIGHT", -PADDING, 20)
    panel.status:SetJustifyH("LEFT")
    panel.status:SetText(L["Click a row or Pin for a map pin. Right-click for Wowhead."])
    panel.status:SetTextColor(0.65, 0.65, 0.65)

    panel:RegisterEvent("UI_SCALE_CHANGED")
    panel:RegisterEvent("DISPLAY_SIZE_CHANGED")
    panel:SetScript("OnEvent", function()
        LayoutFrame(panel)
    end)
    panel:EnableKeyboard(false)
    panel:SetScript("OnMouseDown", function(self)
        self:EnableKeyboard(true)
    end)
    panel:SetScript("OnKeyDown", function(self, key)
        if HandleKey(key) then
            if self.SetPropagateKeyboardInput then
                self:SetPropagateKeyboardInput(false)
            end
        elseif self.SetPropagateKeyboardInput then
            self:SetPropagateKeyboardInput(true)
        end
    end)
    panel:SetScript("OnGamePadButtonDown", function(_, button)
        if not panel:IsShown() then
            return
        end
        if button == "PADDDOWN" then
            MoveRowFocus(1)
        elseif button == "PADDUP" then
            MoveRowFocus(-1)
        elseif button == "PADDRIGHT" then
            CycleFocus(1)
        elseif button == "PADDLEFT" then
            CycleFocus(-1)
        elseif button == "PAD1" then
            ActivateFocused()
        elseif button == "PAD2" then
            panel:Hide()
        end
    end)
    panel:SetScript("OnShow", function()
        LayoutFrame(panel)
        InvalidateEntryCache()
        zoneList = BuildZoneList()
        UpdateZoneText()
        UpdateDungeonText()
        panel:EnableKeyboard(true)
        if panel.EnableGamePadButton then
            pcall(panel.EnableGamePadButton, panel, true)
        end
        ShowTab(activeTab)
    end)
    panel:SetScript("OnHide", function()
        panel:EnableKeyboard(false)
        if panel.EnableGamePadButton then
            pcall(panel.EnableGamePadButton, panel, false)
        end
        ClearFocusHighlight()
        focusTargets = {}
        focusIndex = 0
        focusedFrame = nil
        InvalidateEntryCache()
        searchText = ""
        if panel.search then
            panel.search:SetText("")
        end
        lastViewKey = nil
    end)
    panel:Hide()

    if UISpecialFrames and type(UISpecialFrames) == "table" then
        local name = "ForeverQuestPinsQuestFinder"
        local found = false
        for i = 1, #UISpecialFrames do
            if UISpecialFrames[i] == name then
                found = true
                break
            end
        end
        if not found then
            table.insert(UISpecialFrames, name)
        end
    end

    frame = panel
    return panel
end

function ns.ShowQuestFinder()
    EnsureFrame()
    if frame then
        local wasShown = frame:IsShown()
        frame:Show()
        if frame.Raise then
            frame:Raise()
        end
        if wasShown then
            RefreshRows()
        end
    end
end

function ns.ToggleQuestFinder()
    EnsureFrame()
    if not frame then
        return
    end
    if frame:IsShown() then
        frame:Hide()
    else
        frame:Show()
        if frame.Raise then
            frame:Raise()
        end
    end
end

-- Exposed for the Lua runtime tests and for other addon modules that need the
-- same quest lists without opening the window.
ns.QuestFinder = {
    BuildZoneList = BuildZoneList,
    BreadcrumbEntries = BreadcrumbEntries,
    AvailableEntries = AvailableEntries,
    AllDungeonEntries = AllDungeonEntries,
    DungeonQuestEntries = DungeonQuestEntries,
    DungeonQuestCounts = DungeonQuestCounts,
    QuestLocations = QuestLocations,
    FilterEntries = FilterEntries,
    EmptyEntries = EmptyEntries,
    LimitAllZoneEntries = LimitAllZoneEntries,
    ApplyAllZoneLimit = ApplyAllZoneLimit,
    HasRows = HasRows,
    ShouldResetScroll = ShouldResetScroll,
    ApplyScrollState = ApplyScrollState,
    ViewKey = ViewKey,
    ViewKeyFor = ViewKeyFor,
    UnregisterTabEvents = UnregisterTabEvents,
    ZoneSelectionKey = ZoneSelectionKey,
    InvalidateEntryCache = function()
        InvalidateEntryCache()
    end,
    ZoneProgress = ZoneProgress,
    ZoneQuestProgress = ZoneQuestProgress,
    ZoneQuestIDs = ZoneQuestIDs,
    ZoneQuestEntries = ZoneQuestEntries,
    ResetPosition = function()
        if frame then
            frame:ClearAllPoints()
            frame:SetPoint("CENTER")
        end
        if ns.SetOption then
            ns.SetOption("questFinderX", 0)
            ns.SetOption("questFinderY", 0)
        end
    end,
}

function ns.InvalidateQuestFinderCache()
    InvalidateEntryCache()
    if frame and frame:IsShown() then
        RefreshRows()
    end
end

function ns.QuestFinder.Debug()
    local zone = CurrentZoneID()
    local zoneName = zone and MapName(zone) or L["All zones"]
    print("|cffffd100Forever Quest Pins:|r Quest Finder")
    print(("  zone=%s mapID=%s"):format(zoneName, tostring(zone)))
    print(("  breadcrumbs=%d available=%d dungeonRows=%d"):format(
        #BreadcrumbEntries(zone),
        #AvailableEntries(zone),
        #AllDungeonEntries()))
    print(("  filters: enabled=%s showTrivial=%s showDungeon=%s showUnexplored=%s"):format(
        tostring(ns.GetOption("enabled")),
        tostring(ns.GetOption("showTrivial")),
        tostring(ns.GetOption("showDungeon")),
        tostring(ns.GetOption("showUnexplored"))))
end

if type(CreateFrame) == "function" then
    local progressEvents = CreateFrame("Frame")
    progressEvents:RegisterEvent("QUEST_TURNED_IN")
    progressEvents:RegisterEvent("QUEST_ACCEPTED")
    progressEvents:RegisterEvent("QUEST_REMOVED")
    progressEvents:RegisterEvent("ZONE_CHANGED")
    progressEvents:RegisterEvent("ZONE_CHANGED_NEW_AREA")
    progressEvents:RegisterEvent("PLAYER_LEVEL_UP")
    progressEvents:RegisterEvent("SKILL_LINES_CHANGED")
    progressEvents:SetScript("OnEvent", function(_, event)
        if not frame or not frame:IsShown() then
            return
        end
        if event == "ZONE_CHANGED" or event == "ZONE_CHANGED_NEW_AREA" then
            UpdateZoneText()
        end
        progressToken = progressToken + 1
        local token = progressToken
        InvalidateEntryCache()
        if C_Timer and type(C_Timer.After) == "function" then
            C_Timer.After(0.5, function()
                if token == progressToken and frame and frame:IsShown() then
                    RefreshRows()
                end
            end)
        else
            RefreshRows()
        end
    end)
end
