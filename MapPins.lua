local ADDON_NAME, ns = ...
local L = ns.L or setmetatable({}, { __index = function(_, key) return key end })

ns.MapPins = ns.MapPins or {}
local MapPins = ns.MapPins

local function TaintNote(label, detail)
    if ns.TaintWatch then
        ns.TaintWatch:Note(label, detail)
    end
end

-- Keep native atlas size off so pins stay PIN_SIZE. Special pins reuse the
-- QuestNormal silhouette with desaturation + a vertex tint because Forever's
-- QuestDaily atlas can resolve to yellow. Book-only pins use the bundled book
-- icon with a subtle drop shadow. Gossip AvailableQuestIcon is not used: it can
-- bind with no pixels.
local NORMAL_ICON_ATLAS = "QuestNormal"
local NORMAL_ICON_FILE = "Interface\\AddOns\\" .. ADDON_NAME .. "\\Media\\QuestAvailable"
local REPEATABLE_ICON_ATLAS = "QuestDaily"
local REPEATABLE_ICON_FILE = "Interface\\AddOns\\" .. ADDON_NAME .. "\\Media\\QuestRepeatable"
local INSTANCE_ICON_FILE = "Interface\\AddOns\\" .. ADDON_NAME .. "\\Media\\QuestAttunement"
local BOOK_ICON_FILE = "Interface\\AddOns\\" .. ADDON_NAME .. "\\Media\\QuestBook"
local PROFESSION_PIN_R, PROFESSION_PIN_G, PROFESSION_PIN_B = 1.00, 0.65, 0.20
-- Same look as ForeverQuestTint's map icons: a desaturated teal copy, solid over the
-- bottom 45% and gone by 75%, leaving the icon's own yellow on top.
local FOREVER_TINT_R, FOREVER_TINT_G, FOREVER_TINT_B = 0.44, 1.00, 1.00
local FOREVER_SOLID = 0.45
local FOREVER_FADE = 0.75
local PIN_SIZE = 24
-- Keep dense spawn loops together without merging separate camps. Six pins per
-- quest cap a zone view while the hover cloud still shows every point.
local SPAWN_CLUSTER_RADIUS_PX = 48
local SPAWN_CLUSTER_LIMIT = 6
local SPAWN_DOT_SIZE = 8
local SPAWN_RING_FILE = "Interface\\AddOns\\" .. ADDON_NAME .. "\\Media\\SpawnRing"
local LIVE_SNAP_GAP = 0.5
local GAMEPAD_PIN_DISTANCE_SQUARED = 12 * 12
-- Normalized map units. Morin Cloudstalker's patrol is ~0.12 from village to crate.
local LIVE_NEAR = 0.20

-- Extra static ends of known patrols. The export stores one coord (usually the village).
-- Morin Cloudstalker (2988) walks Bloodhoof 54.4,60.4 ↔ crate 53.8,48.3.
local PATROL_EXTRA = {
    [2988] = {
        { mapID = 1412, x = 53.8, y = 48.3 },
    },
}

local pool = {}
local active = {}
local refreshGeneration = 0
local refreshJob
-- Yield by elapsed script time and item count to keep each frame responsive.
local MAX_REFRESH_ITEMS_PER_FRAME = 150
local REFRESH_BUDGET_FRACTION = 0.30
local MAX_REFRESH_BUDGET_MS = 5.0
local hoveredPin
local gamepadTooltip
local gamepadTooltipPin
local gamepadHoverAccum = 0
local activeCursorInput = "mouse"
local lastMouseX, lastMouseY
local liveAccum = 0
local stitchedPins = false
local ReprojectStitchedPins
local HideSpawnCloud
local HideGamepadTooltip
-- Pins stay click-through on world and continent maps so the map can still be
-- dragged. While Shift is held they accept clicks so Shift-click can hide them.
local shiftClickArmed = false
local canvasCache
local canvasCacheName
local pinClipFrame
local pinClipViewport
local pinLayer
local pinLayerCanvas
local pinLayerScale
local pinWatcher
local lastStatus = {
    viewedMap = nil,
    count = 0,
    mode = "none",
    lastError = nil,
    icon = nil,
    parent = nil,
    paintedIDs = {},
    cloudCount = 0,
}

-- Counters for /fqp stats. A repaint hides and rebuilds every pin, so a
-- growing refresh count while the map sits open points at event churn.
local refreshCount = 0
local lastRefreshReason
local displaySkips = 0
local pinMoves = 0

local function IsGamepadUIEnabled()
    return InputUtil and InputUtil.IsGamepadUIEnabled and InputUtil.IsGamepadUIEnabled() or false
end

local function IsGamepadCursorVisible()
    return IsGamepadUIEnabled() and SoftCursor and SoftCursor.IsShown and SoftCursor:IsShown() or false
end

-- Never paint pins while the player is inside an instance. The dungeon map
-- reuses WorldMapFrame, and the quest database's outdoor coordinates do not
-- describe it, so any pin drawn there lands in the wrong place or stays after
-- the player zones back out.
local function PlayerIsInInstance()
    if type(IsInInstance) ~= "function" then
        return false
    end
    local ok, inInstance = pcall(IsInInstance)
    return ok and inInstance and true or false
end

local function Norm(x, y)
    if not x or not y then
        return nil, nil
    end
    if x > 1 or y > 1 then
        return x / 100, y / 100
    end
    return x, y
end

local function IsOpenMapStitched()
    return OpenMapAPI and OpenMapAPI.IsStitched and OpenMapAPI.WorldFromMap
        and OpenMapAPI.MapFromWorld and OpenMapAPI.IsStitched() or false
end

-- OpenMap and Dungeon Journal can draw their own dungeon map over the world
-- map without changing WorldMapFrame:GetMapID(). The map underneath still
-- reports the zone or continent, so every one of its pins would paint across
-- the dungeon art. Hide our pins while an overlay owns the map.
-- Leatrix Maps keeps its dungeon-map table private. Its overlay is an unnamed
-- child of the scroll container with the dungeon art on a child frame, so look
-- for that art only after Leatrix's dungeon-map tooltip frame exists.
local function FrameHasLeatrixDungeonArt(frame, depth)
    if not frame or depth > 2 then
        return false
    end
    local ok, regions = pcall(frame.GetRegions, frame)
    if ok and type(regions) == "table" then
        for i = 1, #regions do
            local region = regions[i]
            if region and type(region.GetTexture) == "function" then
                local texOk, texture = pcall(region.GetTexture, region)
                if texOk and type(texture) == "string"
                    and texture:find("Leatrix_Maps_Dungeon", 1, true) then
                    return true
                end
            end
        end
    end
    local childOk, children = pcall(frame.GetChildren, frame)
    if childOk and type(children) == "table" then
        for i = 1, #children do
            if FrameHasLeatrixDungeonArt(children[i], depth + 1) then
                return true
            end
        end
    end
    return false
end

local function IsLeatrixDungeonMapShown()
    local leatrix = _G.LeaMapsLC
    if leatrix and type(leatrix.IsDungeonMapShown) == "function" then
        local ok, shown = pcall(leatrix.IsDungeonMapShown)
        if ok and shown then
            return true
        end
    end
    if not _G.LeaMapsDungeonTooltip then
        return false
    end
    local container = WorldMapFrame and WorldMapFrame.ScrollContainer
    if not container or type(container.GetChildren) ~= "function" then
        return false
    end
    local ok, children = pcall(container.GetChildren, container)
    if not ok or type(children) ~= "table" then
        return false
    end
    for i = 1, #children do
        local child = children[i]
        if child and child.IsShown and child:IsShown()
            and FrameHasLeatrixDungeonArt(child, 0) then
            return true
        end
    end
    return false
end

local function IsLargeMapOverlayShown()
    local container = WorldMapFrame and WorldMapFrame.ScrollContainer
    if not container or type(container.GetChildren) ~= "function"
        or type(container.GetWidth) ~= "function" or type(container.GetHeight) ~= "function" then
        return false
    end
    local width, height = container:GetWidth(), container:GetHeight()
    if not width or not height or width < 1 or height < 1 then
        return false
    end
    local canvas = container.Child
    if not canvas and WorldMapFrame.GetCanvas then
        local ok, value = pcall(WorldMapFrame.GetCanvas, WorldMapFrame)
        if ok then
            canvas = value
        end
    end
    local ok, children = pcall(container.GetChildren, container)
    if not ok or type(children) ~= "table" then
        return false
    end
    for i = 1, #children do
        local child = children[i]
        if child and child ~= canvas and child.IsShown and child:IsShown()
            and type(child.GetWidth) == "function" and type(child.GetHeight) == "function" then
            local childWidth, childHeight = child:GetWidth(), child:GetHeight()
            if childWidth and childHeight
                and childWidth >= width * 0.9 and childHeight >= height * 0.9 then
                -- A full-map frame that takes the mouse is a map drawn over the
                -- world map by a map addon, whatever addon it is.
                local mouse = true
                if type(child.IsMouseEnabled) == "function" then
                    local mouseOk, enabled = pcall(child.IsMouseEnabled, child)
                    mouse = not mouseOk or enabled and true or false
                end
                if mouse then
                    return true
                end
            end
        end
    end
    return false
end

local function IsOverlayDungeonMapShown()
    local view = _G.OpenMapDungeonView
    if view and type(view.IsShown) == "function" then
        local ok, shown = pcall(view.IsShown, view)
        if ok and shown then
            return true
        end
    end
    local journal = _G.ForeverDungeonJournal_NS
    if journal and type(journal.IsWorldMapOverlayAttached) == "function" then
        local ok, attached = pcall(journal.IsWorldMapOverlayAttached)
        if ok and attached then
            return true
        end
    end
    if IsLargeMapOverlayShown() then
        return true
    end
    return IsLeatrixDungeonMapShown()
end

local function IsMapLevelHidden(mapID)
    if ns.GetOption("showWorldMapPins") or not mapID or not (C_Map and C_Map.GetMapInfo) then
        return false
    end
    local info = C_Map.GetMapInfo(mapID)
    local mapTypes = Enum and Enum.UIMapType
    local worldType = mapTypes and mapTypes.World or 1
    local continentType = mapTypes and mapTypes.Continent or 2
    return info and (info.mapType == worldType or info.mapType == continentType) or false
end

local function InvalidateCanvas()
    canvasCache = nil
    canvasCacheName = nil
end

local function AcceptCanvas(frame, name)
    if not frame then
        return nil
    end
    lastStatus.parent = name
    if frame.GetWidth and (frame:GetWidth() or 0) >= 1 then
        canvasCache = frame
        canvasCacheName = name
    end
    return frame
end

local function IsUsableCanvas(frame)
    if not frame or not WorldMapFrame then
        return false
    end
    -- The map art, never the window or the scroll viewport. Those stretch with
    -- the quest-log layout so north-edge pins (A Sacred Burial) vanish unless
    -- the map is maximized.
    if frame == WorldMapFrame then
        return false
    end
    local scroll = WorldMapFrame.ScrollContainer
    if scroll and frame == scroll and scroll.Child then
        return false
    end
    return true
end

local function GetCanvas()
    if canvasCache and canvasCache.GetWidth and (canvasCache:GetWidth() or 0) >= 1 and IsUsableCanvas(canvasCache) then
        lastStatus.parent = canvasCacheName
        return canvasCache
    end
    lastStatus.parent = nil
    if not WorldMapFrame then
        return nil
    end
    if WorldMapFrame.GetCanvas then
        local canvas = WorldMapFrame:GetCanvas()
        if IsUsableCanvas(canvas) then
            return AcceptCanvas(canvas, "WorldMapFrame:GetCanvas")
        end
    end
    local scroll = WorldMapFrame.ScrollContainer
    if scroll then
        if IsUsableCanvas(scroll.Child) then
            return AcceptCanvas(scroll.Child, "ScrollContainer.Child")
        end
        if scroll.GetCanvas then
            local canvas = scroll:GetCanvas()
            if IsUsableCanvas(canvas) then
                return AcceptCanvas(canvas, "ScrollContainer:GetCanvas")
            end
        end
    end
    if IsUsableCanvas(WorldMapDetailFrame) then
        return AcceptCanvas(WorldMapDetailFrame, "WorldMapDetailFrame")
    end
    if IsUsableCanvas(WorldMapButton) then
        return AcceptCanvas(WorldMapButton, "WorldMapButton")
    end
    return nil
end

-- Addon frames must not be children of the map canvas. Adding them changes the
-- canvas child list from addon code, which taints Blizzard's pin placement and
-- blocks its protected calls in combat. Mirror the canvas on an addon clip
-- frame and parent our pins there instead.
--
-- The clip frame stays on UIParent so pins keep their own strata, alpha, and
-- draw order. A 1px watcher child of WorldMapFrame mirrors the map's visibility
-- through OnShow/OnHide, so closing the map hides the pins without reading any
-- map state in combat. The clip frame covers the visible scroll viewport, not
-- the zoomable canvas, so pins stay inside the map window while OpenMap is
-- zoomed or panned.
local function GetPinViewport(canvas)
    local scroll = WorldMapFrame and WorldMapFrame.ScrollContainer
    if scroll and scroll.GetWidth then
        return scroll
    end
    if WorldMapFrame and WorldMapFrame.GetWidth then
        return WorldMapFrame
    end
    return canvas
end

local function GetPinLayer(canvas)
    if not canvas then
        if pinClipFrame then
            pinClipFrame:Hide()
        end
        if pinLayer then
            pinLayer:Hide()
        end
        return nil
    end
    if not pinClipFrame then
        pinClipFrame = CreateFrame("Frame", "ForeverQuestPinsMapPinClip", UIParent)
        pinClipFrame:EnableMouse(false)
        if pinClipFrame.SetClipsChildren then
            pinClipFrame:SetClipsChildren(true)
        end
        if pinClipFrame.SetFrameStrata then
            pinClipFrame:SetFrameStrata("FULLSCREEN_DIALOG")
        end
        if pinClipFrame.SetFrameLevel then
            pinClipFrame:SetFrameLevel(1)
        end
        pinLayer = CreateFrame("Frame", "ForeverQuestPinsMapPinLayer", pinClipFrame)
        pinLayer:EnableMouse(false)
        -- Blizzard's own FrameWatcher uses the same pattern: a child frame that
        -- stays shown so its OnShow/OnHide follow the parent's visibility.
        pinWatcher = CreateFrame("Frame", "ForeverQuestPinsMapPinWatcher", WorldMapFrame or UIParent)
        pinWatcher:EnableMouse(false)
        pinWatcher:SetSize(1, 1)
        pinWatcher:SetAlpha(0)
        pinWatcher:Show()
        pinWatcher:SetScript("OnShow", function()
            -- A map opened in combat stays pinless. Showing here would flash
            -- the pins until the next mapWatch update hides them again.
            if InCombatLockdown and InCombatLockdown() then
                return
            end
            if pinClipFrame then
                pinClipFrame:Show()
            end
            if pinLayer then
                pinLayer:Show()
            end
        end)
        pinWatcher:SetScript("OnHide", function()
            if pinClipFrame then
                pinClipFrame:Hide()
            end
            if pinLayer then
                pinLayer:Hide()
            end
            hoveredPin = nil
            HideGamepadTooltip()
            HideSpawnCloud()
        end)
        pinClipFrame:Show()
        pinLayer:Show()
    end
    local viewport = GetPinViewport(canvas)
    if pinClipViewport ~= viewport then
        pinClipViewport = viewport
        pinClipFrame:ClearAllPoints()
        pinClipFrame:SetAllPoints(viewport)
    end
    local scale = 1
    if canvas.GetEffectiveScale and pinClipFrame.GetEffectiveScale then
        local canvasScale = canvas:GetEffectiveScale()
        local clipScale = pinClipFrame:GetEffectiveScale()
        if canvasScale and clipScale and clipScale > 0 then
            scale = canvasScale / clipScale
        end
    end
    if pinLayerScale ~= scale then
        pinLayerScale = scale
        pinLayer:SetScale(scale)
    end
    if pinLayerCanvas ~= canvas then
        pinLayerCanvas = canvas
        pinLayer:ClearAllPoints()
        pinLayer:SetAllPoints(canvas)
        if pinLayer.SetFrameStrata then
            pinLayer:SetFrameStrata("FULLSCREEN_DIALOG")
        end
        if pinLayer.SetFrameLevel then
            pinLayer:SetFrameLevel(1)
        end
    end
    return pinLayer
end

local function HidePinLayer()
    if pinClipFrame then
        pinClipFrame:Hide()
    end
    if pinLayer then
        pinLayer:Hide()
    end
end

function ns.GetViewedMapID()
    if WorldMapFrame and WorldMapFrame.GetMapID then
        local mapID = WorldMapFrame:GetMapID()
        if mapID then
            return mapID
        end
    end
    if C_Map and C_Map.GetBestMapForUnit then
        return C_Map.GetBestMapForUnit("player")
    end
    return nil
end

-- Project 0-100 coordinates onto the currently viewed UiMapID.
-- Needs C_Map.GetMapRectOnMap for continent / parent maps. If that API is
-- missing, pins only appear when the viewed map equals the quest map.
local function ListedDescendant(ancestorMapID, mapID)
    local getChildren = C_Map and C_Map.GetMapChildrenInfo
    if type(getChildren) ~= "function" then
        return nil
    end
    local children = getChildren(ancestorMapID, nil, true)
    if type(children) ~= "table" then
        return nil
    end
    for i = 1, #children do
        local child = children[i]
        local childID = type(child) == "table" and (child.mapID or child[1]) or child
        if childID == mapID then
            return true
        end
    end
    return false
end

local function IsMapWithinUncached(mapID, ancestorMapID)
    if not mapID or not ancestorMapID then
        return false
    end
    if mapID == ancestorMapID then
        return true
    end
    local getInfo = C_Map and C_Map.GetMapInfo
    if type(getInfo) ~= "function" then
        -- Without map data, keep the old broad projection rather than hiding
        -- every descendant pin.
        return true
    end
    local info = getInfo(mapID)
    if not info then
        return true
    end
    if info.parentMapID == nil then
        -- Older UiMapDetails have no parentMapID. Enumerating the viewed map's
        -- descendants still answers the same question.
        local listed = ListedDescendant(ancestorMapID, mapID)
        if listed == nil then
            return true
        end
        return listed
    end
    local seen = {}
    local current = mapID
    local currentInfo = info
    for _ = 1, 16 do
        if seen[current] then
            return false
        end
        seen[current] = true
        local parent = currentInfo.parentMapID
        if parent == ancestorMapID then
            return true
        end
        if not parent then
            local listed = ListedDescendant(ancestorMapID, mapID)
            if listed == nil then
                return true
            end
            return listed
        end
        if parent == current then
            return false
        end
        if parent == 0 then
            -- A root map cannot be a descendant of the viewed map. Confirm with
            -- the client's descendant list so a partial parent chain that
            -- reports 0 for every map cannot hide valid pins.
            local listed = ListedDescendant(ancestorMapID, mapID)
            if listed == nil then
                return false
            end
            return listed
        end
        current = parent
        currentInfo = getInfo(current)
        if not currentInfo then
            return true
        end
    end
    return false
end

-- The map tree is fixed for the session. One lookup per quest map keeps a
-- continent or zone repaint from walking the same parent chain per coordinate.
local mapWithinCache = {}
local mapWithinCacheAncestor

local function IsMapWithin(mapID, ancestorMapID)
    if not mapID or not ancestorMapID then
        return false
    end
    if mapWithinCacheAncestor ~= ancestorMapID then
        mapWithinCacheAncestor = ancestorMapID
        mapWithinCache = {}
    end
    local cached = mapWithinCache[mapID]
    if cached ~= nil then
        return cached
    end
    cached = IsMapWithinUncached(mapID, ancestorMapID)
    mapWithinCache[mapID] = cached
    return cached
end

local function InsideMap(nx, ny)
    -- Tolerate floating point noise at the map edges.
    return nx and ny and nx >= -0.001 and ny >= -0.001 and nx <= 1.001 and ny <= 1.001
end

function ns.ProjectToViewedMap(questMapID, x, y, viewedMapID)
    local nx, ny = Norm(x, y)
    if not nx or not ny or not questMapID or not viewedMapID then
        return nil, nil
    end
    if IsOpenMapStitched() then
        local u, v = OpenMapAPI.WorldFromMap(questMapID, nx, ny)
        if u and v then
            return OpenMapAPI.MapFromWorld(viewedMapID, u, v)
        end
        return nil, nil
    end
    if questMapID == viewedMapID then
        return nx, ny
    end
    -- Never project a parent map's coordinates down onto the map being viewed.
    -- Viewing a dungeon used to import every continent pin into its small map.
    -- A quest map must be the viewed map or one of its descendants (a dungeon
    -- under the viewed zone, or a zone under the viewed continent).
    if not IsMapWithin(questMapID, viewedMapID) then
        return nil, nil
    end
    if not (C_Map and C_Map.GetMapRectOnMap) then
        return nil, nil
    end
    local minX, maxX, minY, maxY = C_Map.GetMapRectOnMap(questMapID, viewedMapID)
    if not minX or (minX == 0 and maxX == 0 and minY == 0 and maxY == 0) then
        return nil, nil
    end
    local mapX = minX + ((maxX - minX) * nx)
    local mapY = minY + ((maxY - minY) * ny)
    if not InsideMap(mapX, mapY) then
        return nil, nil
    end
    return mapX, mapY
end

local function TrySetAtlas(tex, name)
    if not tex or not tex.SetAtlas or not name then
        return false
    end
    local ok = pcall(function()
        tex:SetAtlas(name, false)
        if tex.SetDrawLayer then
            tex:SetDrawLayer("OVERLAY", 7)
        end
        if tex.SetBlendMode then
            pcall(tex.SetBlendMode, tex, "BLEND")
        end
        if tex.SetDesaturated then
            pcall(tex.SetDesaturated, tex, false)
        end
        if tex.SetVertexColor then
            tex:SetVertexColor(1, 1, 1, 1)
        end
        if tex.SetAlpha then
            tex:SetAlpha(1)
        end
        if tex.SetAllPoints then
            tex:SetAllPoints()
        end
        tex:Show()
    end)
    return ok and true or false
end

local function TrySetTintedAtlas(tex, name, red, green, blue)
    if not tex or not tex.SetDesaturated or not tex.SetVertexColor then
        return false
    end
    if not TrySetAtlas(tex, name) then
        return false
    end
    local ok = pcall(function()
        tex:SetDesaturated(true)
        tex:SetVertexColor(red, green, blue, 1)
    end)
    return ok and true or false
end

local function TrySetFile(tex, path)
    if not tex or not tex.SetTexture or not path then
        return false
    end
    local ok = pcall(function()
        if tex.SetDrawLayer then
            tex:SetDrawLayer("OVERLAY", 7)
        end
        if tex.SetBlendMode then
            pcall(tex.SetBlendMode, tex, "BLEND")
        end
        if tex.SetTexCoord then
            tex:SetTexCoord(0, 1, 0, 1)
        end
        tex:SetTexture(path)
        if tex.SetDesaturated then
            pcall(tex.SetDesaturated, tex, false)
        end
        if tex.SetVertexColor then
            tex:SetVertexColor(1, 1, 1, 1)
        end
        if tex.SetAlpha then
            tex:SetAlpha(1)
        end
        if tex.SetAllPoints then
            tex:SetAllPoints()
        end
        tex:Show()
    end)
    return ok and true or false
end

local function IsRepeatableOnly(pin)
    local quests = pin.quests
    if quests and #quests > 0 then
        for i = 1, #quests do
            local data = quests[i].data
            if not data or not data.repeatable then
                return false
            end
        end
        return true
    end
    return pin.data and pin.data.repeatable or false
end

local function IsInstanceOnly(pin)
    local quests = pin.quests
    if quests and #quests > 0 then
        for i = 1, #quests do
            local quest = quests[i]
            if not ns.IsInstanceQuest(quest.id, quest.data) then
                return false
            end
        end
        return true
    end
    return ns.IsInstanceQuest(pin.questID, pin.data)
end

local function HasClassRestriction(data)
    return data and data.classes and #data.classes > 0
end

local function IsClassOnly(pin)
    local quests = pin.quests
    if quests and #quests > 0 then
        for i = 1, #quests do
            if not HasClassRestriction(quests[i].data) then
                return false
            end
        end
        return true
    end
    return HasClassRestriction(pin.data)
end

local function IsProfessionOnly(pin)
    local quests = pin.quests
    if quests and #quests > 0 then
        for i = 1, #quests do
            local data = quests[i].data
            if not data or not data.requireSkill then
                return false
            end
        end
        return true
    end
    return pin.data and pin.data.requireSkill and true or false
end

local function IsBookOnly(pin)
    if not ns.IsBookQuest then
        return false
    end
    local quests = pin.quests
    if quests and #quests > 0 then
        for i = 1, #quests do
            if not ns.IsBookQuest(quests[i].id) then
                return false
            end
        end
        return true
    end
    return ns.IsBookQuest(pin.questID)
end

local function PlayerClassFile()
    local _, classFile = UnitClass("player")
    if type(classFile) == "string" and classFile ~= "" then
        return classFile
    end
    return nil
end

local function PlayerClassRGB()
    local classFile = PlayerClassFile()
    if not classFile then
        return nil
    end
    if C_ClassColor and C_ClassColor.GetClassColor then
        local color = C_ClassColor.GetClassColor(classFile)
        if color then
            if color.GetRGB then
                return color:GetRGB()
            end
            if color.r then
                return color.r, color.g, color.b
            end
        end
    end
    local colors = RAID_CLASS_COLORS and RAID_CLASS_COLORS[classFile]
    if colors and colors.r then
        return colors.r, colors.g, colors.b
    end
    return nil
end

-- Rogue yellow matches normal quest gold too closely; a 1px dark bang
-- under the class tint reads as a shadowed mark instead.
local function ShowRoguePinShadow(fill, pin)
    if not fill or not pin then
        return false
    end
    if not TrySetTintedAtlas(fill, NORMAL_ICON_ATLAS, 0.06, 0.06, 0.06) then
        return false
    end
    if fill.ClearAllPoints and fill.SetPoint then
        fill:ClearAllPoints()
        fill:SetPoint("TOPLEFT", pin, "TOPLEFT", 1, -1)
        fill:SetPoint("BOTTOMRIGHT", pin, "BOTTOMRIGHT", 1, -1)
    end
    if fill.Show then
        fill:Show()
    end
    return true
end

local function ShowBookPinShadow(fill, pin)
    if not fill or not pin or not fill.SetTexture then
        return false
    end
    local ok = pcall(function()
        if fill.SetDrawLayer then
            fill:SetDrawLayer("ARTWORK", 7)
        end
        if fill.SetBlendMode then
            pcall(fill.SetBlendMode, fill, "BLEND")
        end
        if fill.SetTexture then
            fill:SetTexture(BOOK_ICON_FILE)
        end
        if fill.SetTexCoord then
            fill:SetTexCoord(0, 1, 0, 1)
        end
        if fill.SetDesaturated then
            fill:SetDesaturated(true)
        end
        if fill.SetVertexColor then
            fill:SetVertexColor(0, 0, 0, 0.38)
        end
        if fill.SetAlpha then
            fill:SetAlpha(1)
        end
        if fill.ClearAllPoints and fill.SetPoint then
            fill:ClearAllPoints()
            fill:SetPoint("TOPLEFT", pin, "TOPLEFT", 1, -1)
            fill:SetPoint("BOTTOMRIGHT", pin, "BOTTOMRIGHT", 1, -1)
        end
        fill:Show()
    end)
    return ok and true or false
end

local function EnsurePinTextures(pin)
    if not pin.Fill then
        pin.Fill = pin:CreateTexture(nil, "ARTWORK")
        pin.Fill:SetAllPoints()
    end
    if not pin.Texture then
        pin.Texture = pin:CreateTexture(nil, "OVERLAY")
        pin.Texture:SetAllPoints()
    end
    return pin.Fill, pin.Texture
end

local cloudDots = {}
local cloudOwner

HideSpawnCloud = function()
    for i = 1, #cloudDots do
        cloudDots[i]:Hide()
    end
    cloudOwner = nil
    lastStatus.cloudCount = 0
end

local function GetGamepadTooltip()
    if not gamepadTooltip then
        gamepadTooltip = CreateFrame("GameTooltip", "ForeverQuestPinsGamepadTooltip", UIParent, "GameTooltipTemplate")
        if gamepadTooltip.SetFrameStrata then
            gamepadTooltip:SetFrameStrata("TOOLTIP")
        end
    end
    if gamepadTooltip.SetScale and GameTooltip and GameTooltip.GetScale then
        gamepadTooltip:SetScale(GameTooltip:GetScale())
    end
    return gamepadTooltip
end

HideGamepadTooltip = function()
    if gamepadTooltip then
        gamepadTooltip:Hide()
    end
    gamepadTooltipPin = nil
end

-- The quest chain needs the private tooltip so the game's own tooltip is
-- never re-aligned. It is the same tooltip controller hover already uses.
local function HoverTooltip()
    if not IsGamepadUIEnabled() and IsShiftKeyDown and IsShiftKeyDown() then
        return GetGamepadTooltip()
    end
    return GameTooltip
end

-- Dots live on the clipped map pin frame above the map but below tooltips.
-- Parenting them there keeps a spawn cloud from painting outside the visible
-- map while OpenMap is zoomed or panned; their positions stay in screen units.
local function SpawnCloudDot(index)
    local dot = cloudDots[index]
    if dot then
        return dot
    end
    dot = CreateFrame("Frame", nil, pinClipFrame or UIParent)
    dot:SetFrameStrata("FULLSCREEN_DIALOG")
    dot:SetSize(SPAWN_DOT_SIZE, SPAWN_DOT_SIZE)
    local tex = dot:CreateTexture(nil, "OVERLAY")
    tex:SetAllPoints(dot)
    tex:SetTexture(SPAWN_RING_FILE)
    cloudDots[index] = dot
    return dot
end

local function ShowSpawnCloud(pin)
    HideSpawnCloud()
    if not pin or not ns.GetOption("showSpawnClusters") then
        return
    end
    local points = pin.spawnPoints
    if not points or #points < 2 or not pin.nx or not pin.ny then
        return
    end
    local canvas = GetCanvas()
    if not canvas or not canvas.GetWidth or not canvas.GetHeight or not pin._fqpGetCenter then
        return
    end
    local width, height = canvas:GetWidth(), canvas:GetHeight()
    local centerX, centerY = pin._fqpGetCenter(pin)
    if not width or not height or width < 1 or height < 1 or not centerX or not centerY then
        return
    end
    -- Canvas pixels to UIParent units: the canvas and UIParent may each carry
    -- their own scale.
    local uiScale = UIParent.GetEffectiveScale and UIParent:GetEffectiveScale() or 1
    local canvasScale = canvas.GetEffectiveScale and canvas:GetEffectiveScale() or 1
    local pinScale = pin.GetEffectiveScale and pin:GetEffectiveScale() or 1
    if not uiScale or uiScale <= 0 or not canvasScale or canvasScale <= 0 or not pinScale or pinScale <= 0 then
        return
    end
    centerX, centerY = centerX * pinScale / uiScale, centerY * pinScale / uiScale
    local unitsPerCanvasPixel = canvasScale / uiScale
    local shown = 0
    for i = 1, #points do
        local point = points[i]
        if point.nx and point.ny then
            -- Map y grows downward; screen y grows upward.
            local x = centerX + (point.nx - pin.nx) * width * unitsPerCanvasPixel
            local y = centerY - (point.ny - pin.ny) * height * unitsPerCanvasPixel
            local dot = SpawnCloudDot(i)
            dot:ClearAllPoints()
            dot:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x, y)
            dot:Show()
            shown = shown + 1
        end
    end
    cloudOwner = pin
    lastStatus.cloudCount = shown
end

local function HasForeverNewQuest(pin)
    if not ns.IsForeverNewQuest then
        return false
    end
    local quests = pin.quests
    if quests and #quests > 0 then
        for i = 1, #quests do
            if ns.IsForeverNewQuest(quests[i].id) then
                return true
            end
        end
        return false
    end
    return ns.IsForeverNewQuest(pin.questID)
end

local function PlainYellowArt(pin)
    if pin.icon == "atlas:" .. NORMAL_ICON_ATLAS then
        local info = C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(NORMAL_ICON_ATLAS)
        if info then
            return info.file or info.filename, info.leftTexCoord, info.rightTexCoord, info.topTexCoord,
                info.bottomTexCoord
        end
    elseif pin.icon == "QuestAvailable.tga" then
        return NORMAL_ICON_FILE, 0, 1, 0, 1
    end
    return nil
end

local function ApplyForeverGradient(pin)
    local tex = pin.Texture
    local file, l, r, t, b
    if tex and ns.GetOption("highlightNewQuests") and HasForeverNewQuest(pin) then
        file, l, r, t, b = PlainYellowArt(pin)
    end
    local solid, fade = pin.ForeverSolid, pin.ForeverFade
    if not file or not CreateColor then
        if solid then
            solid:Hide()
            fade:Hide()
        end
        return
    end
    if not solid then
        solid = pin:CreateTexture(nil, "OVERLAY", nil, 7)
        fade = pin:CreateTexture(nil, "OVERLAY", nil, 7)
        pin.ForeverSolid, pin.ForeverFade = solid, fade
        pin.ForeverColors = {
            CreateColor(FOREVER_TINT_R, FOREVER_TINT_G, FOREVER_TINT_B, 1),
            CreateColor(FOREVER_TINT_R, FOREVER_TINT_G, FOREVER_TINT_B, 0),
        }
    end
    -- The icon drops one sublevel so the copy always draws over it.
    tex:SetDrawLayer("OVERLAY", 6)
    local height = pin:GetHeight()
    if not height or height <= 0 then
        height = PIN_SIZE
    end
    local opaque, clear = pin.ForeverColors[1], pin.ForeverColors[2]
    local function slice(piece, from, to, low, high)
        piece:ClearAllPoints()
        piece:SetPoint("BOTTOMLEFT", pin, "BOTTOMLEFT", 0, height * from)
        piece:SetPoint("BOTTOMRIGHT", pin, "BOTTOMRIGHT", 0, height * from)
        piece:SetHeight(height * (to - from))
        piece:SetTexture(file)
        piece:SetTexCoord(l, r, b + (t - b) * to, b + (t - b) * from)
        piece:SetDesaturated(true)
        piece:SetGradient("VERTICAL", low, high)
        piece:Show()
    end
    slice(solid, 0, FOREVER_SOLID, opaque, opaque)
    slice(fade, FOREVER_SOLID, FOREVER_FADE, opaque, clear)
end

local function PaintPinIcon(pin)
    local fill, tex = EnsurePinTextures(pin)
    if not tex then
        lastStatus.icon = "none"
        pin.icon = "none"
        return
    end
    if fill then
        if fill.SetAllPoints then
            fill:SetAllPoints()
        end
        if fill.Hide then
            fill:Hide()
        end
    end
    if tex.Hide then
        tex:Hide()
    end
    -- Priority: instance > class > profession > book > repeatable > normal.
    -- Uniform stacks use their type; mixed stacks stay yellow.
    local instanceQuest = IsInstanceOnly(pin)
    local classQuest = not instanceQuest and IsClassOnly(pin)
    local profession = not instanceQuest and not classQuest and IsProfessionOnly(pin)
    local bookQuest = not instanceQuest and not classQuest and not profession
        and ns.GetOption("showBookIcon") and IsBookOnly(pin)
    local repeatable = not instanceQuest and not classQuest and not profession
        and not bookQuest and IsRepeatableOnly(pin)
    local fallbackFile = NORMAL_ICON_FILE
    local fallbackName = "QuestAvailable.tga"
    if instanceQuest then
        fallbackFile = INSTANCE_ICON_FILE
        fallbackName = "QuestAttunement.tga"
    elseif repeatable then
        fallbackFile = REPEATABLE_ICON_FILE
        fallbackName = "QuestRepeatable.tga"
    end

    local hasFallback = false
    if instanceQuest then
        if TrySetTintedAtlas(tex, NORMAL_ICON_ATLAS, 1.00, 0.32, 0.08) then
            pin.icon = "atlas:" .. NORMAL_ICON_ATLAS .. ":orange" .. (hasFallback and "+fallback" or "")
            lastStatus.icon = pin.icon
            return
        end
        if TrySetFile(tex, fallbackFile) then
            pin.icon = fallbackName
            lastStatus.icon = pin.icon
            return
        end
        if TrySetAtlas(tex, NORMAL_ICON_ATLAS) then
            pin.icon = "atlas:" .. NORMAL_ICON_ATLAS
            lastStatus.icon = pin.icon
            return
        end
    elseif classQuest then
        local r, g, b = PlayerClassRGB()
        local painted = false
        if r and TrySetTintedAtlas(tex, NORMAL_ICON_ATLAS, r, g, b) then
            pin.icon = "atlas:" .. NORMAL_ICON_ATLAS .. ":class" .. (hasFallback and "+fallback" or "")
            painted = true
        elseif TrySetAtlas(tex, NORMAL_ICON_ATLAS) then
            pin.icon = "atlas:" .. NORMAL_ICON_ATLAS
            painted = true
        elseif TrySetFile(tex, fallbackFile) then
            pin.icon = fallbackName
            painted = true
        end
        if painted then
            if PlayerClassFile() == "ROGUE" and ShowRoguePinShadow(fill, pin) then
                pin.icon = pin.icon .. "+shadow"
            end
            lastStatus.icon = pin.icon
            return
        end
    elseif profession then
        if TrySetTintedAtlas(tex, NORMAL_ICON_ATLAS, PROFESSION_PIN_R, PROFESSION_PIN_G, PROFESSION_PIN_B) then
            pin.icon = "atlas:" .. NORMAL_ICON_ATLAS .. ":copper" .. (hasFallback and "+fallback" or "")
            lastStatus.icon = pin.icon
            return
        end
        if TrySetAtlas(tex, NORMAL_ICON_ATLAS) then
            pin.icon = "atlas:" .. NORMAL_ICON_ATLAS
            lastStatus.icon = pin.icon
            return
        end
        if TrySetFile(tex, fallbackFile) then
            pin.icon = fallbackName
            lastStatus.icon = pin.icon
            return
        end
    elseif bookQuest then
        if TrySetFile(tex, BOOK_ICON_FILE) then
            ShowBookPinShadow(fill, pin)
            pin.icon = BOOK_ICON_FILE
            lastStatus.icon = pin.icon
            return
        end
        if TrySetAtlas(tex, NORMAL_ICON_ATLAS) then
            pin.icon = "atlas:" .. NORMAL_ICON_ATLAS
            lastStatus.icon = pin.icon
            return
        end
        if TrySetFile(tex, fallbackFile) then
            pin.icon = fallbackName
            lastStatus.icon = pin.icon
            return
        end
    elseif repeatable then
        if TrySetTintedAtlas(tex, NORMAL_ICON_ATLAS, 0.12, 0.72, 1.00) then
            pin.icon = "atlas:" .. NORMAL_ICON_ATLAS .. ":blue" .. (hasFallback and "+fallback" or "")
            lastStatus.icon = pin.icon
            return
        end
        if TrySetFile(tex, fallbackFile) then
            pin.icon = fallbackName
            lastStatus.icon = pin.icon
            return
        end
        if TrySetAtlas(tex, REPEATABLE_ICON_ATLAS) then
            pin.icon = "atlas:" .. REPEATABLE_ICON_ATLAS
            lastStatus.icon = pin.icon
            return
        end
    else
        if TrySetAtlas(tex, NORMAL_ICON_ATLAS) then
            pin.icon = "atlas:" .. NORMAL_ICON_ATLAS .. (hasFallback and "+fallback" or "")
            lastStatus.icon = pin.icon
            return
        end
        if TrySetFile(tex, fallbackFile) then
            pin.icon = fallbackName
            lastStatus.icon = pin.icon
            return
        end
    end
    pin.icon = "none"
    lastStatus.icon = "none"
end

local function SetPinTexture(pin)
    PaintPinIcon(pin)
    ApplyForeverGradient(pin)
end

local function ReleasePin(pin)
    if cloudOwner == pin then
        HideSpawnCloud()
    end
    pin:Hide()
    pin:ClearAllPoints()
    -- Keep released pins off Blizzard's canvas. The canvas creates its own pins
    -- when the map opens, and addon frames left in its child list can taint
    -- that work, which blocks SetPassThroughButtons in combat.
    pin:SetParent(UIParent)
    pin.questID = nil
    pin.data = nil
    pin.reason = nil
    pin.nx = nil
    pin.ny = nil
    pin.attNx = nil
    pin.attNy = nil
    pin.live = nil
    pin.liveQuestID = nil
    pin.liveQuestGiver = nil
    pin.titleReady = nil
    pin.quests = nil
    pin.icon = nil
    pin.spawnPoints = nil
    pin.spawnCount = nil
    pin.anchor = nil
    pin._fqpVisualSignature = nil
    pool[#pool + 1] = pin
end

function MapPins:CancelPendingRefresh()
    refreshGeneration = refreshGeneration + 1
    refreshJob = nil
end

-- A sliced paint owns the map it started on. A reprojection cannot finish it,
-- so callers cancel it and repaint instead.
function MapPins:IsRefreshingOtherMap(mapID)
    return refreshJob ~= nil and refreshJob.mapID ~= mapID
end

function MapPins:Clear()
    self:CancelPendingRefresh()
    if InCombatLockdown and InCombatLockdown() then
        return false
    end
    HideSpawnCloud()
    if hoveredPin then
        hoveredPin = nil
    end
    HideGamepadTooltip()
    for i = 1, #active do
        ReleasePin(active[i])
    end
    wipe(active)
    lastStatus.count = 0
    lastStatus.paintedIDs = {}
    return true
end

local function QuestGiverID(data)
    if not data then
        return nil
    end
    if data.qg then
        return data.qg
    end
    if data.qgs then
        return data.qgs[1]
    end
    return nil
end

local function QuestLineText(questID)
    local title = ns.GetQuestTitle(questID)
    local level = ns.GetQuestDifficultyLevel and ns.GetQuestDifficultyLevel(questID)
    if title and level then
        return ("[%d] %s"):format(level, title), level
    end
    return title, level
end

-- A mixed stack stays yellow, so name the repeatable quest in its tooltip.
local function PinQuestLine(quest, stacked)
    local text, level = QuestLineText(quest.id)
    if text and stacked then
        local data = quest.data or (ns.Quests and ns.Quests[quest.id])
        if data and data.repeatable then
            text = text .. " " .. L["(Repeatable)"]
        end
    end
    return text, level
end

local function QuestLineColor(level)
    if ns.GetQuestDifficultyRGB then
        return ns.GetQuestDifficultyRGB(level)
    end
    return 1, 0.82, 0
end

local function PinTrackingEnabled()
    if ns.GetOption("enablePinTracking") == false then return false end
    if ns.GetOption("trackOnWorldMaps") then return true end
    local mapID = ns.GetViewedMapID()
    local info = mapID and C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(mapID)
    if not info or not info.mapType then return false end
    local types = Enum and Enum.UIMapType
    return info.mapType ~= (types and types.World or 1)
        and info.mapType ~= (types and types.Continent or 2)
end

-- Shift-click hiding works on every map. Tracking clicks stay limited to maps
-- where tracking is enabled, so a plain click never turns into a failed track.
local function PinClicksEnabled()
    return PinTrackingEnabled() or shiftClickArmed
end

local function SyncPinClicks()
    local enabled = PinClicksEnabled()
    for i = 1, #active do
        local pin = active[i]
        if pin.SetMouseClickEnabled then
            pin:SetMouseClickEnabled(enabled)
        end
    end
end

-- Chain lines come from the QuestieDB title so a long chain does not ask
-- the client to load every quest in it.
local function ChainTitle(questID)
    return ns.GetQuestTitle(questID, true)
        or L["Quest %d (title unavailable)"]:format(questID)
end

local function AddChainQuest(tooltip, questID, indent)
    local r, g, b = 1, 1, 1
    if ns.IsQuestFlaggedCompleted and ns.IsQuestFlaggedCompleted(questID) then
        r, g, b = 0.62, 0.62, 0.62
    elseif ns.IsOnQuest and ns.IsOnQuest(questID) then
        r, g, b = 1, 0.82, 0
    end
    -- Deeper steps stop indenting once the chain is long, so the lines fit.
    tooltip:AddLine(string.rep("  ", math.min(indent, 8)) .. ChainTitle(questID), r, g, b)
end

local CHAIN_LINE_LIMIT = 30

-- Collects the listable lines for one quest: the quests it needs, then the
-- quests that follow. Entries whose title is already on the tooltip are
-- dropped, so another ID of the same repeatable quest is not listed twice.
-- Returns nil when nothing is left to show.
local function ChainSections(chain, questID, shownTitles)
    local sections = {}
    local function Add(label, ids, indents, isChain)
        if not ids then
            return
        end
        local entries = {}
        for i = 1, #ids do
            local title = ChainTitle(ids[i])
            if not shownTitles[title] then
                shownTitles[title] = true
                entries[#entries + 1] = { id = ids[i], indent = indents and indents[i] or 1 }
            end
        end
        if #entries > 0 then
            sections[#sections + 1] = { label = label, entries = entries, isChain = isChain }
        end
    end
    local required, optional = chain.Prerequisites(questID)
    Add(L["Requires:"], required)
    Add(L["Requires one of:"], optional)
    local after, cut = chain.After(questID)
    if #after > 0 then
        local ids, indents = {}, {}
        for i = 1, #after do
            ids[i], indents[i] = after[i].id, after[i].indent + 1
        end
        Add(L["Quest chain:"], ids, indents, true)
    end
    if #sections == 0 then
        return nil
    end
    return sections, cut
end

-- Lists each quest's prerequisites and the chain that follows it, within
-- CHAIN_LINE_LIMIT lines across every quest on the pin. Returns whether the
-- expanded tooltip has anything to add.
local function AddQuestChains(tooltip, quests, expanded)
    local chain = ns.QuestChain
    if not chain then
        return false
    end
    local shownTitles = {}
    for i = 1, #quests do
        local title = ns.GetQuestTitle(quests[i].id, true)
        if title then
            shownTitles[title] = true
        end
    end
    local linesLeft, hasContent = CHAIN_LINE_LIMIT, false
    for i = 1, #quests do
        local questID = quests[i].id
        local sections, cut = ChainSections(chain, questID, shownTitles)
        if sections then
            hasContent = true
            if expanded and linesLeft > 0 then
                tooltip:AddLine(" ")
                -- On a stacked pin the hovered quest heads its block in
                -- yellow and carries the level, since there is no other
                -- header. A single-quest pin names it inside the chain instead.
                if #quests > 1 then
                    tooltip:AddLine(PinQuestLine(quests[i], false) or ChainTitle(questID), 1, 0.82, 0)
                end
                local more = false
                for s = 1, #sections do
                    local section = sections[s]
                    local shown = math.min(#section.entries, linesLeft)
                    if shown > 0 then
                        tooltip:AddLine(section.label, 0.62, 0.62, 0.62)
                        if section.isChain and #quests == 1 then
                            tooltip:AddLine(ChainTitle(questID), 1, 0.82, 0)
                        end
                        for e = 1, shown do
                            AddChainQuest(tooltip, section.entries[e].id, section.entries[e].indent)
                        end
                        linesLeft = linesLeft - shown
                        if shown < #section.entries or (section.isChain and cut) then
                            more = true
                        end
                    elseif section.isChain and cut then
                        more = true
                    end
                end
                if more then
                    tooltip:AddLine(L["  (more quests not shown)"], 0.62, 0.62, 0.62)
                end
            end
        end
    end
    return hasContent
end

-- The game's tooltip centres its lines, which hides the indentation of
-- deeper chain quests. The chain therefore renders on the addon's own
-- tooltip, whose text is the only text this addon re-aligns.
local privateTooltipAligned = false

local function SetTooltipJustify(tooltip, justify)
    local prefix = tooltip:GetName() .. "TextLeft"
    for i = 1, 60 do
        local text = _G[prefix .. i]
        if not text then
            return
        end
        text:SetJustifyH(justify)
    end
end

local function ShowTooltip(pin, tooltip)
    if not pin.questID and not (pin.quests and pin.quests[1]) then
        return
    end
    tooltip = tooltip or GameTooltip
    if tooltip == gamepadTooltip then
        gamepadTooltipPin = pin
    end
    hoveredPin = pin
    ShowSpawnCloud(pin)
    local quests = pin.quests
    if not quests or #quests == 0 then
        quests = { { id = pin.questID, data = pin.data, reason = pin.reason } }
    end
    for i = 1, #quests do
        ns.PrefetchQuestInfo(quests[i].id, quests[i].data)
    end
    tooltip:SetOwner(pin, "ANCHOR_RIGHT")
    local debugOn = ns.GetOption("debug")
    local stacked = #quests > 1
    local primaryText, primaryLevel = PinQuestLine(quests[1], stacked)
    local pr, pg, pb = QuestLineColor(primaryLevel)
    -- The tooltip shows only level and title, so quests that render the same
    -- line are indistinguishable to the player. List that text once.
    local shownText = {}
    if primaryText then
        shownText[primaryText] = true
        tooltip:SetText(primaryText, pr, pg, pb)
    elseif debugOn then
        tooltip:SetText(L["Quest "] .. tostring(quests[1].id), 1, 0.82, 0)
    else
        tooltip:SetText(L["Quest"], 1, 0.82, 0)
    end
    for i = 2, #quests do
        local extraText, extraLevel = PinQuestLine(quests[i], stacked)
        if extraText then
            if not shownText[extraText] then
                shownText[extraText] = true
                local r, g, b = QuestLineColor(extraLevel)
                tooltip:AddLine(extraText, r, g, b)
            end
        elseif debugOn then
            tooltip:AddLine(L["Quest "] .. tostring(quests[i].id), 1, 0.82, 0)
        end
    end
    local breadcrumbs = 0
    for i = 1, #quests do
        local data = quests[i].data or (ns.Quests and ns.Quests[quests[i].id])
        if data and data.isBreadcrumb then
            breadcrumbs = breadcrumbs + 1
        end
    end
    if breadcrumbs > 0 then
        local note = breadcrumbs == #quests and L["Breadcrumb quest"]
            or L["Includes a breadcrumb quest"]
        tooltip:AddLine(note, 0.62, 0.62, 0.62)
    end
    local qg = QuestGiverID(quests[1].data or pin.data)
    local npcName = qg and ns.GetNPCName(qg) or nil
    if npcName then
        tooltip:AddLine(npcName, 1, 1, 1)
    elseif debugOn and qg then
        tooltip:AddLine(L["Quest giver NPC "] .. tostring(qg), 0.8, 0.8, 0.8)
    end
    if pin.spawnCount and pin.spawnCount > 1 then
        tooltip:AddLine((L["%d possible spawn locations"]):format(pin.spawnCount), 0.8, 0.8, 0.8)
    end
    -- Controller UI has no Shift key, so its tooltip shows neither the chain
    -- nor the hint.
    local showChain = not IsGamepadUIEnabled() and ns.GetOption("showQuestChain") ~= false
    local expanded = showChain and (IsShiftKeyDown and IsShiftKeyDown() or false)
    if showChain and AddQuestChains(tooltip, quests, expanded) and not expanded then
        tooltip:AddLine(L["Hold Shift to see the quest chain."], 0.7, 0.7, 0.7)
    end
    if debugOn then
        tooltip:AddLine(" ")
        tooltip:AddLine("Debug", 0.4, 0.8, 1)
        for i = 1, #quests do
            tooltip:AddLine("Quest ID: " .. tostring(quests[i].id), 0.6, 0.8, 1)
        end
        if qg then
            tooltip:AddLine("NPC ID: " .. tostring(qg), 0.6, 0.8, 1)
        end
        tooltip:AddLine("reason: " .. tostring(pin.reason or "?"), 0.6, 0.8, 1)
        tooltip:AddLine("parent: " .. tostring(lastStatus.parent or "?"), 0.6, 0.8, 1)
        tooltip:AddLine("icon: " .. tostring(pin.icon or "?"), 0.6, 0.8, 1)
        tooltip:AddLine("spawn points: " .. tostring(pin.spawnCount or 0), 0.6, 0.8, 1)
        if pin.live then
            tooltip:AddLine("position: live NPC", 0.6, 0.8, 1)
        end
        local data = pin.data
        if data then
            for _, entry in ipairs({
                { "sourceQuestGroup", data.sourceQuestGroup },
                { "sourceQuestSingle", data.sourceQuestSingle },
                { "sourceQuests", data.sourceQuests },
            }) do
                local list = entry[2]
                if list and #list > 0 then
                    local parts = {}
                    for i = 1, #list do
                        parts[i] = tostring(list[i])
                    end
                    tooltip:AddLine(entry[1] .. ": " .. table.concat(parts, ", "), 0.6, 0.8, 1)
                end
            end
            if data.faction then
                tooltip:AddLine("faction: " .. tostring(data.faction), 0.6, 0.8, 1)
            end
            if data.minLevel then
                tooltip:AddLine("minLevel: " .. tostring(data.minLevel), 0.6, 0.8, 1)
            end
            tooltip:AddLine(("map %s @ %.1f, %.1f"):format(tostring(data.mapID), data.x or 0, data.y or 0), 0.6, 0.8, 1)
        end
        if pin.nx and pin.ny then
            tooltip:AddLine(("normalized %.3f, %.3f"):format(pin.nx, pin.ny), 0.6, 0.8, 1)
        end
    end
    if PinTrackingEnabled() then
        tooltip:AddLine(L["Click to track this quest start."], 1, 1, 1)
    end
    tooltip:AddLine(L["Shift-click to hide this marker."], 0.7, 0.7, 0.7)
    tooltip:Show()
    -- Only undo the alignment after the chain set it, so controller hover,
    -- which never shows the chain, leaves the tooltip alone.
    if tooltip == gamepadTooltip and (expanded or privateTooltipAligned) then
        privateTooltipAligned = expanded
        SetTooltipJustify(tooltip, expanded and "LEFT" or "CENTER")
    end
end

local function FindPinAtCursor(cursorX, cursorY, normalized)
    if not cursorX or not cursorY then
        return nil
    end
    local canvas = normalized and GetCanvas() or nil
    if normalized and (not canvas or not canvas.GetWidth or not canvas.GetHeight) then
        return nil
    end
    local closestPin, closestDistance
    for i = 1, #active do
        local pin = active[i]
        local getCenter = pin._fqpGetCenter
        if getCenter and pin.IsShown and pin:IsShown() and pin.questID then
            local pinX, pinY
            local radiusX, radiusY
            if normalized and pin.nx and pin.ny then
                pinX = (pin.nx - cursorX) * canvas:GetWidth()
                pinY = (pin.ny - cursorY) * canvas:GetHeight()
                local scale = pin.GetScale and pin:GetScale() or 1
                radiusX = (pin.GetWidth and pin:GetWidth() or PIN_SIZE) * scale * 0.5
                radiusY = (pin.GetHeight and pin:GetHeight() or PIN_SIZE) * scale * 0.5
            else
                local centerX, centerY = getCenter(pin)
                pinX, pinY = centerX and centerX - cursorX, centerY and centerY - cursorY
                radiusX, radiusY = math.sqrt(GAMEPAD_PIN_DISTANCE_SQUARED), math.sqrt(GAMEPAD_PIN_DISTANCE_SQUARED)
            end
            if pinX and pinY and radiusX and radiusY then
                local distance = pinX * pinX + pinY * pinY
                if math.abs(pinX) <= radiusX and math.abs(pinY) <= radiusY
                    and (not closestDistance or distance < closestDistance) then
                    closestPin, closestDistance = pin, distance
                end
            end
        end
    end
    return closestPin
end

local function UpdateActiveCursorInput()
    if not IsGamepadUIEnabled() then
        activeCursorInput = "mouse"
        return
    end
    local mouseX, mouseY
    if GetCursorPosition then
        mouseX, mouseY = GetCursorPosition()
    end
    local mouseMoved = mouseX and mouseY and (mouseX ~= lastMouseX or mouseY ~= lastMouseY)
    local buttonDown = IsMouseButtonDown and (IsMouseButtonDown("LeftButton") or IsMouseButtonDown("RightButton"))
    lastMouseX, lastMouseY = mouseX, mouseY
    if SoftCursor and SoftCursor.IsMoving and SoftCursor:IsMoving() then
        activeCursorInput = "gamepad"
    elseif mouseMoved and buttonDown then
        activeCursorInput = "gamepad"
    elseif mouseMoved then
        activeCursorInput = "mouse"
    end
end

function MapPins:FindGamepadCursorPin()
    local scroll = WorldMapFrame and WorldMapFrame.ScrollContainer
    -- This is the same map-relative cursor used by Blizzard and Leatrix Maps.
    if WorldMapFrame and WorldMapFrame.GetNormalizedGamepadCursorPosition then
        local cursorX, cursorY = WorldMapFrame:GetNormalizedGamepadCursorPosition()
        if cursorX ~= nil and cursorY ~= nil then
            return FindPinAtCursor(cursorX, cursorY, true)
        end
    end
    if scroll and scroll.GetNormalizedGamepadCursorPosition then
        local cursorX, cursorY = scroll:GetNormalizedGamepadCursorPosition()
        if cursorX ~= nil and cursorY ~= nil then
            return FindPinAtCursor(cursorX, cursorY, true)
        end
    end
    -- Older clients may expose only screen coordinates through SoftCursor.
    if not (SoftCursor and SoftCursor.IsShown and SoftCursor:IsShown()) then
        return nil
    end
    local cursorX, cursorY
    if SoftCursor.GetCenter then
        cursorX, cursorY = SoftCursor:GetCenter()
    end
    if (not cursorX or not cursorY) and scroll and scroll.GetGamepadCursorPosition then
        cursorX, cursorY = scroll:GetGamepadCursorPosition()
    end
    return FindPinAtCursor(cursorX, cursorY, false)
end

function MapPins:FindMouseCursorPin()
    local scroll = WorldMapFrame and WorldMapFrame.ScrollContainer
    if not (WorldMapFrame and WorldMapFrame.GetNormalizedCursorPosition
        and scroll and scroll.IsMouseOver and scroll:IsMouseOver()) then
        return nil
    end
    local cursorX, cursorY = WorldMapFrame:GetNormalizedCursorPosition()
    return FindPinAtCursor(cursorX, cursorY, true)
end

function MapPins:UpdateGamepadHover()
    UpdateActiveCursorInput()
    local gamepadPin = MapPins:FindGamepadCursorPin()
    local mousePin = MapPins:FindMouseCursorPin()
    local pin
    if activeCursorInput == "gamepad" then
        pin = gamepadPin
    else
        pin = mousePin or gamepadPin
    end
    if pin == hoveredPin then
        if pin and IsGamepadUIEnabled() and gamepadTooltipPin ~= pin then
            ShowTooltip(pin, GetGamepadTooltip())
        end
        return
    end
    HideSpawnCloud()
    if hoveredPin then
        HideGamepadTooltip()
    end
    hoveredPin = pin
    if pin then
        ShowTooltip(pin, GetGamepadTooltip())
    end
end

local function PinQuestIDs(pin)
    local ids = {}
    local quests = pin.quests
    if quests and #quests > 0 then
        for i = 1, #quests do
            ids[#ids + 1] = quests[i].id
        end
    elseif pin.questID then
        ids[1] = pin.questID
    end
    return ids
end

local function HidePinQuests(pin)
    local count = ns.HideQuests(PinQuestIDs(pin))
    if hoveredPin == pin then
        hoveredPin = nil
    end
    HideSpawnCloud()
    GameTooltip:Hide()
    HideGamepadTooltip()
    if count > 0 then
        -- Refresh is deferred in combat; hide now so the marker cannot be clicked again.
        pin:Hide()
        print((L["|cffffd100Forever Quest Pins:|r Hid %d quest(s). Use Reset hidden quest pins in options or /fqp unhide to restore."]):format(count))
    end
end

local function OnPinClick(pin, shiftDown)
    if shiftDown == nil then
        shiftDown = IsShiftKeyDown and IsShiftKeyDown() or false
    end
    if shiftDown then
        HidePinQuests(pin)
        return
    end
    if not PinTrackingEnabled() then
        return
    end
    local data = pin.data
    if pin.anchor and data then
        data = {}
        for key, value in pairs(pin.data) do
            data[key] = value
        end
        data.mapID = pin.anchor.mapID
        data.x = pin.anchor.x
        data.y = pin.anchor.y
    end
    ns.TrackQuest(pin.questID, data)
end

function MapPins:OnTitleLoaded(questID)
    if not hoveredPin then
        return
    end
    if hoveredPin.questID == questID then
        ShowTooltip(hoveredPin, HoverTooltip())
        return
    end
    local quests = hoveredPin.quests
    if quests then
        for i = 1, #quests do
            if quests[i].id == questID then
                ShowTooltip(hoveredPin, HoverTooltip())
                return
            end
        end
    end
end

local function IsNormalized(x, y)
    return x and y and x >= 0 and y >= 0 and x <= 1 and y <= 1 and not (x == 0 and y == 0)
end

local function GetCanvasScale(parent)
    if WorldMapFrame and WorldMapFrame.GetCanvasScale then
        local scale = WorldMapFrame:GetCanvasScale()
        if type(scale) == "number" and scale > 0 then
            return scale
        end
    end
    if parent and parent.GetScale then
        local scale = parent:GetScale()
        if type(scale) == "number" and scale > 0 then
            return scale
        end
    end
    return 1
end

local function GetPinSize(pin)
    local scale = ns.GetOption("iconScale") or 100
    if pin and IsBookOnly(pin) then
        scale = ns.GetOption("bookIconScale") or 75
    end
    return PIN_SIZE * scale / 100
end

local function CanvasOffsets(parent, nx, ny)
    if not parent or not nx or not ny or not parent.GetWidth then
        return nil, nil
    end
    local width = parent:GetWidth()
    local height = parent:GetHeight()
    if not width or not height or width < 1 or height < 1 then
        return nil, nil
    end
    return width * nx, -height * ny
end

local function MapPinLevel()
    if not (WorldMapFrame and WorldMapFrame.GetPinFrameLevelsManager) then
        return nil
    end
    local manager = WorldMapFrame:GetPinFrameLevelsManager()
    if not (manager and manager.GetValidFrameLevel) then
        return nil
    end
    local ok, level = pcall(manager.GetValidFrameLevel, manager, "PIN_FRAME_LEVEL_AREA_POI")
    if ok and type(level) == "number" then
        return level
    end
    return nil
end

local function RaisePin(pin, parent)
    parent = parent or pin:GetParent()
    local mapPin = pin.UseFrameLevelType ~= nil
    if mapPin then
        pcall(pin.UseFrameLevelType, pin, "PIN_FRAME_LEVEL_AREA_POI")
    end
    local base = 0
    if parent and parent.GetFrameLevel then
        base = parent:GetFrameLevel() or 0
    end
    -- Map detail layers sit well above the canvas default; +20 was under the art
    -- so some bangs disappeared depending on zoom/layer order.
    local artLevel = IsOpenMapStitched() and OpenMapAPI.ArtTopLevel and OpenMapAPI.ArtTopLevel() or 0
    local level = math.max(base + 400, (artLevel or 0) + 1)
    if not mapPin then
        -- The map's overlays are pins at frame levels from 2000, and the
        -- discovered-area terrain is PIN_FRAME_LEVEL_MAP_EXPLORATION. Acquired
        -- pins get that level from ApplyFrameLevel; frames we create need it to
        -- stay above the art.
        level = math.max(level, MapPinLevel() or 0)
    end
    pin:SetFrameLevel(level)
    -- Keep the pin on the canvas strata. HIGH pulled pins out of the map child
    -- and they stopped compositing on Forever's world map.
    if pin.SetFrameStrata and parent and parent.GetFrameStrata then
        local strata = parent:GetFrameStrata()
        if strata then
            pcall(pin.SetFrameStrata, pin, strata)
        end
    end
end

local function ApplyPinPoint(pin, parent, deferShow)
    if pin.GetParent and pin:GetParent() == pinLayer then
        parent = pinLayerCanvas
    end
    parent = parent or pin:GetParent() or GetCanvas()
    if parent == pinLayer then
        parent = pinLayerCanvas
    end
    local ox, oy = CanvasOffsets(parent, pin.nx, pin.ny)
    if not ox then
        return false
    end
    local layer = GetPinLayer(parent) or parent
    if pin.GetParent and pin:GetParent() ~= layer then
        pin:SetParent(layer)
    end
    -- Match MapCanvas ApplyPinPosition: pin scale counters canvas zoom so the
    -- bang stays PIN_SIZE on screen in both windowed and maximized layouts.
    local canvasScale = GetCanvasScale(parent)
    local pinSize = GetPinSize(pin)
    if pin.placedParent == parent and pin.placedLayer == layer
        and pin.placedX == ox and pin.placedY == oy
        and pin.placedScale == canvasScale and pin.placedSize == pinSize then
        return true
    end
    pin.placedParent, pin.placedLayer = parent, layer
    pin.placedX, pin.placedY = ox, oy
    pin.placedScale, pin.placedSize = canvasScale, pinSize
    if pin.SetIgnoreParentScale then
        pin:SetIgnoreParentScale(false)
    end
    pin:SetScale(1 / canvasScale)
    pin:SetSize(pinSize, pinSize)
    local pinScale = pin.GetScale and pin:GetScale() or 1
    if not pinScale or pinScale == 0 then
        pinScale = 1
    end
    RaisePin(pin, layer)
    pin:SetAlpha(1)
    pin:ClearAllPoints()
    pin:SetPoint("CENTER", layer, "TOPLEFT", ox / pinScale, oy / pinScale)
    if not deferShow then
        pin:Show()
    end
    pinMoves = pinMoves + 1
    return true
end

function MapPins:RepositionAll()
    local canvas = GetCanvas()
    for i = 1, #active do
        ApplyPinPoint(active[i], canvas)
    end
end

ReprojectStitchedPins = function(mapID)
    local oldMap = lastStatus.viewedMap
    if not oldMap or not mapID then return false end
    -- Nothing to reproject; let the caller paint the new map instead.
    if #active == 0 then return false end
    if oldMap == mapID then return true end
    local u, v = OpenMapAPI.WorldFromMap(oldMap, 0.5, 0.5)
    if not u or not v or not OpenMapAPI.MapFromWorld(mapID, u, v) then return false end
    local function project(x, y)
        local u, v = OpenMapAPI.WorldFromMap(oldMap, x, y)
        if u and v then return OpenMapAPI.MapFromWorld(mapID, u, v) end
    end
    HideSpawnCloud()
    for i = 1, #active do
        local pin = active[i]
        pin.nx, pin.ny = project(pin.attNx, pin.attNy)
        pin.attNx, pin.attNy = pin.nx, pin.ny
        pin.live = nil
        pin.liveQuestID = nil
        pin.liveQuestGiver = nil
        if pin.SetMouseClickEnabled then pin:SetMouseClickEnabled(PinClicksEnabled()) end
        for _, point in ipairs(pin.spawnPoints or {}) do
            point.nx, point.ny = project(point.nx, point.ny)
        end
    end
    lastStatus.viewedMap = mapID
    MapPins:RepositionAll()
    return true
end

local function AcquirePin(parent)
    -- Never call WorldMapFrame:AcquirePin or parent our frames to the canvas.
    -- Both paths write shared Blizzard state from addon code, which taints the
    -- canvas pin placement. Our frames live on the addon layer instead.
    local canvas = parent or GetCanvas()
    local layer = GetPinLayer(canvas) or canvas
    local pin = table.remove(pool)
    if not pin then
        pin = CreateFrame("Button", nil, layer)
        pin:RegisterForClicks("LeftButtonUp")
        if pin.EnableMouse then
            pin:EnableMouse(true)
        end
        EnsurePinTextures(pin)
        pin:SetScript("OnClick", ForeverQuestPinsMapPinMixin.OnClick)
        pin:SetScript("OnEnter", ForeverQuestPinsMapPinMixin.OnMouseEnter)
        pin:SetScript("OnLeave", ForeverQuestPinsMapPinMixin.OnMouseLeave)
    end
    if not pin._fqpGetCenter then
        pin._fqpGetCenter = pin.GetCenter
    end
    pin:SetParent(layer)
    pin:Hide()
    if pin.EnableMouse then
        pin:EnableMouse(true)
        pin:SetMouseClickEnabled(PinClicksEnabled())
    end
    pin.placedParent = nil
    pin.placedLayer = nil
    if pin.SetIgnoreParentScale then
        pin:SetIgnoreParentScale(false)
    end
    pin:SetScale(1)
    local pinSize = GetPinSize()
    pin:SetSize(pinSize, pinSize)
    RaisePin(pin, layer)
    return pin
end

ForeverQuestPinsMapPinMixin = {}

function ForeverQuestPinsMapPinMixin:OnClick(button)
    if button ~= "LeftButton" then
        return
    end
    local shiftDown = IsShiftKeyDown and IsShiftKeyDown() or false
    if not shiftDown and not PinTrackingEnabled() then
        return
    end
    if IsGamepadUIEnabled() and C_Timer and C_Timer.After then
        -- MapCanvas dispatches controller pin clicks from its input handler.
        local pin = self
        local questID, data = pin.questID, pin.data
        C_Timer.After(0, function()
            if pin.questID == questID and pin.data == data then
                OnPinClick(pin, shiftDown)
            end
        end)
        return
    end
    OnPinClick(self, shiftDown)
end

function ForeverQuestPinsMapPinMixin:OnMouseEnter()
    if IsGamepadUIEnabled() then
        -- Gamepad hover is resolved by the cursor poll. MapCanvas can dispatch
        -- this event while the soft cursor is hidden, and Blizzard can suppress
        -- its shared tooltip in Gamepad UI. Defer all hover to our private tooltip.
        return
    end
    ShowTooltip(self, HoverTooltip())
end

function ForeverQuestPinsMapPinMixin:OnMouseLeave()
    if IsGamepadUIEnabled() then
        return
    end
    if hoveredPin == self then
        hoveredPin = nil
    end
    HideSpawnCloud()
    GameTooltip:Hide()
    HideGamepadTooltip()
end

local function SameSpot(ax, ay, bx, by)
    if not ax or not ay or not bx or not by then
        return false
    end
    local dx = ax - bx
    local dy = ay - by
    return (dx * dx + dy * dy) < (0.002 * 0.002)
end

local function PinAlreadyListsQuest(pin, questID)
    local quests = pin.quests
    if quests then
        for i = 1, #quests do
            if quests[i].id == questID then
                return true
            end
        end
    end
    return pin.questID == questID
end

local function AppendSpawnPoints(pin, spawnPoints)
    pin.spawnPoints = pin.spawnPoints or {}
    for i = 1, #spawnPoints do
        pin.spawnPoints[#pin.spawnPoints + 1] = spawnPoints[i]
    end
    pin.spawnCount = #pin.spawnPoints
end

local function GetRefreshBudgetMS()
    local frameRate = GetFramerate and GetFramerate()
    if type(frameRate) == "number" and frameRate > 0 then
        return math.min(MAX_REFRESH_BUDGET_MS, (1000 / frameRate) * REFRESH_BUDGET_FRACTION)
    end
    return MAX_REFRESH_BUDGET_MS
end

local function StagePin(staged, nx, ny, questID, data, reason, spawnPoints, anchor)
    if not spawnPoints then
        spawnPoints = { {
            nx = nx,
            ny = ny,
            mapID = data and data.mapID,
            x = data and data.x,
            y = data and data.y,
        } }
    end
    for i = 1, #staged do
        local existing = staged[i]
        if SameSpot(existing.nx, existing.ny, nx, ny) then
            if not PinAlreadyListsQuest(existing, questID) then
                existing.quests[#existing.quests + 1] = { id = questID, data = data, reason = reason }
            else
                -- A stacked pin keeps the first quest's count and cloud. Summing
                -- another quest's points would misreport both quests.
                AppendSpawnPoints(existing, spawnPoints)
            end
            ns.PrefetchQuestInfo(questID, data)
            return existing
        end
    end
    local pin = {
        questID = questID,
        data = data,
        reason = reason,
        nx = nx,
        ny = ny,
        attNx = nx,
        attNy = ny,
        quests = { { id = questID, data = data, reason = reason } },
        anchor = anchor or spawnPoints[1],
    }
    AppendSpawnPoints(pin, spawnPoints)
    staged[#staged + 1] = pin
    ns.PrefetchQuestInfo(questID, data)
    return pin
end

local function SamePinContent(pin, staged)
    if pin.questID ~= staged.questID or pin.data ~= staged.data or pin.reason ~= staged.reason then
        return false
    end
    local quests = pin.quests
    if not quests or #quests ~= #staged.quests then
        return false
    end
    for i = 1, #quests do
        local current, desired = quests[i], staged.quests[i]
        if current.id ~= desired.id or current.data ~= desired.data or current.reason ~= desired.reason then
            return false
        end
    end
    if pin.spawnCount ~= staged.spawnCount or #pin.spawnPoints ~= #staged.spawnPoints then
        return false
    end
    for i = 1, #pin.spawnPoints do
        local current, desired = pin.spawnPoints[i], staged.spawnPoints[i]
        if current.nx ~= desired.nx or current.ny ~= desired.ny
            or current.mapID ~= desired.mapID or current.x ~= desired.x or current.y ~= desired.y then
            return false
        end
    end
    local currentAnchor, desiredAnchor = pin.anchor, staged.anchor
    if currentAnchor.mapID ~= desiredAnchor.mapID
        or currentAnchor.x ~= desiredAnchor.x or currentAnchor.y ~= desiredAnchor.y then
        return false
    end
    return true
end

local function ApplyStagedPin(pin, staged, keepLive)
    pin.questID = staged.questID
    pin.data = staged.data
    pin.reason = staged.reason
    pin.attNx, pin.attNy = staged.attNx, staged.attNy
    pin.quests = staged.quests
    pin.anchor = staged.anchor
    pin.spawnPoints = staged.spawnPoints
    pin.spawnCount = staged.spawnCount
    local _, titleReady = ns.GetQuestTitle(pin.questID)
    pin.titleReady = titleReady
    if not keepLive then
        pin.nx, pin.ny = staged.nx, staged.ny
        pin.live = nil
        pin.liveQuestID = nil
        pin.liveQuestGiver = nil
    end
end

local function PinVisualSignature(pin)
    local instance = IsInstanceOnly(pin)
    local classQuest = not instance and IsClassOnly(pin)
    local profession = not instance and not classQuest and IsProfessionOnly(pin)
    local bookQuest = not instance and not classQuest and not profession
        and ns.GetOption("showBookIcon") and IsBookOnly(pin)
    local repeatable = not instance and not classQuest and not profession
        and not bookQuest and IsRepeatableOnly(pin)
    local highlight = ns.GetOption("highlightNewQuests") and HasForeverNewQuest(pin) and true or false
    return table.concat({
        tostring(instance), tostring(classQuest), tostring(profession), tostring(bookQuest),
        tostring(repeatable), tostring(highlight),
    }, ":")
end

local function RefreshHoveredPin(pin)
    if hoveredPin ~= pin then
        return
    end
    local tooltip = gamepadTooltipPin == pin and gamepadTooltip or HoverTooltip()
    ShowTooltip(pin, tooltip)
end

local function RepositionDisplayedPins()
    MapPins:RepositionAll()
    if hoveredPin then
        RefreshHoveredPin(hoveredPin)
    end
end

local function CommitStagedPin(parent, record, pin)
    local contentChanged = false
    local newPin = pin == nil
    local previousSize = pin and pin.placedSize
    if pin then
        local sameContent = SamePinContent(pin, record)
        local keepLive = pin.live and pin.liveQuestID == record.questID
            and pin.liveQuestGiver == QuestGiverID(record.data)
        if not sameContent or (pin.live and not keepLive) then
            ApplyStagedPin(pin, record, keepLive and true or false)
            contentChanged = not sameContent
        end
    else
        pin = AcquirePin(parent)
        ApplyStagedPin(pin, record, false)
    end
    local signature = PinVisualSignature(pin)
    local visualChanged = pin._fqpVisualSignature ~= signature
    pin._fqpVisualSignature = signature
    local placed = ApplyPinPoint(pin, parent, newPin)
    RaisePin(pin, pin:GetParent())
    if newPin or contentChanged or visualChanged or pin.placedSize ~= previousSize then
        SetPinTexture(pin)
    end
    if placed and not (pin.IsShown and pin:IsShown()) then
        pin:Show()
    end
    return pin
end

local function CommitProgressivePins(parent, dirty)
    for i = 1, #dirty do
        local record = dirty[i]
        if record.frame then
            CommitStagedPin(parent, record, record.frame)
        else
            local pin = CommitStagedPin(parent, record, nil)
            record.frame = pin
            active[#active + 1] = pin
        end
    end
    SyncPinClicks()
    if hoveredPin then
        RefreshHoveredPin(hoveredPin)
    end
end

local function CommitStagedPins(parent, staged)
    local matched = {}
    local nextActive = {}
    for i = 1, #staged do
        local record = staged[i]
        local pin = record.frame
        if pin and matched[pin] then
            pin = nil
        elseif pin then
            matched[pin] = true
        end
        if not pin then
            for j = 1, #active do
                local candidate = active[j]
                if not matched[candidate]
                    and SameSpot(candidate.attNx or candidate.nx, candidate.attNy or candidate.ny,
                        record.attNx, record.attNy) then
                    pin = candidate
                    matched[candidate] = true
                    break
                end
            end
        end
        pin = CommitStagedPin(parent, record, pin)
        record.frame = pin
        matched[pin] = true
        nextActive[#nextActive + 1] = pin
    end
    for i = 1, #active do
        local pin = active[i]
        if not matched[pin] then
            if hoveredPin == pin then
                hoveredPin = nil
                if GameTooltip and GameTooltip.Hide then
                    GameTooltip:Hide()
                end
                HideGamepadTooltip()
                HideSpawnCloud()
            end
            ReleasePin(pin)
        end
    end
    wipe(active)
    for i = 1, #nextActive do
        active[i] = nextActive[i]
    end
    SyncPinClicks()
    if hoveredPin then
        RefreshHoveredPin(hoveredPin)
    end
end

local function CandidateMapIDs(viewedMapID, byMap)
    local maps = {}
    local seen = {}
    local function add(mapID)
        if mapID and not seen[mapID] then
            seen[mapID] = true
            maps[#maps + 1] = mapID
        end
    end
    add(viewedMapID)
    if C_Map and C_Map.GetMapChildrenInfo then
        local children = C_Map.GetMapChildrenInfo(viewedMapID, nil, true)
        if type(children) == "table" then
            for i = 1, #children do
                local info = children[i]
                local childID = type(info) == "table" and (info.mapID or info[1]) or info
                add(childID)
            end
        end
    end
    -- Continent / parent views: try every known quest map and let
    -- ProjectToViewedMap drop maps that do not belong on this canvas.
    if type(byMap) == "table" then
        for mapID in pairs(byMap) do
            add(mapID)
        end
    end
    return maps
end

local function EachCoord(data, fn)
    local seen = {}
    local function emit(mapID, x, y)
        if not mapID or not x or not y then
            return
        end
        local key = tostring(mapID) .. ":" .. tostring(x) .. ":" .. tostring(y)
        if seen[key] then
            return
        end
        seen[key] = true
        fn(mapID, x, y)
    end
    emit(data.mapID, data.x, data.y)
    if data.coords then
        for i = 1, #data.coords do
            local coord = data.coords[i]
            emit(coord[3] or data.mapID, coord[1], coord[2])
        end
    end
    local qg = QuestGiverID(data)
    local extras = qg and PATROL_EXTRA[qg]
    if extras then
        for i = 1, #extras do
            local extra = extras[i]
            emit(extra.mapID or data.mapID, extra.x, extra.y)
        end
    end
end

local function NpcIDFromGUID(guid)
    if ns.NpcIDFromGUID then
        return ns.NpcIDFromGUID(guid)
    end
    return nil
end

local function MapPosFromVector(pos)
    if not pos then
        return nil, nil
    end
    if pos.GetXY then
        local x, y = pos:GetXY()
        if x and y then
            return x, y
        end
    end
    if pos.x and pos.y then
        return pos.x, pos.y
    end
    return nil, nil
end

local function UnitMapPosition(unit, mapID)
    if not unit or not mapID then
        return nil, nil
    end
    if UnitExists and not UnitExists(unit) then
        return nil, nil
    end
    -- GetPlayerMapPosition is player-only on retail-style clients. Using it for
    -- target/nameplate can return the player's point (or a dummy 0-1 value) and
    -- v0.1.4 then replaced Morin's quest bang with that, so 764 vanished.
    if unit == "player" and C_Map and C_Map.GetPlayerMapPosition then
        local ok, pos = pcall(C_Map.GetPlayerMapPosition, mapID, unit)
        if ok then
            local x, y = MapPosFromVector(pos)
            if IsNormalized(x, y) then
                return x, y
            end
        end
    end
    if UnitPosition and C_Map and C_Map.GetMapPosFromWorldPos then
        local ok, posY, posX, _, instance = pcall(UnitPosition, unit)
        if ok and posX and posY then
            local world
            if CreateVector2D then
                world = CreateVector2D(posX, posY)
            end
            if world then
                local ok2, uiMapID, mapPos = pcall(C_Map.GetMapPosFromWorldPos, instance, world)
                if ok2 then
                    local x, y = MapPosFromVector(mapPos)
                    if IsNormalized(x, y) then
                        if uiMapID == mapID then
                            return x, y
                        end
                        if uiMapID and ns.ProjectToViewedMap then
                            local nx, ny = ns.ProjectToViewedMap(uiMapID, x * 100, y * 100, mapID)
                            if nx and ny then
                                return nx, ny
                            end
                        end
                    end
                end
            end
        end
    end
    return nil, nil
end

-- Capital city maps are separate zone maps. When a quest is offered in both
-- factions' capitals, skip the other faction's city coordinates. Maps are UI
-- map IDs; keep single-city quests so neutral and dungeon starts still show.
local ALLIANCE_CITY_MAPS = { [1453] = true, [1455] = true, [1457] = true } -- Stormwind, Ironforge, Darnassus
local HORDE_CITY_MAPS = { [1454] = true, [1456] = true, [1458] = true } -- Orgrimmar, Thunder Bluff, Undercity
local ALWAYS_EXPLORED_MAPS = {
    [1453] = true, -- Stormwind
    [1454] = true, -- Orgrimmar
    [1455] = true, -- Ironforge
    [1456] = true, -- Thunder Bluff
    [1457] = true, -- Darnassus
    [1458] = true, -- Undercity
}

function ns.IsMapPositionExplored(mapID, x, y)
    if not mapID or not x or not y then
        return true
    end
    if ALWAYS_EXPLORED_MAPS[mapID] then
        return true
    end
    local exploration = C_MapExplorationInfo
    if not (exploration and type(exploration.GetExploredAreaIDsAtPosition) == "function")
        or type(CreateVector2D) ~= "function" then
        return true
    end
    local ok, explored = pcall(exploration.GetExploredAreaIDsAtPosition, mapID, CreateVector2D(x / 100, y / 100))
    if not ok then
        return true
    end
    return explored ~= nil
end

local function EnemyCapitalMaps(data)
    local faction = ns.GetPlayerFaction and ns.GetPlayerFaction()
    if faction ~= "Alliance" and faction ~= "Horde" then
        return nil
    end
    local hasAlliance, hasHorde = false, false
    EachCoord(data, function(questMapID)
        if ALLIANCE_CITY_MAPS[questMapID] then
            hasAlliance = true
        elseif HORDE_CITY_MAPS[questMapID] then
            hasHorde = true
        end
    end)
    if not (hasAlliance and hasHorde) then
        return nil
    end
    return faction == "Horde" and ALLIANCE_CITY_MAPS or HORDE_CITY_MAPS
end

local function CollectSpawnPoints(data, viewedMapID)
    local points = {}
    local enemyMaps = EnemyCapitalMaps(data)
    EachCoord(data, function(questMapID, x, y)
        if enemyMaps and enemyMaps[questMapID] then
            return
        end
        local nx, ny = ns.ProjectToViewedMap(questMapID, x, y, viewedMapID)
        if nx and ny then
            points[#points + 1] = {
                nx = nx,
                ny = ny,
                mapID = questMapID,
                x = x,
                y = y,
            }
        end
    end)
    return points
end

local function FilterUnexploredPoints(points)
    if ns.GetOption("showUnexplored") then
        return points
    end
    local explored = {}
    for i = 1, #points do
        local point = points[i]
        if ns.IsMapPositionExplored(point.mapID, point.x, point.y) then
            explored[#explored + 1] = point
        end
    end
    return explored
end

local function ClusterSpawnPoints(parent, points)
    if #points <= 1 or not ns.GetOption("showSpawnClusters") then
        return { points }
    end
    local width = parent and parent.GetWidth and parent:GetWidth() or nil
    local height = parent and parent.GetHeight and parent:GetHeight() or nil
    if not width or not height or width < 1 or height < 1 then
        return { points }
    end
    local radius2 = SPAWN_CLUSTER_RADIUS_PX * SPAWN_CLUSTER_RADIUS_PX
    local roots = {}
    for i = 1, #points do
        roots[i] = i
    end
    local function find(index)
        while roots[index] ~= index do
            roots[index] = roots[roots[index]]
            index = roots[index]
        end
        return index
    end
    local function union(left, right)
        local leftRoot, rightRoot = find(left), find(right)
        if leftRoot ~= rightRoot then
            roots[rightRoot] = leftRoot
        end
    end
    for i = 1, #points do
        for j = i + 1, #points do
            local dx = (points[i].nx - points[j].nx) * width
            local dy = (points[i].ny - points[j].ny) * height
            if (dx * dx) + (dy * dy) <= radius2 then
                union(i, j)
            end
        end
    end
    local clusters = {}
    local byRoot = {}
    for i = 1, #points do
        local root = find(i)
        local cluster = byRoot[root]
        if not cluster then
            cluster = {}
            byRoot[root] = cluster
            clusters[#clusters + 1] = cluster
        end
        cluster[#cluster + 1] = points[i]
    end
    while #clusters > SPAWN_CLUSTER_LIMIT do
        local bestLeft, bestRight, bestDistance
        for i = 1, #clusters - 1 do
            local left = clusters[i][1]
            for j = i + 1, #clusters do
                local right = clusters[j][1]
                local dx = (left.nx - right.nx) * width
                local dy = (left.ny - right.ny) * height
                local distance = (dx * dx) + (dy * dy)
                if not bestDistance or distance < bestDistance then
                    bestLeft, bestRight, bestDistance = i, j, distance
                end
            end
        end
        if not bestLeft then
            break
        end
        local left, right = clusters[bestLeft], clusters[bestRight]
        for i = 1, #right do
            left[#left + 1] = right[i]
        end
        table.remove(clusters, bestRight)
    end
    return clusters
end

local function ChooseSpawnAnchor(points, viewedMapID)
    if #points == 0 then
        return nil
    end
    local px, py = UnitMapPosition("player", viewedMapID)
    if not px or not py then
        px, py = 0.5, 0.5
    end
    local best = points[1]
    local bestDistance = ((best.nx - px) * (best.nx - px)) + ((best.ny - py) * (best.ny - py))
    for i = 2, #points do
        local point = points[i]
        local distance = ((point.nx - px) * (point.nx - px)) + ((point.ny - py) * (point.ny - py))
        if distance < bestDistance then
            best, bestDistance = point, distance
        end
    end
    return best
end

local function UnitMatchesNpc(unit, npcID)
    if not UnitGUID then
        return false
    end
    return NpcIDFromGUID(UnitGUID(unit)) == npcID
end

-- Live snap only while the NPC is actually visible. Never reuse a stale last
-- position: that was replacing The Venture Co. (764) with a continent coord
-- that sat off the Mulgore map.
function ns.TryQuestGiverPosition(npcID, viewedMapID)
    if not npcID or not viewedMapID then
        return nil, nil
    end
    local units = { "target", "focus", "mouseover", "npc", "questnpc" }
    for i = 1, #units do
        local unit = units[i]
        if UnitMatchesNpc(unit, npcID) then
            local x, y = UnitMapPosition(unit, viewedMapID)
            if x then
                return x, y
            end
        end
    end
    if C_NamePlate and C_NamePlate.GetNamePlates then
        local plates = C_NamePlate.GetNamePlates()
        if type(plates) == "table" then
            for i = 1, #plates do
                local plate = plates[i]
                local unit = plate and (plate.namePlateUnitToken or plate.unitToken)
                if unit and UnitMatchesNpc(unit, npcID) then
                    local x, y = UnitMapPosition(unit, viewedMapID)
                    if x then
                        return x, y
                    end
                end
            end
        end
    end
    for i = 1, 40 do
        local unit = "nameplate" .. i
        if UnitMatchesNpc(unit, npcID) then
            local x, y = UnitMapPosition(unit, viewedMapID)
            if x then
                return x, y
            end
        end
    end
    return nil, nil
end

local function Dist2(ax, ay, bx, by)
    if not ax or not ay or not bx or not by then
        return nil
    end
    local dx = ax - bx
    local dy = ay - by
    return dx * dx + dy * dy
end

function MapPins:SnapToQuestGivers()
    local viewedMapID = lastStatus.viewedMap
    local parent = GetCanvas()
    if not viewedMapID or not parent or #active == 0 then
        return
    end
    local liveByNpc = {}
    for i = 1, #active do
        local pin = active[i]
        local qg = QuestGiverID(pin.data)
        if qg and not liveByNpc[qg] then
            local x, y = ns.TryQuestGiverPosition(qg, viewedMapID)
            if x and y then
                liveByNpc[qg] = { x = x, y = y }
            end
        end
        if pin.questID and not pin.titleReady then
            local _, titleReady = ns.GetQuestTitle(pin.questID, true)
            if titleReady then
                pin.titleReady = true
                MapPins:OnTitleLoaded(pin.questID)
            end
        end
    end
    local nearest = {}
    local nearLimit = LIVE_NEAR * LIVE_NEAR
    for i = 1, #active do
        local pin = active[i]
        local qg = QuestGiverID(pin.data)
        local live = qg and liveByNpc[qg]
        if live then
            local d2 = Dist2(pin.attNx or pin.nx, pin.attNy or pin.ny, live.x, live.y)
            if d2 and d2 <= nearLimit then
                local best = nearest[qg]
                if not best or d2 < best.d2 then
                    nearest[qg] = { pin = pin, d2 = d2 }
                end
            end
        end
    end
    local chosen = {}
    local chosenGiver = {}
    for qg, best in pairs(nearest) do
        chosen[best.pin] = liveByNpc[qg]
        chosenGiver[best.pin] = qg
    end
    for i = 1, #active do
        local pin = active[i]
        local live = chosen[pin]
        if live then
            pin.nx = live.x
            pin.ny = live.y
            pin.live = true
            pin.liveQuestID = pin.questID
            pin.liveQuestGiver = chosenGiver[pin]
            ApplyPinPoint(pin, parent)
        elseif pin.live then
            pin.nx = pin.attNx or pin.nx
            pin.ny = pin.attNy or pin.ny
            pin.live = nil
            pin.liveQuestID = nil
            pin.liveQuestGiver = nil
            ApplyPinPoint(pin, parent)
        end
    end
end

function MapPins:GetStatus()
    lastStatus.refreshes = refreshCount
    lastStatus.lastRefreshReason = lastRefreshReason
    lastStatus.displaySkips = displaySkips
    lastStatus.pinMoves = pinMoves
    return lastStatus
end

function MapPins:Refresh(reason)
    TaintNote("MapPins refresh", reason)
    -- Clear refuses to run in combat, so a refresh there would stack a second
    -- pin set. Defer the whole refresh until PLAYER_REGEN_ENABLED.
    if InCombatLockdown and InCombatLockdown() then
        self:CancelPendingRefresh()
        lastStatus.mode = "combat-deferred"
        lastStatus.count = #active
        return
    end
    if PlayerIsInInstance() then
        -- Instances get no pins at all, not even hidden ones. Clearing here also
        -- removes an outdoor pin set before the player zoned in.
        self:CancelPendingRefresh()
        self:Clear()
        lastStatus.mode = "instance"
        hoveredPin = nil
        HideGamepadTooltip()
        HideSpawnCloud()
        HidePinLayer()
        return
    end
    if IsOverlayDungeonMapShown() then
        -- The visible map is another addon's dungeon art; the world map's ID
        -- still points at the zone underneath, so none of its pins belong on it.
        self:Clear()
        lastStatus.mode = "overlay-dungeon"
        hoveredPin = nil
        HideGamepadTooltip()
        HideSpawnCloud()
        HidePinLayer()
        return
    end
    if reason == "quest-level" and refreshJob and refreshJob.mapID == ns.GetViewedMapID() then
        -- Let the paint pick up loaded levels when it finishes instead of
        -- restarting it for every quest data load.
        refreshJob.refreshAfter = true
        return
    end
    local viewedMapID = ns.GetViewedMapID()
    -- Forever's map reports display-only updates (zoom, layer order, cursor)
    -- through SynchronizeDisplayState. Clearing and repainting each time hides
    -- every pin for a few frames, which reads as constant flicker. Pins are
    -- stored in normalized map space, so the existing set only needs
    -- repositioning while the viewed map and OpenMap mode stay the same.
    if (reason == "map-display" or reason == "map-changed")
        and not refreshJob
        and lastStatus.mode == "canvas"
        and lastStatus.viewedMap == viewedMapID
        and lastStatus.stitched == IsOpenMapStitched()
        and ns.GetOption("enabled")
        and not IsMapLevelHidden(viewedMapID) then
        displaySkips = displaySkips + 1
        RepositionDisplayedPins()
        return
    end
    if (reason == "map-display" or reason == "map-changed")
        and refreshJob
        and refreshJob.mapID == viewedMapID
        and lastStatus.viewedMap == viewedMapID
        and lastStatus.stitched == IsOpenMapStitched() then
        displaySkips = displaySkips + 1
        RepositionDisplayedPins()
        return
    end
    local stitched = IsOpenMapStitched()
    local keepActive = #active > 0
        and lastStatus.viewedMap == viewedMapID
        and lastStatus.stitched == stitched
        and (lastStatus.mode == "canvas" or lastStatus.mode == "painting"
            or lastStatus.mode == "combat-deferred")
    self:CancelPendingRefresh()
    if not keepActive and stitched and stitchedPins
        and (reason == "map-changed" or reason == "map-display") then
        if ReprojectStitchedPins(ns.GetViewedMapID()) then return end
    end
    if not keepActive then
        self:Clear()
        stitchedPins = false
    end
    refreshCount = refreshCount + 1
    lastRefreshReason = reason or "manual"
    lastStatus.lastError = nil
    lastStatus.mode = "canvas"

    if not ns.GetOption("enabled") then
        if keepActive then self:Clear() end
        lastStatus.mode = "disabled"
        return
    end
    if not WorldMapFrame or (WorldMapFrame.IsShown and not WorldMapFrame:IsShown()) then
        if keepActive then self:Clear() end
        lastStatus.mode = "hidden"
        return
    end

    lastStatus.viewedMap = viewedMapID
    if not viewedMapID then
        if keepActive then self:Clear() end
        lastStatus.lastError = "no-map-id"
        lastStatus.mode = "no-map"
        return
    end

    if IsMapLevelHidden(viewedMapID) then
        if keepActive then self:Clear() end
        lastStatus.mode = "map-level-hidden"
        return
    end

    local canvas = GetCanvas()
    if not canvas or not canvas.GetWidth then
        if keepActive then self:Clear() end
        lastStatus.lastError = "no-canvas"
        lastStatus.mode = "no-canvas"
        return
    end
    if (canvas:GetWidth() or 0) < 1 or (canvas:GetHeight() or 0) < 1 then
        if keepActive then self:Clear() end
        lastStatus.lastError = "canvas-zero"
        lastStatus.mode = "canvas-zero"
        lastStatus.zeroRetries = (lastStatus.zeroRetries or 0) + 1
        if lastStatus.zeroRetries <= 8 and ns.RequestRefresh then
            ns.RequestRefresh("canvas-zero")
        end
        return
    end
    lastStatus.zeroRetries = 0
    if not keepActive then
        stitchedPins = stitched
        lastStatus.stitched = stitched
        lastStatus.paintedIDs = {}
    end

    local byMap = ns.ByMap or {}
    local quests = ns.Quests or {}
    local staged = {}
    local dirty = {}
    local dirtySet = {}
    local seen = {}
    local maps = CandidateMapIDs(viewedMapID, byMap)

    local function consider(questID)
        if not questID or seen[questID] then
            return
        end
        seen[questID] = true
        local data = quests[questID]
        if not data then
            return
        end
        local available, why = ns.IsQuestAvailable(questID, data)
        if not available then
            return
        end
        local points = FilterUnexploredPoints(CollectSpawnPoints(data, viewedMapID))
        if #points == 0 then
            return
        end
        local clusters = ClusterSpawnPoints(canvas, points)
        for i = 1, #clusters do
            local anchor = ChooseSpawnAnchor(clusters[i], viewedMapID)
            if anchor then
                local record = StagePin(staged, anchor.nx, anchor.ny, questID, data, why, clusters[i], anchor)
                if record and not dirtySet[record] then
                    dirtySet[record] = true
                    dirty[#dirty + 1] = record
                end
            end
        end
    end

    local candidates = {}
    for mapIndex = 1, #maps do
        local mapID = maps[mapIndex]
        local list = byMap[mapID]
        if list then
            for i = 1, #list do
                candidates[#candidates + 1] = list[i]
            end
        end
    end
    if ns.offeredQuestIDs then
        for questID in pairs(ns.offeredQuestIDs) do
            candidates[#candidates + 1] = questID
        end
    end

    lastStatus.mode = "painting"
    local job = { generation = refreshGeneration, mapID = viewedMapID, index = 1, progressive = not keepActive }
    refreshJob = job
    local function processBatch()
        if refreshJob ~= job or job.generation ~= refreshGeneration then
            return
        end
        if InCombatLockdown and InCombatLockdown() then
            refreshJob = nil
            lastStatus.mode = "combat-deferred"
            lastStatus.count = #active
            return
        end
        if not WorldMapFrame or (WorldMapFrame.IsShown and not WorldMapFrame:IsShown())
            or ns.GetViewedMapID() ~= job.mapID then
            refreshJob = nil
            if not (InCombatLockdown and InCombatLockdown()) then
                MapPins:Clear()
            end
            lastStatus.mode = "refresh-interrupted"
            return
        end

        local profileStart = type(debugprofilestop) == "function" and debugprofilestop() or nil
        local processed = 0
        local itemLimit = profileStart and MAX_REFRESH_ITEMS_PER_FRAME or 60
        local timeBudget = GetRefreshBudgetMS()
        while job.index <= #candidates and processed < itemLimit do
            consider(candidates[job.index])
            job.index = job.index + 1
            processed = processed + 1
            if profileStart and processed > 0
                and (debugprofilestop() - profileStart) >= timeBudget then
                break
            end
        end

        if job.index <= #candidates then
            if job.progressive then
                for i = 1, #dirty do
                    for j = 1, #dirty[i].quests do
                        lastStatus.paintedIDs[dirty[i].quests[j].id] = true
                    end
                end
                CommitProgressivePins(canvas, dirty)
                dirty = {}
                dirtySet = {}
                lastStatus.count = #active
            else
                lastStatus.count = #staged
            end
            C_Timer.After(0, processBatch)
            return
        end
        if InCombatLockdown and InCombatLockdown() then
            refreshJob = nil
            lastStatus.mode = "combat-deferred"
            lastStatus.count = #active
            return
        end

        refreshJob = nil
        CommitStagedPins(canvas, staged)
        stitchedPins = stitched
        lastStatus.stitched = stitched
        lastStatus.mode = "canvas"
        lastStatus.count = #active
        lastStatus.paintedIDs = {}
        for i = 1, #staged do
            for j = 1, #staged[i].quests do
                lastStatus.paintedIDs[staged[i].quests[j].id] = true
            end
        end
        if job.refreshAfter then
            ns.RequestRefresh("quest-level")
        end
    end

    processBatch()
    if ns.GetOption("debug") and reason then
        -- Keep this cheap; stats are available via /fqp stats.
    end
end

-- Never post-hook WorldMapFrame. A hook runs inside Blizzard's own map
-- execution, and the rest of that execution inherits this addon's taint: the
-- quest log layout, the scroll container scale/scroll fields, and
-- wasShowingQuestLog all come out written by ForeverQuestPins. The map reads
-- them again when it places its pins, and in combat the protected pin calls
-- are then refused. Watch the frame from our own OnUpdate instead, and skip
-- every map call during combat. Even reading the frame's shown state there
-- taints the map's pin placement; the post-combat poll picks up any change.
local mapWatch = CreateFrame("Frame")
local mapOpen = false
local combatPinsHidden = false
local customDungeonMapShown = false
local lastStitchedObserved
local lastViewedMapID
local lastCanvasScale
local lastInInstance = false
local pollAccum = 0
local POLL_GAP = 0.05
local sizeWatchFrames = {}
local sizeSnapshot = {}

local function ResetSizeSnapshots()
    sizeSnapshot = {}
    sizeWatchFrames = {}
    if not WorldMapFrame then
        return
    end
    local function add(frame)
        if frame and frame.GetWidth then
            sizeWatchFrames[#sizeWatchFrames + 1] = frame
        end
    end
    add(WorldMapFrame)
    add(WorldMapFrame.ScrollContainer)
    add(WorldMapFrame.ScrollContainer and WorldMapFrame.ScrollContainer.Child)
    add(WorldMapDetailFrame)
    add(GetCanvas())
end

local function MapSizeChanged()
    for i = 1, #sizeWatchFrames do
        local frame = sizeWatchFrames[i]
        if frame and frame.GetWidth and frame.GetHeight then
            local width, height = frame:GetWidth(), frame:GetHeight()
            local prev = sizeSnapshot[frame]
            if not prev or prev.width ~= width or prev.height ~= height then
                sizeSnapshot[frame] = { width = width, height = height }
                return true
            end
        end
    end
    return false
end

local function CurrentCanvasScale()
    if WorldMapFrame and type(WorldMapFrame.GetCanvasScale) == "function" then
        local ok, scale = pcall(WorldMapFrame.GetCanvasScale, WorldMapFrame)
        if ok then
            return scale
        end
    end
    return nil
end

local function OnViewedMapChanged()
    InvalidateCanvas()
    local viewedMapID = ns.GetViewedMapID()
    if MapPins:IsRefreshingOtherMap(viewedMapID) then
        -- Let the debounced refresh paint this map from scratch.
        MapPins:CancelPendingRefresh()
    elseif stitchedPins and IsOpenMapStitched() and ReprojectStitchedPins(viewedMapID) then
        return
    end
    local previousMapID = lastStatus.viewedMap
    if previousMapID and viewedMapID and previousMapID ~= viewedMapID then
        -- Remove the previous zone's pins now; the debounced, sliced
        -- refresh will paint the new zone over the next few frames.
        MapPins:Clear()
        lastStatus.mode = "map-changing"
    end
    ns.RequestRefresh("map-changed")
end

local function OnDisplayStateChanged()
    InvalidateCanvas()
    HideSpawnCloud()
    local viewedMapID = ns.GetViewedMapID()
    if MapPins:IsRefreshingOtherMap(viewedMapID) then
        MapPins:CancelPendingRefresh()
    elseif stitchedPins and IsOpenMapStitched() and ReprojectStitchedPins(viewedMapID) then
        RepositionDisplayedPins()
        return
    end
    local previousMapID = lastStatus.viewedMap
    if previousMapID and viewedMapID and previousMapID ~= viewedMapID then
        MapPins:Clear()
        lastStatus.mode = "map-changing"
    end
    ns.RequestRefresh("map-display")
end

local function OnMapOpen()
    TaintNote("MapPins open")
    mapOpen = true
    lastStitchedObserved = IsOpenMapStitched()
    lastViewedMapID = ns.GetViewedMapID()
    lastCanvasScale = CurrentCanvasScale()
    ResetSizeSnapshots()
    InvalidateCanvas()
    ns.RequestRefresh("map-show")
    if C_Timer and C_Timer.After then
        C_Timer.After(0, function()
            InvalidateCanvas()
            ns.RequestRefresh("map-show-layout")
        end)
    end
end

local function OnMapClose()
    TaintNote("MapPins close")
    mapOpen = false
    customDungeonMapShown = false
    lastStitchedObserved = nil
    lastViewedMapID = nil
    lastCanvasScale = nil
    shiftClickArmed = false
    sizeSnapshot = {}
    sizeWatchFrames = {}
    liveAccum = 0
    gamepadHoverAccum = 0
    activeCursorInput = "mouse"
    lastMouseX, lastMouseY = nil, nil
    hoveredPin = nil
    HideGamepadTooltip()
    InvalidateCanvas()
    MapPins:CancelPendingRefresh()
    MapPins:Clear()
    HidePinLayer()
end

if mapWatch.RegisterEvent then
    mapWatch:RegisterEvent("PLAYER_REGEN_DISABLED")
end
mapWatch:SetScript("OnEvent", function()
    if refreshJob then
        MapPins:CancelPendingRefresh()
        lastStatus.mode = "combat-deferred"
        lastStatus.count = #active
    end
end)

mapWatch:SetScript("OnUpdate", function(_, elapsed)
    if InCombatLockdown and InCombatLockdown() then
        -- Pins cannot be repositioned without reading map state, which taints
        -- Blizzard's pin placement in combat. A zoom or map change would leave
        -- them stale, so hide them for the fight and put them back afterward.
        if not combatPinsHidden then
            combatPinsHidden = true
            if refreshJob then
                MapPins:CancelPendingRefresh()
                lastStatus.mode = "combat-deferred"
                lastStatus.count = #active
            end
            hoveredPin = nil
            HideGamepadTooltip()
            HideSpawnCloud()
        end
        if pinClipFrame and pinClipFrame.IsShown and pinClipFrame:IsShown() then
            HidePinLayer()
        end
        return
    end
    combatPinsHidden = false
    pollAccum = pollAccum + elapsed
    if pollAccum >= POLL_GAP then
        pollAccum = 0
        local shown = WorldMapFrame and type(WorldMapFrame.IsShown) == "function"
            and WorldMapFrame:IsShown() or false
        if shown ~= mapOpen then
            mapOpen = shown
            if shown then
                OnMapOpen()
            else
                OnMapClose()
            end
        end
    end
    local inInstance = PlayerIsInInstance()
    if inInstance ~= lastInInstance then
        lastInInstance = inInstance
        if inInstance then
            if mapOpen then
                -- Entering an instance while the map is open leaves an outdoor
                -- pin set behind the dungeon map. Drop it now; leaving the
                -- instance requests a clean repaint.
                lastStatus.mode = "instance"
                MapPins:CancelPendingRefresh()
                hoveredPin = nil
                HideGamepadTooltip()
                HideSpawnCloud()
                MapPins:Clear()
            end
        elseif mapOpen then
            ns.RequestRefresh("instance-ended")
        end
    end
    if not mapOpen then
        customDungeonMapShown = false
        return
    end
    if inInstance then
        if pinClipFrame and pinClipFrame.IsShown and pinClipFrame:IsShown() then
            HidePinLayer()
        end
        return
    end
    if IsOverlayDungeonMapShown() then
        if not customDungeonMapShown then
            customDungeonMapShown = true
            lastStatus.mode = "overlay-dungeon"
            if refreshJob then
                MapPins:Clear()
            else
                MapPins:CancelPendingRefresh()
            end
            hoveredPin = nil
            HideGamepadTooltip()
            HideSpawnCloud()
        end
        if pinClipFrame and pinClipFrame.IsShown and pinClipFrame:IsShown() then
            HidePinLayer()
        end
        return
    end
    if customDungeonMapShown then
        customDungeonMapShown = false
        if #active > 0 then
            -- The pins still match the map underneath; show them again without
            -- rebuilding the whole set.
            if lastStatus.mode == "overlay-dungeon" then
                lastStatus.mode = "canvas"
            end
        else
            ns.RequestRefresh("overlay-dungeon-hidden")
        end
    end
    local viewedMapID = ns.GetViewedMapID()
    if viewedMapID ~= lastViewedMapID then
        lastViewedMapID = viewedMapID
        OnViewedMapChanged()
    end
    local canvasScale = CurrentCanvasScale()
    if canvasScale ~= lastCanvasScale then
        lastCanvasScale = canvasScale
        OnDisplayStateChanged()
    end
    local stitched = IsOpenMapStitched()
    if stitched ~= lastStitchedObserved then
        lastStitchedObserved = stitched
        ns.RequestRefresh("openmap-mode")
    end
    local shiftDown = IsShiftKeyDown and IsShiftKeyDown() or false
    if shiftDown ~= shiftClickArmed then
        shiftClickArmed = shiftDown
        SyncPinClicks()
        if hoveredPin and not IsGamepadUIEnabled() then
            local tooltip = HoverTooltip()
            ShowTooltip(hoveredPin, tooltip)
            if tooltip == gamepadTooltip then
                GameTooltip:Hide()
            else
                HideGamepadTooltip()
            end
        end
    end
    local sizeChanged = MapSizeChanged()
    if sizeChanged then
        InvalidateCanvas()
        HideSpawnCloud()
    end
    if #active > 0 then
        MapPins:RepositionAll()
        if IsGamepadUIEnabled() then
            gamepadHoverAccum = gamepadHoverAccum + elapsed
            if gamepadHoverAccum >= 0.05 then
                gamepadHoverAccum = 0
                MapPins:UpdateGamepadHover()
            end
        else
            gamepadHoverAccum = 0
        end
        liveAccum = liveAccum + elapsed
        if liveAccum >= LIVE_SNAP_GAP then
            liveAccum = 0
            MapPins:SnapToQuestGivers()
        end
    elseif sizeChanged then
        liveAccum = 0
    else
        liveAccum = 0
    end
    if pinClipFrame and pinLayer and not pinClipFrame:IsShown()
        and pinWatcher and pinWatcher.IsVisible and pinWatcher:IsVisible() then
        pinClipFrame:Show()
        pinLayer:Show()
    end
end)

function MapPins:HookMap()
    if self.hooked or not WorldMapFrame then
        return
    end
    self.hooked = true
    -- No hooks on WorldMapFrame: see the note above. The OnUpdate watch
    -- notices open/close, map changes, and canvas scale changes on its own.
end
