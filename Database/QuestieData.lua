-- Builds the addon's quest index from the QuestieDB addon at load time.
--
-- This replaces the old generated quest table. The public shape stays the
-- same: ns.Quests[questID] records and ns.ByMap[mapID] quest lists.
-- Hand-maintained policy files (EventPolicy.lua, QuestTagCorrections.lua,
-- DungeonChains.lua, exclusions, book quests, zone levels, and breadcrumb
-- targets) still load before this file.

local addonName, ns = ...

local REQUIRED_CONTRACT = 5

local questieDBRefusal
local legacyQuestieDB
if GetLibQuestieDB then
    ns.LibQuestieDB, questieDBRefusal = GetLibQuestieDB(6, addonName) -- nil when refused; QuestieDB tells the player.
else
    ns.LibQuestieDB = _G.LibQuestieDB -- QuestieDB before 1.1.12.
    legacyQuestieDB = true
end

local INSTANCE_TAGS = {
    [81] = true, -- Dungeon
    [62] = true, -- Raid
    [85] = true, -- Heroic
    [88] = true, -- Raid (10)
    [89] = true, -- Raid (25)
    [98] = true, -- Scenario
}
local PVP_TAG = 41
local BATTLEGROUND_SORT = -25
local WAR_EFFORT_SORT = -365
local HOLIDAY_SORT_EVENTS = {
    [-404] = "Winter Veil",
    [-402] = "Harvest Festival",
    [-378] = "Children's Week",
    [-376] = "Love is in the Air",
    [-375] = "Pilgrim's Bounty",
    [-374] = "Noblegarden",
    [-370] = "Brewfest",
    [-369] = "Midsummer",
    [-366] = "Lunar Festival",
    [-364] = "Darkmoon Faire",
    [-41] = "Day of the Dead",
    [-22] = "Seasonal",
    [-21] = "Hallow's End",
}

local RACE_BITS = {
    { 1, 1 }, { 2, 2 }, { 3, 4 }, { 4, 8 }, { 5, 16 }, { 6, 32 },
    { 7, 64 }, { 8, 128 }, { 9, 256 }, { 10, 512 }, { 11, 1024 },
    { 22, 2097152 }, { 24, 8388608 }, { 25, 16777216 },
    { 26, 33554432 }, { 95, 4294967296 }, { 96, 8589934592 },
}
local ALLIANCE_RACES = { [1] = true, [3] = true, [4] = true, [7] = true, [95] = true }
local HORDE_RACES = { [2] = true, [5] = true, [6] = true, [8] = true, [96] = true }

local CLASS_BITS = {
    { 1, 1 }, { 2, 2 }, { 3, 4 }, { 4, 8 }, { 5, 16 }, { 6, 32 },
    { 7, 64 }, { 8, 128 }, { 9, 256 }, { 10, 512 }, { 11, 1024 },
    { 12, 2048 }, { 13, 4096 },
}

local allRaceMask = 0
for _, entry in ipairs(RACE_BITS) do
    allRaceMask = allRaceMask + entry[2]
end

local function HasBit(mask, bit)
    return mask ~= nil and bit ~= nil and math.floor(mask / bit) % 2 == 1
end

local function Round(value)
    if value >= 0 then
        return math.floor(value * 100 + 0.5) / 100
    end
    return math.ceil(value * 100 - 0.5) / 100
end

local function UniqueSorted(values)
    if type(values) ~= "table" then
        return nil
    end
    local seen, result = {}, {}
    for i = 1, #values do
        local value = tonumber(values[i])
        if value and value ~= 0 and not seen[value] then
            seen[value] = true
            result[#result + 1] = value
        end
    end
    if #result == 0 then
        return nil
    end
    table.sort(result)
    return result
end

local function MaskToRaces(mask)
    if not mask or mask == 0 or mask == allRaceMask then
        return nil
    end
    local races, known = {}, 0
    for _, entry in ipairs(RACE_BITS) do
        if HasBit(mask, entry[2]) then
            races[#races + 1] = entry[1]
            known = known + entry[2]
        end
    end
    if #races == 0 then
        return nil
    end
    table.sort(races)
    return races, mask - known
end

local function MaskToFaction(mask)
    if not mask or mask == 0 or mask == allRaceMask then
        return nil
    end
    local races, unknown = MaskToRaces(mask)
    if unknown ~= 0 or not races then
        return nil
    end
    local alliance, horde = true, true
    for i = 1, #races do
        local race = races[i]
        if not ALLIANCE_RACES[race] then alliance = false end
        if not HORDE_RACES[race] then horde = false end
    end
    if alliance then return "Alliance" end
    if horde then return "Horde" end
    return nil
end

local function MaskToClasses(mask)
    if not mask or mask == 0 then
        return nil
    end
    local classes = {}
    for _, entry in ipairs(CLASS_BITS) do
        if HasBit(mask, entry[2]) then
            classes[#classes + 1] = entry[1]
        end
    end
    if #classes == 0 then
        return nil
    end
    return classes
end

local function AddOnMetadata(key)
    if C_AddOns and type(C_AddOns.GetAddOnMetadata) == "function" then
        return C_AddOns.GetAddOnMetadata("QuestieDB", key)
    end
    if type(GetAddOnMetadata) == "function" then
        return GetAddOnMetadata("QuestieDB", key)
    end
    return nil
end

local function Fail(message)
    ns.QuestieDBError = message
    ns.Quests = ns.Quests or {}
    ns.ByMap = ns.ByMap or {}
    print("|cffffd100Forever Quest Pins:|r " .. message)
end

local library = ns.LibQuestieDB
local questDB = library and library.Quest
local npcDB = library and library.Npc
local objectDB = library and library.Object
local itemDB = library and library.Item

if not library or not questDB or not npcDB or not objectDB or not itemDB then
    Fail(questieDBRefusal or "QuestieDB is required but did not load. Install QuestieDB and enable it.")
    return
end
if legacyQuestieDB then
    if type(library.RequireContract) ~= "function" then
        Fail(("QuestieDB is too old. Update QuestieDB to a build that provides contract %d."):format(REQUIRED_CONTRACT))
        return
    end
    local contractOK, contractMessage = library.RequireContract(REQUIRED_CONTRACT)
    if not contractOK then
        Fail(contractMessage or "QuestieDB has an incompatible contract version.")
        return
    end
end
if library.flavor and library.flavor.name ~= "Forever" then
    Fail(("QuestieDB loaded the %s flavor. This addon needs the Forever flavor."):format(
        tostring(library.flavor.name)))
    return
end

local support = library.Support and library.Support.Get and library.Support.Get("ZoneDB")
local private = support and support.private
if not private then
    Fail("QuestieDB's Forever zone data is unavailable. Reinstall QuestieDB and reload the UI.")
    return
end

local function LoadLuaTable(source)
    if type(source) == "table" then
        return source
    end
    if type(source) ~= "string" or source == "" then
        return nil
    end
    local loader = loadstring or load
    if type(loader) ~= "function" then
        return nil
    end
    local chunk = loader(source)
    if not chunk then
        return nil
    end
    local ok, result = pcall(chunk)
    if ok and type(result) == "table" then
        return result
    end
    return nil
end

local areaToMap = LoadLuaTable(private.areaIdToUiMapId)
local areaToMapOverride = LoadLuaTable(private.areaIdToUiMapIdOverride) or {}
local subZoneParent = LoadLuaTable(private.subZoneToParentZone)
local subZoneParentOverride = LoadLuaTable(private.subZoneToParentZoneOverride) or {}
local dungeonTable = private.dungeons

if not areaToMap or not subZoneParent or type(dungeonTable) ~= "table" then
    Fail("QuestieDB's Forever zone data could not be read. Reinstall QuestieDB and reload the UI.")
    return
end

local resolvedArea = {}
local function ResolveArea(area)
    area = tonumber(area)
    if not area or area <= 0 then
        return nil
    end
    if resolvedArea[area] ~= nil then
        return resolvedArea[area] or nil
    end
    local current = area
    local seen = {}
    while current and current > 0 and not seen[current] do
        local mapID = areaToMapOverride[current]
        if mapID == nil then
            mapID = areaToMap[current]
        end
        if mapID ~= nil then
            mapID = tonumber(mapID)
            if mapID and mapID > 0 then
                resolvedArea[area] = mapID
                return mapID
            end
            resolvedArea[area] = false
            return nil
        end
        seen[current] = true
        current = subZoneParentOverride[current]
        if current == nil then
            current = subZoneParent[current]
        end
        if not current or current <= 0 then
            break
        end
    end
    resolvedArea[area] = false
    return nil
end

local dungeonByArea, altToDungeon, dungeonEntrances = {}, {}, {}
local dungeonAreas = {}
for dungeonID, entry in pairs(dungeonTable) do
    dungeonID = tonumber(dungeonID)
    if dungeonID and type(entry) == "table" then
        dungeonByArea[dungeonID] = entry
        dungeonAreas[dungeonID] = true
        local alternatives = entry[2]
        if type(alternatives) == "table" then
            for i = 1, #alternatives do
                local alt = tonumber(alternatives[i])
                if alt and not altToDungeon[alt] then
                    altToDungeon[alt] = dungeonID
                    dungeonAreas[alt] = true
                end
            end
        end
        local locations = entry[4]
        local entrances = {}
        if type(locations) == "table" then
            for i = 1, #locations do
                local location = locations[i]
                local mapID = location and ResolveArea(location[1])
                local x, y = location and tonumber(location[2]), location and tonumber(location[3])
                if mapID and x and y then
                    entrances[#entrances + 1] = { Round(x), Round(y), mapID }
                end
            end
        end
        table.sort(entrances, function(a, b)
            if a[3] ~= b[3] then return a[3] < b[3] end
            if a[1] ~= b[1] then return a[1] < b[1] end
            return a[2] < b[2]
        end)
        dungeonEntrances[dungeonID] = entrances
    end
end

local function DungeonForArea(area)
    area = tonumber(area)
    if not area then
        return nil
    end
    return dungeonByArea[area] and area or altToDungeon[area]
end

local function AreaInDungeon(area)
    area = tonumber(area)
    local seen = {}
    while area and area > 0 and not seen[area] do
        if dungeonAreas[area] then
            return true
        end
        seen[area] = true
        local parent = subZoneParentOverride[area]
        if parent == nil then
            parent = subZoneParent[area]
        end
        if not parent or parent == area then
            return false
        end
        area = parent
    end
    return false
end

local function FirstWaypointPoint(paths)
    if type(paths) ~= "table" then
        return nil
    end
    if type(paths[1]) == "number" then
        return paths[1], paths[2]
    end
    local node = paths[1]
    while type(node) == "table" do
        if type(node[1]) == "number" then
            return node[1], node[2]
        end
        node = node[1]
    end
    return nil
end

local function HasSpawnPoint(spawns)
    if type(spawns) ~= "table" then
        return false
    end
    for _, points in pairs(spawns) do
        if type(points) == "table" then
            for i = 1, #points do
                local point = points[i]
                if type(point) == "table" and tonumber(point[1]) and tonumber(point[2]) then
                    return true
                end
            end
        end
    end
    return false
end

local function HasWaypointPoint(waypoints)
    if type(waypoints) ~= "table" then
        return false
    end
    for _, paths in pairs(waypoints) do
        local x, y = FirstWaypointPoint(paths)
        if x and y then
            return true
        end
    end
    return false
end

local function HasSpawnData(entity)
    return HasSpawnPoint(entity.spawns) or HasWaypointPoint(entity.waypoints)
end

local function AddCoord(coords, seen, mapID, x, y)
    x, y = Round(x), Round(y)
    local key = tostring(mapID) .. ":" .. tostring(x) .. ":" .. tostring(y)
    if seen[key] then
        return false
    end
    seen[key] = true
    coords[#coords + 1] = { x, y, mapID }
    return true
end

local function AddSpawns(spawns, waypoints, coords, seen, state)
    local used = false
    if HasSpawnPoint(spawns) then
        for area, points in pairs(spawns) do
            area = tonumber(area)
            if area and type(points) == "table" then
                for i = 1, #points do
                    local point = points[i]
                    local x, y = point and tonumber(point[1]), point and tonumber(point[2])
                    if x and y then
                        if x == -1 and y == -1 then
                            local dungeonID = DungeonForArea(area)
                            local entrances = dungeonID and dungeonEntrances[dungeonID]
                            if entrances and #entrances > 0 then
                                for j = 1, #entrances do
                                    local entrance = entrances[j]
                                    if AddCoord(coords, seen, entrance[3], entrance[1], entrance[2]) then
                                        used = true
                                    end
                                end
                            elseif state then
                                state.sawNoDungeon = true
                            end
                        else
                            local mapID = ResolveArea(area)
                            if mapID then
                                if AddCoord(coords, seen, mapID, x, y) then
                                    used = true
                                end
                            elseif state then
                                state.sawUnmapped = true
                            end
                        end
                    end
                end
            end
        end
        return used
    end
    if type(waypoints) == "table" then
        for area, paths in pairs(waypoints) do
            area = tonumber(area)
            local x, y = FirstWaypointPoint(paths)
            if area and x and y then
                if x == -1 and y == -1 then
                    local dungeonID = DungeonForArea(area)
                    local entrances = dungeonID and dungeonEntrances[dungeonID]
                    if entrances and #entrances > 0 then
                        for j = 1, #entrances do
                            local entrance = entrances[j]
                            if AddCoord(coords, seen, entrance[3], entrance[1], entrance[2]) then
                                used = true
                            end
                        end
                    elseif state then
                        state.sawNoDungeon = true
                    end
                else
                    local mapID = ResolveArea(area)
                    if mapID then
                        if AddCoord(coords, seen, mapID, x, y) then
                            used = true
                        end
                    elseif state then
                        state.sawUnmapped = true
                    end
                end
            end
        end
    end
    return used
end

local npcSpawnCache, objectSpawnCache = {}, {}
local itemDropCache, itemSpawnCache = {}, {}

local function EntitySpawns(kind, id)
    if kind == "npc" then
        local cached = npcSpawnCache[id]
        if cached ~= nil then return cached or nil end
        if not npcDB.Exists(id) then
            npcSpawnCache[id] = false
            return nil
        end
        local spawns, waypoints = npcDB.spawns(id), npcDB.waypoints(id)
        local value = { spawns = spawns, waypoints = waypoints }
        npcSpawnCache[id] = value
        return value
    end
    local cached = objectSpawnCache[id]
    if cached ~= nil then return cached or nil end
    if not objectDB.Exists(id) then
        objectSpawnCache[id] = false
        return nil
    end
    local spawns, waypoints = objectDB.spawns(id), objectDB.waypoints(id)
    local value = { spawns = spawns, waypoints = waypoints }
    objectSpawnCache[id] = value
    return value
end

local function ItemHasDrops(itemID)
    local cached = itemDropCache[itemID]
    if cached ~= nil then return cached end
    if not itemDB.Exists(itemID) then
        itemDropCache[itemID] = false
        return false
    end
    local npcDrops = UniqueSorted(itemDB.npcDrops(itemID))
    local objectDrops = UniqueSorted(itemDB.objectDrops(itemID))
    local value = (npcDrops ~= nil) or (objectDrops ~= nil)
    itemDropCache[itemID] = value
    return value
end

local function ItemSpawns(itemID)
    local cached = itemSpawnCache[itemID]
    if cached ~= nil then return cached or nil end
    if not itemDB.Exists(itemID) then
        itemSpawnCache[itemID] = false
        return nil
    end
    local npcDrops = UniqueSorted(itemDB.npcDrops(itemID))
    local objectDrops = UniqueSorted(itemDB.objectDrops(itemID))
    if not npcDrops and not objectDrops then
        itemSpawnCache[itemID] = false
        return nil
    end
    for _, list in ipairs({ { "npc", npcDrops }, { "object", objectDrops } }) do
        local kind = list[1]
        local ids = list[2]
        if ids then
            for i = 1, #ids do
                local entity = EntitySpawns(kind, ids[i])
                if entity then
                    local coords, seen = {}, {}
                    local state = {}
                    local used = AddSpawns(entity.spawns, entity.waypoints, coords, seen, state)
                    if used then
                        table.sort(coords, function(a, b)
                            if a[3] ~= b[3] then return a[3] < b[3] end
                            if a[1] ~= b[1] then return a[1] < b[1] end
                            return a[2] < b[2]
                        end)
                        itemSpawnCache[itemID] = coords
                        return coords
                    end
                end
            end
        end
    end
    itemSpawnCache[itemID] = false
    return nil
end

local function BuildRecord(questID)
    local startedBy = questDB.startedBy(questID) or {}
    local finishedBy = questDB.finishedBy(questID) or {}
    local npcStarters = UniqueSorted(startedBy[1])
    local objectStarters = UniqueSorted(startedBy[2])
    local itemStarters = UniqueSorted(startedBy[3])
    local npcTurnIns = UniqueSorted(finishedBy[1])
    local objectTurnIns = UniqueSorted(finishedBy[2])
    local zoneOrSort = tonumber(questDB.zoneOrSort(questID)) or 0
    local specialFlags = tonumber(questDB.specialFlags(questID)) or 0
    local questFlags = tonumber(questDB.questFlags(questID)) or 0
    local raceMask = tonumber(questDB.requiredRaces(questID)) or 0
    local races, unknownRaces = MaskToRaces(raceMask)
    local classes = MaskToClasses(tonumber(questDB.requiredClasses(questID)) or 0)
    local correction = ns.QuestTagCorrections and ns.QuestTagCorrections[questID]

    -- Assign only populated fields. A large table constructor reserves hash
    -- slots for empty fields, which costs several MB across the full index.
    local record = {}
    local title = questDB.name(questID)
    if type(title) == "string" and title ~= "" then
        record.title = title
    end
    local minLevel = tonumber(questDB.requiredLevel(questID)) or 0
    if minLevel > 0 then
        record.minLevel = minLevel
    end
    local breadcrumbForQuestId = tonumber(questDB.breadcrumbForQuestId(questID)) or 0
    if breadcrumbForQuestId > 0 then
        record.isBreadcrumb = true
        record.breadcrumbForQuestId = breadcrumbForQuestId
    end
    if HasBit(specialFlags, 1) then
        record.repeatable = true
    end
    if HasBit(specialFlags, 4) then
        record.isMonthly = true
    end
    if races then
        record.races = races
    end
    if classes then
        record.classes = classes
    end
    local faction = MaskToFaction(raceMask)
    if faction then
        record.faction = faction
    end
    local sourceQuestGroup = UniqueSorted(questDB.preQuestGroup(questID))
    if sourceQuestGroup then
        record.sourceQuestGroup = sourceQuestGroup
    end
    local altQuests = UniqueSorted(questDB.exclusiveTo(questID))
    if altQuests then
        record.altQuests = altQuests
    end
    if npcStarters then
        if #npcStarters == 1 then
            record.qg = npcStarters[1]
        elseif #npcStarters > 1 then
            record.qgs = npcStarters
        end
    end
    if npcTurnIns then
        record.turnIns = npcTurnIns
    end
    if objectTurnIns then
        record.turnInObjects = objectTurnIns
    end
    local zone = ResolveArea(zoneOrSort)
    if zone then
        record.zone = zone
    end

    local single = {}
    local preSingle = UniqueSorted(questDB.preQuestSingle(questID))
    local breadcrumbs = UniqueSorted(questDB.breadcrumbs(questID))
    if preSingle then
        for i = 1, #preSingle do single[#single + 1] = preSingle[i] end
    end
    if breadcrumbs then
        for i = 1, #breadcrumbs do single[#single + 1] = breadcrumbs[i] end
    end
    local sourceQuestSingle = UniqueSorted(single)
    if sourceQuestSingle then
        record.sourceQuestSingle = sourceQuestSingle
        record.sourceQuestNumRequired = 1
    end

    local skill = questDB.requiredSkill(questID)
    if type(skill) == "table" and tonumber(skill[1]) and tonumber(skill[1]) > 0 then
        record.requireSkill = tonumber(skill[1])
    elseif ns.ProfessionQuests and type(ns.ProfessionQuests[questID]) == "number" then
        record.requireSkill = ns.ProfessionQuests[questID]
    end

    if correction and INSTANCE_TAGS[correction] then
        record.isInstanceQuest = true
    elseif correction == PVP_TAG then
        record.isPvPQuest = true
    end
    if zoneOrSort == BATTLEGROUND_SORT then
        record.isPvPQuest = true
    end
    if zoneOrSort == WAR_EFFORT_SORT then
        record.isWarEffort = true
    end
    if ns.DungeonChains and ns.DungeonChains.quests and ns.DungeonChains.quests[questID] then
        record.isInstanceQuest = true
    end
    if HasBit(questFlags, 64) or AreaInDungeon(zoneOrSort) then
        record.isInstanceQuest = true
    end

    local eventPolicy = ns.EventPolicy
    if eventPolicy then
        local eventName = HOLIDAY_SORT_EVENTS[zoneOrSort]
        if eventName and eventName ~= "Seasonal" then
            eventPolicy.byQuest = eventPolicy.byQuest or {}
            eventPolicy.byQuest[questID] = eventName
            record.isYearly = true
        elseif eventPolicy.byQuest and eventPolicy.byQuest[questID] then
            record.isYearly = true
        elseif eventName then
            eventPolicy.byQuest = eventPolicy.byQuest or {}
            eventPolicy.byQuest[questID] = eventName
            record.isYearly = true
        end
        if eventPolicy.warEffort and eventPolicy.warEffort[questID] then
            record.isWarEffort = true
        end
    end

    local coords, seen = {}, {}
    local state = {}
    local sawStarter = (npcStarters ~= nil) or (objectStarters ~= nil) or (itemStarters ~= nil)
    local sawStarterNoSpawn, sawItemNoDrop, sawItemNoSpawn, sawMissing = false, false, false, false

    if npcStarters then
        for i = 1, #npcStarters do
            local entity = EntitySpawns("npc", npcStarters[i])
            if not entity then
                sawMissing = true
            else
                AddSpawns(entity.spawns, entity.waypoints, coords, seen, state)
                if not HasSpawnData(entity) then
                    sawStarterNoSpawn = true
                end
            end
        end
    end
    if objectStarters then
        for i = 1, #objectStarters do
            local entity = EntitySpawns("object", objectStarters[i])
            if not entity then
                sawMissing = true
            else
                AddSpawns(entity.spawns, entity.waypoints, coords, seen, state)
                if not HasSpawnData(entity) then
                    sawStarterNoSpawn = true
                end
            end
        end
    end
    if itemStarters then
        for i = 1, #itemStarters do
            local itemID = itemStarters[i]
            if not ItemHasDrops(itemID) then
                sawItemNoDrop = true
            else
                local itemCoords = ItemSpawns(itemID)
                if itemCoords then
                    for j = 1, #itemCoords do
                        local point = itemCoords[j]
                        AddCoord(coords, seen, point[3], point[1], point[2])
                    end
                else
                    sawItemNoSpawn = true
                end
            end
        end
    end

    if not record.startsFromItem and not npcStarters and not objectStarters and itemStarters then
        for i = 1, #itemStarters do
            if ItemHasDrops(itemStarters[i]) then
                record.startsFromItem = true
                break
            end
        end
    end

    table.sort(coords, function(a, b)
        if a[3] ~= b[3] then return a[3] < b[3] end
        if a[1] ~= b[1] then return a[1] < b[1] end
        return a[2] < b[2]
    end)
    if #coords > 0 then
        local first = coords[1]
        record.mapID, record.x, record.y = first[3], first[1], first[2]
        if #coords > 1 then
            record.coords = {}
            for i = 2, #coords do
                local point = coords[i]
                record.coords[#record.coords + 1] = { point[1], point[2], point[3] }
            end
        end
    end

    local reason
    if #coords == 0 then
        if not sawStarter then
            reason = "no_starter"
        elseif sawItemNoDrop then
            reason = "item_no_drop_source"
        elseif sawItemNoSpawn then
            reason = "item_drop_no_spawn"
        elseif sawStarterNoSpawn then
            reason = "starter_no_spawn"
        elseif sawMissing then
            reason = "missing_entity"
        elseif state.sawNoDungeon then
            reason = "no_dungeon_entrance"
        elseif state.sawUnmapped then
            reason = "unmapped_zone"
        else
            reason = "no_starter"
        end
    end
    if unknownRaces and unknownRaces ~= 0 then
        ns.QuestieBuildStats.unknownRaceQuests = ns.QuestieBuildStats.unknownRaceQuests + 1
    end
    return record, reason
end

local function BuildRecordSafely(questID)
    local ok, record, reason = pcall(BuildRecord, questID)
    if ok then
        return record, reason
    end

    local stats = ns.QuestieBuildStats
    stats.buildErrors = (stats.buildErrors or 0) + 1
    stats.firstBuildError = stats.firstBuildError or {
        id = questID,
        message = tostring(record),
    }

    local title
    local titleOK, name = pcall(questDB.name, questID)
    if titleOK and type(name) == "string" then
        title = name
    end
    return { title = title }, nil
end

local started = debugprofilestop and debugprofilestop() or nil
ns.QuestieBuildStats = {
    unknownRaceQuests = 0,
    buildErrors = 0,
    reasons = {},
}
ns.Quests = {}
ns.ByMap = {}

local function AddToMap(byMap, addedMaps, mapID, questID)
    if not mapID or addedMaps[mapID] then
        return
    end
    addedMaps[mapID] = true
    local list = byMap[mapID]
    if not list then
        list = {}
        byMap[mapID] = list
    end
    list[#list + 1] = questID
end

local ok, err = pcall(function()
    local questIDs = questDB.GetAllIds()
    if type(questIDs) ~= "table" then
        error("QuestieDB returned no quest IDs")
    end
    for i = 1, #questIDs do
        local questID = tonumber(questIDs[i])
        if questID and questID > 0 then
            local record, reason = BuildRecordSafely(questID)
            ns.Quests[questID] = record
            if reason then
                local reasons = ns.QuestieBuildStats.reasons
                reasons[reason] = (reasons[reason] or 0) + 1
            end
            if record.isInstanceQuest then
                ns.QuestieBuildStats.instanceQuestCount = (ns.QuestieBuildStats.instanceQuestCount or 0) + 1
            end
            if record.isYearly then
                ns.QuestieBuildStats.yearlyQuestCount = (ns.QuestieBuildStats.yearlyQuestCount or 0) + 1
            end
            if record.mapID then
                ns.QuestieBuildStats.coordCount = (ns.QuestieBuildStats.coordCount or 0) + 1 + (record.coords and #record.coords or 0)
                local addedMaps = {}
                AddToMap(ns.ByMap, addedMaps, record.mapID, questID)
                if record.coords then
                    for j = 1, #record.coords do
                        AddToMap(ns.ByMap, addedMaps, record.coords[j][3], questID)
                    end
                end
            end
            if record.turnIns or record.turnInObjects then
                ns.QuestieBuildStats.turnInCount = (ns.QuestieBuildStats.turnInCount or 0) + 1
            end
        end
    end
end)

if not ok then
    ns.Quests = {}
    ns.ByMap = {}
    Fail(("QuestieDB quest data could not be built: %s"):format(tostring(err)))
    return
end

for _, list in pairs(ns.ByMap) do
    table.sort(list)
end

if ns.QuestieBuildStats.buildErrors > 0 then
    print(("|cffffd100Forever Quest Pins:|r %d quest(s) could not be read from QuestieDB."):format(
        ns.QuestieBuildStats.buildErrors))
end

local elapsed = started and debugprofilestop and (debugprofilestop() - started) or nil
ns.QuestieBuildStats.buildTimeMs = elapsed
ns.QuestieBuildStats.questCount = #(questDB.GetAllIds())
ns.Metadata = {
    source = "QuestieDB-Forever",
    artifact = AddOnMetadata("Version"),
    artifactCommit = AddOnMetadata("X-BUILD-COMMIT"),
    buildTime = AddOnMetadata("X-BUILD-TIME"),
    version = AddOnMetadata("Version"),
    flavor = "Forever",
    contractVersion = library.contractVersion,
    questCount = ns.QuestieBuildStats.questCount,
    coordCount = ns.QuestieBuildStats.coordCount or 0,
    turnInCount = ns.QuestieBuildStats.turnInCount or 0,
    instanceQuestCount = ns.QuestieBuildStats.instanceQuestCount or 0,
    yearlyQuestCount = ns.QuestieBuildStats.yearlyQuestCount or 0,
    generatedBy = "QuestieDB runtime",
}
ns.IsQuestieDBReady = true
