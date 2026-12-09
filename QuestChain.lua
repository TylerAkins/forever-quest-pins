-- Quest chain lookups for map pin tooltips, derived from the prerequisite
-- lists the quest records already carry. A quest's follow-ups are the quests
-- that name it in sourceQuestGroup or sourceQuestSingle.

local _, ns = ...

local MAX_DEPTH = 30
local MAX_QUESTS = 30
local NO_FOLLOW_UPS = {}

ns.QuestChain = {}

local followUps = {}
for questID, record in pairs(ns.Quests or {}) do
    for _, key in ipairs({ "sourceQuestGroup", "sourceQuestSingle" }) do
        local sources = record[key]
        if sources then
            for i = 1, #sources do
                local source = sources[i]
                local list = followUps[source]
                if not list then
                    list = {}
                    followUps[source] = list
                end
                list[questID] = true
            end
        end
    end
end

local function ListedQuests(ids, skipBreadcrumbs)
    if not ids then
        return nil
    end
    local shown = {}
    for i = 1, #ids do
        local id = ids[i]
        local data = ns.Quests and ns.Quests[id]
        if not (skipBreadcrumbs and data and data.isBreadcrumb) then
            shown[#shown + 1] = id
        end
    end
    return #shown > 0 and shown or nil
end

--- Direct prerequisites: the quests that are all required, then the quests
--- of which any one is enough. Breadcrumbs are left out of the second list
--- because they only point the way to this quest.
function ns.QuestChain.Prerequisites(questID)
    local data = ns.Quests and ns.Quests[questID]
    if not data then
        return nil, nil
    end
    return ListedQuests(data.sourceQuestGroup), ListedQuests(data.sourceQuestSingle, true)
end

--- Whether any follow-up of these quests is still unseen.
local function HasUnseenFollowUps(questIDs, seen)
    for _, id in ipairs(questIDs) do
        for followUpID in pairs(followUps[id] or NO_FOLLOW_UPS) do
            if not seen[followUpID] then
                return true
            end
        end
    end
    return false
end

--- Every quest that follows this one in a chain, nearest first. Each entry
--- is { id = questID, indent = levels to indent }. Indent only grows at a
--- fork, so a straight chain reads as a flat list. The list stops at
--- MAX_QUESTS and MAX_DEPTH. The second result is true when quests were left
--- out.
function ns.QuestChain.After(questID)
    local seen = { [questID] = true }
    local indent = { [questID] = 0 }
    local result, cut = {}, false
    local level = { questID }
    for depth = 1, MAX_DEPTH do
        local nextLevel, children, parentOf = {}, {}, {}
        for _, id in ipairs(level) do
            local list = {}
            for followUpID in pairs(followUps[id] or NO_FOLLOW_UPS) do
                if not seen[followUpID] then
                    seen[followUpID] = true
                    list[#list + 1] = followUpID
                    parentOf[followUpID] = id
                end
            end
            if #list > 0 then
                table.sort(list)
                children[id] = list
                for _, child in ipairs(list) do
                    nextLevel[#nextLevel + 1] = child
                end
            end
        end
        if #nextLevel == 0 then
            break
        end
        table.sort(nextLevel)
        for _, id in ipairs(nextLevel) do
            if #result >= MAX_QUESTS then
                cut = true
                break
            end
            local parent = parentOf[id]
            local steps = indent[parent] + (#children[parent] > 1 and 1 or 0)
            indent[id] = steps
            result[#result + 1] = { id = id, indent = steps }
        end
        if cut then
            break
        end
        if depth == MAX_DEPTH then
            cut = HasUnseenFollowUps(nextLevel, seen)
        end
        level = nextLevel
    end
    return result, cut
end

