# Attribution

## Quest database

Quest coordinates, quest-giver and turn-in IDs, spawn points, restrictions, and related fields are read at runtime from the installed [QuestieDB](https://github.com/Questie/QuestieDB) Forever addon. QuestieDB is a hard dependency of Forever Quest Pins.

- QuestieDB: https://github.com/Questie/QuestieDB
- `Database/EventPolicy.lua`, `Database/QuestTagCorrections.lua`, and the other files under `Database/` are checked-in addon data
- QuestieDB's quest data remains owned by the QuestieDB project
- This repository does not claim ownership of the upstream quest data

QuestieDB is licensed under **GPL-3.0**. The addon code is **GPL-3.0-or-later**.

## Quest policy data

Holiday windows, the AQ war effort list, and instance and PvP tag corrections in `Database/EventPolicy.lua` and `Database/QuestTagCorrections.lua` were derived from [Questie](https://github.com/Questie/Questie) and frozen in this repository. They are no longer regenerated.

- Questie: https://github.com/Questie/Questie
- Questie is licensed under **GPL-3.0**
- The checked-in files keep this provenance in their headers

## World of Warcraft

World of Warcraft, its quests, and related names are trademarks and copyrights of Blizzard Entertainment, Inc.

## Addon code

Forever Quest Pins is original GPL-3.0-or-later code: a native-map overlay, nameplate quest icons, and a Lua runtime adapter that reads QuestieDB Forever data. The optional quest tracker creates a module from Blizzard's own `ObjectiveTracker` templates and mixins at runtime; no third-party tracker UI code is copied. HereBeDragons usage from other addons was not copied.

Nameplate objective icons read the client's unit tooltip. No third-party tooltip library is used.

Map pins use Blizzard’s `QuestNormal` atlas. The generated yellow, blue, and red-orange textures under `Media/` are original fallback art used only when the preferred atlas rendering fails.

## License

- Addon source: **GPL-3.0-or-later** ([LICENSE](LICENSE))
- Quest records: [QuestieDB](https://github.com/Questie/QuestieDB) (GPL-3.0)
- Checked-in holiday, event-window, and instance-tag data: derived from [Questie](https://github.com/Questie/Questie) (GPL-3.0) and frozen in this repository
