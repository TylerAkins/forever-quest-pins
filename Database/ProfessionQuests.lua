local ADDON_NAME, ns = ...

-- Quests that require a profession skill line in game even though QuestieDB's
-- requiredSkill field is empty. Values are QuestieDB profession skill-line IDs.
-- Beer Basted Boar Ribs (384) is sorted under Cooking but is available to every
-- character, so it is intentionally omitted.
ns.ProfessionQuests = {
    [8193] = 356, -- Master Angler (Fishing)
    [8194] = 356, -- Apprentice Angler (Fishing)
    [8221] = 356, -- Rare Fish - Keefer's Angelfish (Fishing)
    [8224] = 356, -- Rare Fish - Dezian Queenfish (Fishing)
    [8225] = 356, -- Rare Fish - Brownell's Blue Striped Racer (Fishing)
    [80241] = 164, -- The Origins of Smithing (Blacksmithing)
    [82656] = 165, -- Wild Leather Vest (Leatherworking)
    [82657] = 165, -- Wild Leather Vest (Leatherworking)
    [82662] = 164, -- The Way of the Weaponsmith (Blacksmithing)
    [85712] = 164, -- The Art of the Armorsmith (Blacksmithing)
    [85713] = 164, -- The Art of the Armorsmith (Blacksmithing)
    [97065] = 356, -- Tip the Scales - Keefer's Angelfish (Fishing)
    [97066] = 356, -- Tip the Scales - Brownell's Blue Striped Racer (Fishing)
    [97067] = 356, -- Tip the Scales - Dezian Queenfish (Fishing)
}
