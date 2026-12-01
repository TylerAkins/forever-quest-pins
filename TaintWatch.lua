local ADDON_NAME, ns = ...

-- Records the addon calls that can taint Blizzard state and checks the fields
-- Blizzard writes afterward. The capture hooks are opt-in because a post-hook
-- runs inside Blizzard's execution and can itself taint the rest of that call.
-- Recording is meant for diagnosing a blocked map call, not for normal play.

local TaintWatch = ns.TaintWatch or {}
ns.TaintWatch = TaintWatch

local MAX_NOTES = 40
local MAX_CAPTURES = 5
local NOTE_COALESCE_SECONDS = 1
local NOTE_COALESCE_DEPTH = 3
local POLL_INTERVAL = 1
local STACK_LEVELS = 20

local active = false
local hooksActive = false
local globalHooksInstalled = false
local scrollHookInstalled = false
local blobHookInstalled = false
local notes = {}
local firstActions = {}
local captures = {}
local otherCaptures = {}
local lastStatus = {}
local polledValues
local pollTicker

local function InCombat()
    if InCombatLockdown then
        local ok, value = pcall(InCombatLockdown)
        if ok then
            return value and true or false
        end
    end
    return false
end

local function Stack()
    if type(debugstack) ~= "function" then
        return nil
    end
    local ok, value = pcall(debugstack, 2, STACK_LEVELS, 0)
    if ok then
        return value
    end
    return nil
end

local function GetTaint(tbl, key)
    if type(tbl) ~= "table" or type(key) ~= "string" then
        return nil
    end
    local ok, secure, by = pcall(issecurevariable, tbl, key)
    if not ok or secure then
        return nil
    end
    return tostring(by or "unknown")
end

--- Adds one action to the rolling timeline. Repeats within a second are counted.
function TaintWatch:Note(label, detail)
    if not active then
        return
    end
    local now = GetTime()
    local combat = InCombat()
    if not firstActions[label] and label:sub(1, 1) ~= "[" then
        firstActions[label] = { time = now, detail = detail, combat = combat }
    end
    for i = #notes, math.max(1, #notes - NOTE_COALESCE_DEPTH + 1), -1 do
        local note = notes[i]
        if note.label == label and note.detail == detail and note.combat == combat
            and (now - note.time) < NOTE_COALESCE_SECONDS then
            note.count = note.count + 1
            note.time = now
            return
        end
    end
    notes[#notes + 1] = {
        time = now,
        label = label,
        detail = detail,
        count = 1,
        combat = combat,
    }
    if #notes > MAX_NOTES then
        table.remove(notes, 1)
    end
end

local function Capture(label, taintedBy, stack)
    if lastStatus[label] == taintedBy then
        return
    end
    local list = taintedBy == ADDON_NAME and captures or otherCaptures
    if #list >= MAX_CAPTURES then
        return
    end
    lastStatus[label] = taintedBy
    list[#list + 1] = {
        time = GetTime(),
        label = label,
        taintedBy = taintedBy,
        combat = InCombat(),
        stack = stack,
        notes = TaintWatch:FormatNotes(GetTime()),
    }
    if taintedBy == ADDON_NAME then
        print("|cffffd100Forever Quest Pins:|r taint capture: " .. label
            .. " <- " .. taintedBy .. ". Run /fqp taint for the stack and timeline.")
    end
end

--- Checks a field right after Blizzard writes it, while the caller is still on the stack.
function TaintWatch:CheckWrite(label, tbl, key)
    if not active or lastStatus[label] == ADDON_NAME then
        return
    end
    local by = GetTaint(tbl, key)
    if by then
        Capture(label, by, Stack())
    end
end

--- Records a taint found by the poll, which has no write stack to show.
function TaintWatch:CheckPolled(label, tbl, key)
    if not active or lastStatus[label] == ADDON_NAME then
        return
    end
    local by = GetTaint(tbl, key)
    if by then
        Capture(label, by, nil)
    end
end

local function FindQuestBlobPin()
    if not (WorldMapFrame and type(WorldMapFrame.dataProviders) == "table") then
        return nil
    end
    for provider in pairs(WorldMapFrame.dataProviders) do
        local pin = type(provider) == "table" and provider.pin
        if type(pin) == "table" and pin.pinTemplate == "QuestBlobPinTemplate" then
            return pin
        end
    end
    return nil
end

--- The fields Blizzard writes before its protected map and tracker calls.
--- @return table[] values with label, get, and key
function TaintWatch:GetWatchedValues()
    local values = {}
    local function Add(label, get, key)
        values[#values + 1] = { label = label, get = get, key = key }
    end

    local function WorldMap()
        return WorldMapFrame
    end
    for _, key in ipairs({
        "mapID", "pinPools", "pinSuppressionDirty", "pinNudgingDirty",
        "pinPostProcessDirty", "pinsToNudge", "pinSuppressors",
    }) do
        Add("WorldMapFrame." .. key, WorldMap, key)
    end

    local function ScrollContainer()
        return WorldMapFrame and WorldMapFrame.ScrollContainer
    end
    for _, key in ipairs({
        "currentScale", "targetScale", "currentScrollX", "targetScrollX",
        "currentScrollY", "targetScrollY",
    }) do
        Add("ScrollContainer." .. key, ScrollContainer, key)
    end

    local function QuestPinPool()
        return WorldMapFrame and WorldMapFrame.pinPools
            and WorldMapFrame.pinPools.QuestPinTemplate
    end
    Add("pinPools.QuestPinTemplate",
        function() return WorldMapFrame and WorldMapFrame.pinPools end, "QuestPinTemplate")
    Add("QuestPinPool.activeObjects", QuestPinPool, "activeObjects")
    Add("QuestPinPool.inactiveObjects", QuestPinPool, "inactiveObjects")

    for _, key in ipairs({
        "mapAllowsBlobs", "questID", "focusedQuestID", "highlightedQuestID", "dirty",
    }) do
        Add("QuestBlobPin." .. key, FindQuestBlobPin, key)
    end

    Add("QuestDetailScrollChildFrame.alphaDependentText",
        function() return QuestDetailScrollChildFrame end, "alphaDependentText")

    local function QuestDetails()
        return QuestMapFrame and QuestMapFrame.DetailsFrame
    end
    for _, key in ipairs({ "questID", "returnMapID", "questMapID" }) do
        Add("QuestMapFrame.DetailsFrame." .. key, QuestDetails, key)
    end

    local function Tracker()
        return ObjectiveTrackerFrame
    end
    for _, key in ipairs({ "dirty", "dirtyCallback", "layoutParent" }) do
        Add("ObjectiveTrackerFrame." .. key, Tracker, key)
    end

    local function TrackerLayout()
        return ObjectiveTrackerFrame and ObjectiveTrackerFrame.layoutParent
    end
    for _, key in ipairs({ "showingFrames", "isDirty", "dirty" }) do
        Add("ObjectiveTrackerFrame.layoutParent." .. key, TrackerLayout, key)
    end

    for _, name in ipairs({
        "QuestObjectiveTracker", "ScenarioObjectiveTracker", "CampaignQuestObjectiveTracker",
    }) do
        Add(name .. ".isDirty", function() return _G[name] end, "isDirty")
    end

    for _, name in ipairs({
        "RightManagedFrameContainer", "BottomManagedFrameContainer",
        "PlayerBottomManagedFrameContainer",
    }) do
        Add(name .. ".showingFrames", function() return _G[name] end, "showingFrames")
    end

    for _, name in ipairs({ "TargetFrame", "TargetFrameSpellBar" }) do
        Add(name .. ".UpdateTooltip", function() return _G[name] end, "UpdateTooltip")
    end

    return values
end

local InstallMapHooks

local function Poll()
    if not active then
        return
    end
    if hooksActive then
        InstallMapHooks()
    end
    for _, value in ipairs(polledValues) do
        if lastStatus[value.label] ~= ADDON_NAME then
            local ok, tbl = pcall(value.get)
            if ok then
                TaintWatch:CheckPolled(value.label, tbl, value.key)
            end
        end
    end
end

local function Hook(target, name, callback)
    if type(target) ~= "table" or type(target[name]) ~= "function"
        or type(hooksecurefunc) ~= "function" then
        return
    end
    pcall(hooksecurefunc, target, name, callback)
end

local function HookGlobal(name, callback)
    if type(_G[name]) ~= "function" or type(hooksecurefunc) ~= "function" then
        return
    end
    pcall(hooksecurefunc, name, callback)
end

InstallMapHooks = function()
    local scroll = WorldMapFrame and WorldMapFrame.ScrollContainer
    if not scrollHookInstalled and type(scroll) == "table"
        and type(scroll.MarkCanvasDirty) == "function" then
        Hook(scroll, "MarkCanvasDirty", function(self)
            TaintWatch:CheckWrite("ScrollContainer.currentScale", self, "currentScale")
            TaintWatch:CheckWrite("ScrollContainer.currentScrollX", self, "currentScrollX")
            TaintWatch:CheckWrite("ScrollContainer.currentScrollY", self, "currentScrollY")
        end)
        scrollHookInstalled = true
    end

    local blobPin = FindQuestBlobPin()
    if not blobHookInstalled and type(blobPin) == "table"
        and type(blobPin.OnMapChanged) == "function" then
        Hook(blobPin, "OnMapChanged", function(self)
            TaintWatch:CheckWrite("QuestBlobPin.mapAllowsBlobs", self, "mapAllowsBlobs")
        end)
        blobHookInstalled = true
    end
end

local function InstallHooks()
    if not globalHooksInstalled then
        globalHooksInstalled = true

        if QuestFrameDetailPanel and QuestFrameDetailPanel.HookScript
            and QuestDetailScrollChildFrame then
            QuestFrameDetailPanel:HookScript("OnShow", function()
                TaintWatch:CheckWrite("QuestDetailScrollChildFrame.alphaDependentText",
                    QuestDetailScrollChildFrame, "alphaDependentText")
            end)
        end

        Hook(ObjectiveTrackerFrame, "MarkDirty", function(self)
            TaintWatch:CheckWrite("ObjectiveTrackerFrame.dirty", self, "dirty")
        end)

        HookGlobal("UnitFrame_UpdateTooltip", function(self)
            TaintWatch:CheckWrite("UnitFrame.UpdateTooltip", self, "UpdateTooltip")
        end)

        for _, name in ipairs({ "ShowUIPanel", "HideUIPanel", "CloseSpecialWindows" }) do
            HookGlobal(name, function(frame)
                local isFrame = type(frame) == "table" and type(frame.GetName) == "function"
                    and not (frame.IsForbidden and frame:IsForbidden())
                TaintWatch:Note("[event] " .. name, isFrame and frame:GetName() or nil)
            end)
        end
    end
    InstallMapHooks()
end

function TaintWatch:IsEnabled()
    return active
end

--- Starts recording for this session. Plain capture polls and records actions.
--- `withHooks` also installs post-hooks for write stacks; those hooks run inside
--- Blizzard execution and can add taint until the next reload.
function TaintWatch:Enable(withHooks)
    if withHooks then
        hooksActive = true
    end
    if active then
        if hooksActive then
            InstallHooks()
        end
        return true
    end
    if type(issecurevariable) ~= "function" then
        print("|cffffd100Forever Quest Pins:|r taint capture needs issecurevariable, which this client does not expose.")
        return false
    end
    active = true
    polledValues = TaintWatch:GetWatchedValues()
    if hooksActive then
        InstallHooks()
    end
    if C_Timer and type(C_Timer.NewTicker) == "function" and not pollTicker then
        pollTicker = C_Timer.NewTicker(POLL_INTERVAL, Poll)
    end
    return true
end

function TaintWatch:Disable()
    active = false
    if pollTicker and pollTicker.Cancel then
        pollTicker:Cancel()
    end
    pollTicker = nil
end

function TaintWatch:FormatNotes(now)
    local lines = {}
    for i = #notes, 1, -1 do
        local note = notes[i]
        lines[#lines + 1] = ("  -%.1fs %s%s%s%s"):format(
            now - note.time,
            note.label,
            note.detail ~= nil and (" " .. tostring(note.detail)) or "",
            note.count > 1 and (" x" .. note.count) or "",
            note.combat and " (combat)" or ""
        )
    end
    if #lines == 0 then
        return "  none"
    end
    return table.concat(lines, "\n")
end

function TaintWatch:FormatFirstActions(now)
    local actions = {}
    for label, action in pairs(firstActions) do
        actions[#actions + 1] = {
            label = label,
            time = action.time,
            detail = action.detail,
            combat = action.combat,
        }
    end
    table.sort(actions, function(a, b) return a.time > b.time end)
    local lines = {}
    for i = 1, #actions do
        local action = actions[i]
        lines[#lines + 1] = ("  -%.1fs %s%s%s"):format(
            now - action.time,
            action.label,
            action.detail ~= nil and (" " .. tostring(action.detail)) or "",
            action.combat and " (combat)" or ""
        )
    end
    if #lines == 0 then
        return "  none"
    end
    return table.concat(lines, "\n")
end

function TaintWatch:GetReport()
    if not active and #captures == 0 and #otherCaptures == 0 then
        return ""
    end
    local now = GetTime()
    local lines = {
        "Taint capture (write hooks: " .. (hooksActive and "on" or "off") .. "):",
    }
    if #captures == 0 then
        lines[#lines + 1] = "  none from " .. ADDON_NAME
    end
    for _, capture in ipairs(captures) do
        lines[#lines + 1] = ("  -%.1fs %s <- %s%s"):format(
            now - capture.time, capture.label, capture.taintedBy,
            capture.combat and " (combat)" or "")
        lines[#lines + 1] = "  Actions before it:"
        lines[#lines + 1] = capture.notes
        if capture.stack then
            lines[#lines + 1] = "  Stack:"
            lines[#lines + 1] = "    " .. capture.stack:gsub("\n", "\n    ")
        end
    end
    for _, capture in ipairs(otherCaptures) do
        lines[#lines + 1] = ("  -%.1fs %s <- %s%s"):format(
            now - capture.time, capture.label, capture.taintedBy,
            capture.combat and " (combat)" or "")
    end
    lines[#lines + 1] = "First time of each addon action this session:"
    lines[#lines + 1] = TaintWatch:FormatFirstActions(now)
    lines[#lines + 1] = "Last actions and events:"
    lines[#lines + 1] = TaintWatch:FormatNotes(now)
    return table.concat(lines, "\n")
end
