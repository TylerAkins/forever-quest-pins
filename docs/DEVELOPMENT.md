# Development

Forever Quest Pins is a small World of Warcraft Forever addon (Interface **16001**). Players should read [README.md](../README.md). This file is for maintaining the repo, database, and releases.

Repository tools use Go 1.27 or later. The Lua runtime tests also require LuaJIT on `PATH`.

## Layout

| Path | Role |
|------|------|
| `ForeverQuestPins.toc` | Load order, Interface 16001, packager metadata |
| `Bindings.xml` | Key binding for using the tracked quest's special item |
| `Config.lua` | Saved variables, slash commands, settings panel |
| `TaintWatch.lua` | Opt-in taint action capture, field watch, and timeline used by `/fqp taint` |
| `SecureCalls.lua` | Secure delegate and secure call wrapper for Blizzard state writes |
| `Sparkle.lua` | Native quest item sparkle CVar, login and graphics-change reapply, combat deferral |
| `HiddenQuests.lua` | Per-character Shift-click hidden quest pins, stored in the account DB under `hiddenQuests["Name-Surname"]`; pre-1.1.0 realm-keyed buckets are adopted on first access |
| `Eligibility.lua` | Completion, log, source quests, breadcrumb follow-up hiding, NPC-offered quests |
| `Events.lua` | Holiday windows and AQ war effort phase state from checked-in policy |
| `MapPins.lua` | World-map start pins |
| `QuestChain.lua` | Prerequisite and follow-up lookups for the Shift-expanded pin tooltip, built from the quest records' source quest lists |
| `Nameplates.lua` | Quest start, turn-in, and objective icons on NPC nameplates |
| `Waypoints.lua` | Optional Blizzard / TomTom navigation and selected quest lifecycle |
| `QuestItemKeybind.lua` | Keybind that uses the special item on the tracked quest |
| `Breadcrumbs.lua` | Skipped-breadcrumb detection, warning dialog, and quest actions |
| `QuestLinks.lua` | Copy Wowhead URL menu entry for tracked quest blocks |
| `ChatQuestLinks.lua` | Turns Questie's plain-text chat links into clickable quest links |
| `MinimapButton.lua` | Draggable minimap button that opens Quest Finder and settings |
| `QuestFinder.lua` | Quest Finder window for breadcrumbs, available quests, and dungeon chains |
| `Localization.lua` | English source keys and translation tables for supported client locales |
| `AutoQuests.lua` | Optional auto-accept / auto-turn-in |
| `Core.lua` | Events and refresh |
| `Database/QuestieData.lua` | Runtime adapter that builds `ns.Quests` and `ns.ByMap` from QuestieDB at load |
| `Database/EventPolicy.lua` | Checked-in holiday windows, per-quest overrides, Lunar Festival years, disabled events, and AQ war effort fallback |
| `Database/QuestTagCorrections.lua` | Checked-in instance and PvP quest tag corrections |
| `Database/DungeonChains.lua` | Generated dungeon quests and required pre-quest chains from ForeverDungeonJournal |
| `Database/BookQuests.lua` | Hand-maintained library book pickup quest IDs for the collectible book category |
| `Database/ProfessionQuests.lua` | Hand-maintained profession skill-line overrides for QuestieDB quests missing `requiredSkill` |
| `Database/ZoneLevels.lua` | Hand-maintained zone level ranges copied from Leatrix Maps |
| `Database/BreadcrumbTargets.lua` | Hand-maintained breadcrumb quest to target-zone overrides |
| `Database/ExcludedQuests.lua` | Hand-maintained quest IDs that should never show map pins |
| `VERSION` | Current stable release used by automated version checks |
| `RELEASE_NOTES.md` | Curated notes for only the current release |
| `Media/QuestAvailable.tga` | Yellow fallback bang if `QuestNormal` fails |
| `Media/QuestBook.tga` | Bundled transparent book icon for book-only pins |
| `Media/QuestRepeatable.tga` | Blue fallback if the tinted `QuestNormal` atlas cannot be used |
| `Media/QuestAttunement.tga` | Red-orange fallback for dungeon and raid quests |
| `cmd/fqp` | Go command-line entry point for repository tools |
| `internal/release/` | Validates automated patch releases |
| `internal/foreverupdate/` | Blizzard build feed to TOC compatibility release |
| `internal/addontools/` | Addon compiler, settings repair, and fallback TGA generation |
| `.pkgmeta` | [BigWigs packager](https://github.com/BigWigsMods/packager) rules |

## Database

Quest coordinates, starters, turn-in targets, and restrictions are read from [QuestieDB](https://github.com/Questie/QuestieDB) Forever data at addon load. QuestieDB is a hard dependency (`## Dependencies: QuestieDB`). `Database/QuestieData.lua` asks for contract 6 through `GetLibQuestieDB` and falls back to the `LibQuestieDB` global on releases before 1.1.12, where it checks contract 5 with `RequireContract`. There is no committed quest table and no database build step.

`Database/QuestieData.lua` runs after the checked-in policy files and builds the same `ns.Quests[questID]` records and `ns.ByMap[mapID]` lists the rest of the addon uses. It reads the `Quest`, `Npc`, `Object`, and `Item` entities and the `ZoneDB` support tables from `ns.LibQuestieDB`. The build is eager and synchronous: about 6,000 Forever quests take roughly 65 ms under LuaJIT on a development machine, and the result is kept for the session. `/reload` rebuilds it, so a QuestieDB update applies without an addon release.

The adapter keeps the old record shape. `sourceQuestGroup` is AND, `sourceQuestSingle` is OR with `sourceQuestNumRequired`, `coords` holds additional spawn points, and `zone` is QuestieDB's assigned quest zone resolved to a UiMapID. Coordless records stay in the index for tooltips and prerequisites but are excluded from `ns.ByMap`; gossip-learned starts fill their coordinates at runtime. `startsFromItem` marks quests whose only starter is an item that NPCs or objects drop. Turn-in NPC and object ids are shown on NPC tooltips when the quest is active and complete. Nameplate objective icons use the client's unit tooltip (`C_TooltipInfo.GetUnit`) instead of generated objective NPC data.

QuestieDB has no holiday calendar, so `Database/EventPolicy.lua` is checked in. It carries year-less `{ month, day, hour, minute }` windows, per-quest overrides such as the Winter Veil presents, the Lunar Festival year table, disabled events, and the AQ war effort fallback list. The data was originally derived from Questie and is frozen here. Holiday membership is derived first from QuestieDB quest sort keys; `byQuest` is the override/fallback for quests whose sort key is generic or non-holiday. Darkmoon Faire stays disabled: it has no Forever faire window and most of its records mix Mulgore and Elwynn coordinates. Lunar Festival windows end at the pinned year; later years hide with `lunar-year-unknown`.

`Database/QuestTagCorrections.lua` is checked in because QuestieDB has no equivalent static tag field for every quest. It was originally derived from Questie and is frozen here. It gives the runtime a static dungeon, raid, or PvP hint when `C_QuestLog.GetQuestTagInfo` is missing or slow. The adapter also derives instance status from the raid flag, a dungeon quest zone, and `Database/DungeonChains.lua`; the client tag API remains the first check.

`Database/BookQuests.lua` is hand-maintained. QuestieDB quest records still do not identify the library pickup quests reliably. The list matches the quests whose objective is "Collect '<book title>' and bring it to ..." and excludes the Friend of the Library turn-ins (78150, 79536, 82208, 84394). `TestBookQuestListContract` pins the 40 IDs and fails when the list changes.

`Database/ZoneLevels.lua` is hand-maintained from Leatrix Maps' "Level range table" under **Show zone levels**. Quest Finder prefers these ranges. City entries are `false`, which suppresses a computed range. Maps Leatrix does not list fall back to the minimum levels of quests with starts in that zone.

`Database/BreadcrumbTargets.lua` is hand-maintained. Quest Finder derives a breadcrumb's target zone from the record's stored `breadcrumbForQuestId` target and from follow-up quests that list it in `sourceQuestSingle` or `sourceQuestGroup`. Add an override there when the follow-up starts outside the zone the breadcrumb is meant for, or when the follow-up is missing. Values are a UiMapID or a list of map IDs. Shared eligibility hides a breadcrumb once its `breadcrumbForQuestId` target is completed or in the quest log.

Shared eligibility hides quests whose `requireSkill` is a profession skill line the character does not have. `Database/ProfessionQuests.lua` is hand-maintained for profession-restricted quests whose QuestieDB `requiredSkill` is empty; the adapter fills the record only when QuestieDB has no skill. QuestieDB `requiredSkill` values are skill-line IDs; a few collide with spell IDs (197 is both Tailoring and Two-Handed Axes, 202 is both Engineering and Two-Handed Swords), so known profession skill lines are checked before `IsPlayerSpell` and `IsSpellKnown`. Specialization spell IDs outside the profession skill-line set still use the spell checks, and missing profession data keeps the quest visible.

`Database/ExcludedQuests.lua` is hand-maintained and remains the source of truth for quests that should never show map pins. The QuestieDB conversion does not replace or regenerate it.

Quest Finder's Loremaster bar counts quests assigned to the selected zone, including chain steps with no start coordinates. It uses the record's `zone` first and falls back to start coordinates. It keeps quests that match the player's faction, race, and class, and excludes repeatable, monthly, seasonal, and profession quests. Completed counts come from the quest completion API.

Quest Finder caches each built entry list by tab, zone, dungeon, **Show all**, expanded dungeon groups, and whether search is active. Quest, level, skill, and zone events clear the cache. The scroll position survives a quest-event refresh and resets only when the tab, zone, dungeon, or **Show all** changes. The all-zones available list stops at 800 rows and starts with a notice that reports the full total.

`Database/DungeonChains.lua` comes from a local ForeverDungeonJournal install, not QuestieDB. It carries each dungeon's quest list, the required pre-quest chain, and the journal's start coordinates. The checked-in file is from ForeverDungeonJournal 4.0.3. Regenerate it after a journal update:

```bash
luajit tools/generate-dungeon-chains.lua \
  "/Applications/World of Warcraft/_forever_/Interface/AddOns/ForeverDungeonJournal" \
  Database/DungeonChains.lua
```

The addon marks chain quests as dungeon quests, so a normal outdoor pre-quest that unlocks a dungeon step uses the dungeon pin color and the **Show dungeon / raid quest pins** filter.

The generator loads `Data/QuestMaps.lua` before `Data/QuestChains.lua`, then takes a start location from the dungeon quest's `startMap`, `QUEST_PREREQ_DETAILS[id].map`, or `QUEST_START_MAPS[id]` in that order. It stops with an error when `QUEST_START_MAPS` is empty, so a missing data file cannot silently drop start locations. `TestDungeonChainGeneratorStartMaps` builds a small journal fixture and covers each lookup and that failure.

### QuestieDB updates

QuestieDB releases do not require an addon build or release. Install the new QuestieDB version and `/reload`; the adapter reads the installed data. The client still enforces the hard dependency, so QuestieDB must be present and enabled.

## Forever interface updates

Workflow **Update Forever interface** (`.github/workflows/update-forever-interface.yml`):

- Runs Wednesday at 12:00 UTC, after the US Tuesday and EU Wednesday maintenance windows
- Reads Blizzard's live `wowf` product feed (not the `wow_classic_beta` beta/PTR feed) and converts versions such as `1.60.1.69913` to Interface `16001`
- Ignores build-only changes when the calculated Interface is unchanged
- Opens or refreshes the reviewed `forever-interface-update` PR with the TOC, next patch version, changelog entry, and current release notes
- Closes that fixed PR if the current Interface is already supported on `main`
- Publishes the prepared GitHub and CurseForge release only after a human merges the PR

Run it manually from `main` when an out-of-cycle Forever patch lands. `wow_classic_beta` is Blizzard's beta/PTR client feed, so keep the live `wowf` feed. If Blizzard moves the live client to another product, change the single `VersionsURL` constant in `internal/foreverupdate/update.go` rather than falling back to another WoW flavor.

## Tests

```bash
go test ./...
go vet ./...
```

The Go Lua-runtime tests require LuaJIT on `PATH`. On macOS with Homebrew, install it with `brew install luajit`; CI installs the Ubuntu `luajit` package. The QuestieDB adapter tests stub `GetLibQuestieDB` with a library that exposes the `Quest`, `Npc`, `Object`, and `Item` entities and zone support strings, so they run without a game client or a QuestieDB install.

CI (`validate`) runs the Go tests, checks release intent, and dry-runs the packager. The quest index is built from QuestieDB at runtime; there is no database regeneration step.

## Localization

`Localization.lua` holds the English source strings as table keys and translations for `esES`, `esMX`, `deDE`, `frFR`, `ptBR`, `zhCN`, `zhTW`, `koKR`, `itIT`, and `ruRU`. The `esMX` client reuses the `esES` table and applies Latin American dungeon terms at load time. A missing key falls back to the English text.

Add player-facing text through `ns.L["..."]` and add the same English key to every locale table. `TestEveryLocaleCoversEveryUsedString` scans the Lua files listed in the TOC and fails when a locale misses a key that code uses. The Lua runtime tests also check placeholder order, `/fqp` command names, and that every Spanish key exists in each other locale.

The fail-fast QuestieDB dependency and contract diagnostics in `Database/QuestieData.lua` stay in English: they name an addon installation problem and appear only when the quest index cannot be built.

Keep format placeholders (`%s`, `%d`, `%%`) in the same order, keep `/fqp` command names unchanged, and keep color codes such as `|cffffd100` intact. `Quest Finder`, `Blizzard`, `Wowhead`, `Questie`, and `TomTom` stay in English. Translate `Loremaster` with the official World of Warcraft term for the locale.

Contributor requirements and the supported locale list are in [CONTRIBUTING.md](../CONTRIBUTING.md).

## Local builds

After editing `CHANGELOG.md` for a player-facing release, run `go run ./cmd/fqp generate-news` and include `WhatsNew.lua` in the change. The generator selects the latest release with player-facing entries. The Go tests check that the generated file is current.

Build a clean, directly installable addon folder with:

```bash
go run ./cmd/fqp compile-addon
```

Each run deletes the previous `.compiled/ForeverQuestPins` directory and recreates it from the file list in `internal/addontools/addontools.go`, which must match `.pkgmeta`. Add a new root-level shipped file to that list, or the compiled build and the packaging test will leave it out. The generated TOC uses the current Git description as its version. Copy `.compiled/ForeverQuestPins` directly into the client's `Interface/AddOns` directory.

Use `go run ./cmd/fqp compile-addon --dry-run` to list the files without changing `.compiled/`.

## Other repository tools

Run the Blizzard compatibility updater with `go run ./cmd/fqp update-interface`. It fetches the current live `wowf` version feed and prepares release files only when the interface changes. Use `--versions-file /path/to/feed` to test a saved response, or `--dry-run` to preview it.

Validate release metadata with `go run ./cmd/fqp release validate-notes --version VERSION`, `go run ./cmd/fqp release validate ...`, or `go run ./cmd/fqp release validate-tag ...`. The automated workflows use the validation commands when deciding whether a reviewed patch release is valid.

Regenerate fallback textures with `go run ./cmd/fqp generate-icon`. Repair local account settings with `go run ./cmd/fqp repair-settings --addon /path/to/ForeverQuestPins --saved /path/to/SavedVariables/ForeverQuestPins.lua`; add `--apply` only after closing WoW completely. The tool previews by default and never modifies the saved settings file.

## Releases

| Channel | Trigger | Result |
|---------|---------|--------|
| Stable | Push an annotated `v*` tag, or merge a prepared Forever Interface PR | Numbered GitHub Release and CurseForge package |
| Preview | Merge to `main` or manually run the Release workflow | Commit-specific GitHub Actions artifact |

Only stable tags are distributed to players. Preview builds are for testing and do not push or move a Git tag. Do not point players at GitHub's “Source code” archives; the packager zip is the installable addon.

`.pkgmeta` ships addon Lua, `Database/*.lua`, `Media/`, `LICENSE`, `README.md`, `ATTRIBUTION.md`, `CHANGELOG.md`, and `RELEASE_NOTES.md`. It does **not** ship `VERSION`, `CURSEFORGE_DESCRIPTION.md`, `tests/`, `cmd/`, `internal/`, or `.github/`.

The packager uploads `RELEASE_NOTES.md` as the release changelog instead of generating notes from Git commits. This prevents commit metadata from appearing on CurseForge and avoids publishing the full release history. Automated Forever Interface PRs replace this file with only their prepared release entry. CI requires that entry to match `VERSION` and rejects email addresses.

All stable releases must update `VERSION` to match the tag. Automated Forever Interface PRs do this, and merging one creates the tag. For other releases, including changes to checked-in policy or custom data, update `VERSION`, `CHANGELOG.md`, and `RELEASE_NOTES.md` in the release PR before creating the tag.

Normal feature, policy, and documentation PRs may merge without changing `VERSION`. CI only enforces release preparation when the TOC Interface value changes. Maintainers decide when to tag a stable release.

## CurseForge

CurseForge uses its [native automatic packager](https://support.curseforge.com/support/solutions/articles/9000197281-automatic-packaging). GitHub Actions does not upload to CurseForge.

Project configuration:

1. Set **Source Code** to the public GitHub repository.
2. Set **Automatic Packaging** to package new tagged commits, not all commits.
3. In **Relations**, mark **QuestieDB** as a required dependency.
4. Generate a dedicated CurseForge API token for the repository webhook.
5. In GitHub repository settings, add a webhook for push events with this payload URL:

   ```text
   https://www.curseforge.com/api/projects/{projectID}/package?token={token}
   ```

6. Keep the webhook defaults and verify its initial delivery succeeds.

The payload URL contains the API token. Never commit it, add it as an Actions secret, paste it into an issue, or include it in logs. Revoke and replace the token if the URL is exposed.

The native packager reads `.pkgmeta` and replaces `@project-version@` with the pushed tag. A normal tag such as `v0.1.22` is a Release; tags containing `beta` or `alpha` receive the corresponding CurseForge status. Do not add `X-Curse-Project-ID` solely for native packaging.

The project long description is maintained in `CURSEFORGE_DESCRIPTION.md`. Paste the section below its separator into the CurseForge project page when it changes.

License on CurseForge: **GPL-3.0-or-later**. Credit QuestieDB for the quest data and Questie for the checked-in holiday and instance-tag policy data. See [ATTRIBUTION.md](../ATTRIBUTION.md).

## Pin textures

Normal map pins call `SetAtlas("QuestNormal", false)` at a fixed 24px size. Special pins use the same atlas with desaturation and a vertex tint: red-orange for dungeon/raid, `RAID_CLASS_COLORS` / `C_ClassColor` for class-only stacks, copper `(1.00, 0.65, 0.20)` for profession-only stacks, and blue for repeatable-only stacks. Pins whose quests are all library book pickups use `Media/QuestBook.tga` with a subtle black drop shadow when the **Show book icon for book quest pins** option is on; a stack mixed with a normal quest keeps the normal marker. Rogue class pins also draw a near-black tinted `QuestNormal` on the ARTWORK fill layer, offset 1px down-right, so class yellow does not look like a normal start. Priority is instance, class, profession, book, repeatable, then normal; mixed stacks stay yellow, and a repeatable quest in a multi-quest stack adds `(Repeatable)` to its tooltip line. Instance classification asks `C_QuestLog.GetQuestTagInfo`, falls back to the checked-in tag corrections, then to the static `isInstanceQuest` flag. Bundled yellow, blue, and red-orange TGAs remain as fallbacks, followed by `QuestDaily` for repeatable pins. Do not bind `Interface\GossipFrame\AvailableQuestIcon` on the map: on Forever that path can succeed with no pixels and hide working art.

Addon map pins live on `ForeverQuestPinsMapPinLayer`, an addon frame anchored over the map canvas inside `ForeverQuestPinsMapPinClip`. They never enter Blizzard's MapCanvas pin pools, and they are never children of the canvas. Calling `WorldMapFrame:AcquirePin` from addon code adds our template to the canvas `pinPools` table, while parenting our frames to the canvas changes its child list. Both are shared Blizzard state that addon code should not write, and either can taint Blizzard's pin placement in combat. Keep pin creation on our layer and add regression cases that fail if `AcquirePin` is called or a pin is parented to the canvas.

Same-map data and filter refreshes stage the desired pin set without touching the visible frames, then commit by reusing matching frames and changing only added, removed, or updated stacks. Do not clear the active pins at the start of a same-map refresh. New frames stay hidden until their position, size, and texture are complete. Reused frames apply position and size changes before repainting, so the new-quest highlight gradient matches the current height. A matched frame is shown again if commit includes it after an individual hide. A live-snapped position carries across a refresh only when the primary quest and quest giver stay the same. The commit keeps the existing combat and map-access checks: if combat starts while a refresh is staged, discard it, leave the current pins on their layer, and let the post-combat refresh stage a new set. A staged set owns only its records until commit, so cancelling it must not change the active pins. `Clear` also cancels a staged set so its timer cannot repopulate cleared pins. A newer data or filter refresh request cancels staged work immediately, except quest-level loads, which MapPins defers until the active paint finishes. During Core's debounce, reasons are prioritized from data and filter changes, to quest hiding, to map layout and canvas retries, to display updates. A lower-priority request does not replace or cancel a stronger pending reason. A display refresh that arrives while same-map staged work is active leaves that job running and only repositions existing pins. Display repositioning also restores a hovered pin's spawn cloud after the scale change hides it. The first paint of a map commits each batch so pins appear while the scan continues; a refresh with active pins waits for the complete staged set before committing. Closing the map or entering an instance cancels staged work. A data refresh requested under a dungeon overlay clears the hidden set; closing the overlay then requests a clean refresh.

The clip frame stays on `UIParent` so pins keep their own frame strata, alpha, and draw order. A 1px `ForeverQuestPinsMapPinWatcher` child of `WorldMapFrame` mirrors the map's visibility through `OnShow`/`OnHide`, and clears hover state, the gamepad tooltip, and the spawn cloud on hide. The spawn-cloud dots are children of the same clip frame, so hovering a clustered pin cannot paint spawn rings outside the visible map. That makes closing the map hide the pins immediately, even in combat when the watcher deliberately skips every map call. In combat the pins hide, because a zoom or map change cannot be reflected without reading map state that would taint Blizzard's pin placement; they return after combat when the normal refresh has repositioned them. The clip frame covers the scroll viewport, not the zoomable canvas, and hides pins outside the visible map while OpenMap zooms or pans. Map pins also stay hidden while another addon draws its own dungeon map over the world map, because `WorldMapFrame:GetMapID()` still reports the zone or continent underneath. Any shown, mouse-taking frame that covers the scroll viewport is treated as a map overlay, which covers map addons generically. OpenMap's `OpenMapDungeonView`, Dungeon Journal's `IsWorldMapOverlayAttached()`, and Leatrix Maps' dungeon art or `IsDungeonMapShown()` are also checked explicitly with `pcall` because they do not sit directly on the scroll container or keep their state private. Restore or refresh the pins when the overlay closes. Outside OpenMap's stitched mode, coordinates are projected only onto the viewed map or one of its descendants, so viewing a dungeon cannot pull in its parent zone's pins, and projected coordinates outside the viewed map are dropped. Map hierarchy lookups are cached per viewed map so a repaint does not repeat the parent walk for every coordinate. While `IsInInstance()` is true, `Refresh` clears the pin set and keeps the layer hidden, and the watch requests a clean repaint when the player leaves, so a dungeon map never shows outdoor pins.

Never post-hook `WorldMapFrame`. A `hooksecurefunc` post-hook runs inside Blizzard's map execution, so the rest of that execution inherits the addon's taint. In 1.1.1 the `Show`, `Hide`, `OnMapChanged`, `OnCanvasScaleChanged`, and `SynchronizeDisplayState` hooks made `SetDisplayState` write the quest log list and scroll container fields after `ShowUIPanel` as ForeverQuestPins. The next map opened in combat read those fields while placing its pins, and the client refused `SetPassThroughButtons` and `SetPropagateMouseClicks` with this addon named. Open, close, map changes, and canvas scale changes are watched from `mapWatch`'s `OnUpdate`, which runs in the addon's own execution. The watch returns before calling any map method during combat, including `IsShown`, because reading the map there taints Blizzard's pin placement just like writing it. The first post-combat poll notices an open or close, so opening the map in combat cannot taint Blizzard's pin placement.

## Blizzard map and quest-log calls

Do not call these from addon code. They write Blizzard's map, quest log, or tracker state and leave it tainted for the session, which blocks the protected pin calls later:

- `WorldMapFrame:SetMapID`, `WorldMapFrame:Show`, `WorldMapFrame:Hide`
- `QuestMapFrame_OpenToQuestDetails`
- `ObjectiveTrackerFrame:Update`
- `HideUIPanel(QuestFrame)` or `HideUIPanel(QuestLogFrame)`

Use the client's own entry points instead: `C_Map.OpenWorldMap`, `C_QuestLog.SetSelectedQuest`, `HideUIPanel(WorldMapFrame)` with `UISpecialFrames`, and `ObjectiveTrackerFrame:Show`, `Hide`, or `SetAlpha`. Open the quest log only out of combat.

**Hide quest tracker in combat** saves `ObjectiveTrackerFrame:GetAlpha()` when combat starts and sets alpha to 0 directly. A restore that fails keeps the saved alpha pending and retries from the core frame's `OnUpdate` every half second, so one failed write cannot leave the tracker hidden for later combats. The alpha writes do not use the secure-call path, so a client without one still hides and restores the tracker.

Super-track and user-waypoint writes go through `ns.SecureCall` or `ns.TrySecureCall` in `SecureCalls.lua`, so the write runs in secure execution when the client provides it. `Waypoints.lua` uses that path and adds a TaintWatch note around each write. A refused secure write reports failure and does not fall back to an addon-execution write.

Call `ns.TaintWatch:Note(label, detail)` before every other Blizzard call that can write map, quest-log, tracker, or unit-frame state. The notes become the timeline in the capture report.

The pin filters live in Blizzard's world map tracking menu (`MENU_WORLD_MAP_TRACKING`). Register the menu callback from `ns.TryRegisterWorldMapDropdown` after `Blizzard_WorldMap` loads; the map rebuilds that menu from `OnShow`. The callback runs during that rebuild, inside Blizzard's map execution, so `ns.SecureDelegate` wraps it to keep the menu build out of addon execution. `QuestLinks.lua` uses the same wrapper for the objective tracker menu. The addon no longer draws a second filter button or list over the map.

`/fqp taint` scans the map, quest log, tracker, and target frames with `issecurevariable` and names the addon that last wrote each tainted field. Run it before `/reload` after a block and check that no map field is tainted. The scan also reports the fields Blizzard writes just before its protected calls: map scroll state, pin pools, quest blob pin state, quest details, tracker layout, and managed frame containers.

Capture is opt-in. `/fqp taint capture on` records the action timeline and polls the watched fields without installing hooks, so it cannot add map or unit taint. Run it, reproduce the block, then run `/fqp taint`. The report lists the tainted fields, the addon that wrote them, the actions before each capture, and the session timeline. Capture stays on until `/reload` or `/fqp taint capture off`. The same scan runs on `ADDON_ACTION_FORBIDDEN`, so enable capture before reproducing the raid-marker failure. The automatic scan waits for combat and other restricted actions to end, since reading the map during them can add taint.

`/fqp taint capture hooks` also installs post-hooks to capture the writer stack. Those hooks run inside Blizzard's execution, so the rest of that execution inherits the addon's taint. The map, quest log, and unit-frame fields can then be reported as tainted by this addon when the hook is the actual writer. Use hook mode only for fields that cannot be checked any other way, and do not use a hook-mode scan to diagnose the map or marker errors. Hook callbacks stay installed until `/reload`, even after `/fqp taint capture off`.

The skipped-breadcrumb dialog no longer abandons the quest from addon code. Selecting a quest with `C_QuestLog.SetSelectedQuest` makes the quest log write `DetailsFrame.questID` and related fields under the addon's taint; the map reads them while placing pins in combat and refuses `SetPassThroughButtons`. The dialog tells the player to abandon from the quest log and sets a waypoint to the skipped breadcrumb through `ns.TrackQuest` when the quest disappears. The dialog's **Set Waypoint** action remains. A waypoint failure reports the reason but does not block the dialog.

The addon keeps each pin's center for its own hover lookup and draws the Shift-expanded quest chain on its own tooltip, `ForeverQuestPinsGamepadTooltip`, so the game's shared tooltip is never re-aligned. Gamepad UI uses the same frame for hover. Only the chain lines are set to left alignment, because the client has no `GameTooltip:GetLineCount`, and the alignment is restored when the chain closes or the hover ends. Verify in game by hovering a pin with and without Shift, hovering an item afterwards to confirm its tooltip is unchanged, and by hovering an addon pin with the controller, then closing the map; confirm the tooltip works and no blocked-action popup appears. Do not test with `/console taintLog` on: on Forever it breaks post-hooked methods and does not produce a usable log.

## Support split

- Pin / eligibility / auto-quest / NPC tooltip bugs belong in this repo’s issues
- Wrong coordinates or missing Forever quests belong in [QuestieDB](https://github.com/Questie/QuestieDB) Forever data
- Wrong holiday membership, event windows, instance tags, or custom exclusions belong in this repo’s issues and checked-in `Database/` data

## Waypoint providers

Blizzard Map Pins is the default. Start clicks use zone coordinates, normalized
from the database's 0–100 units, with `UiMapPoint.CreateFromCoordinates`,
`C_Map.SetUserWaypoint`, and optionally `C_SuperTrack.SetSuperTrackedUserWaypoint`.
On acceptance, `C_SuperTrack.SetSuperTrackedQuestID` hands objective and turn-in
navigation to Blizzard. Those writes run through `ns.SecureCall` and are recorded
with TaintWatch. TomTom receives the location returned by
`C_QuestLog.GetNextWaypoint` and updates on quest-log / POI refreshes.
Unavailable coordinates remove the old TomTom target until new data arrives.

References checked during implementation:

- [Blizzard map API documentation](https://github.com/Gethe/wow-ui-source/blob/live/Interface/AddOns/Blizzard_APIDocumentationGenerated/MapDocumentation.lua)
- [Blizzard quest location API documentation](https://github.com/Gethe/wow-ui-source/blob/live/Interface/AddOns/Blizzard_APIDocumentationGenerated/QuestLogDocumentation.lua)
- [Blizzard super-tracking API documentation](https://github.com/Gethe/wow-ui-source/blob/live/Interface/AddOns/Blizzard_APIDocumentationGenerated/SuperTrackManagerDocumentation.lua)
- [Adventure Guide Forever](https://github.com/cjber/adventure-guide-forever), which documents native waypoint guidance as its optional-provider fallback

The published Classic and Classic Beta API snapshots omit the retail user
waypoint functions. Check actual Forever support with `/fqp apis`; runtime
capability checks report unsupported clients/maps. TomTom signatures and options
were also verified against the locally installed Forever-compatible TomTom.
The user verified that `/console showInGameNavigation 1` enables Forever's
native floating navigation marker. The Navigation checkbox reads and writes
that shared CVar directly, so it reflects changes from the console or other
addons and does not overwrite the player's choice on login. Verify presentation
in game.

`ns.TrackQuest`, `ns.UpdateWaypoint`, and `ns.ClearWaypoint` refuse to write while
`AddOnActionsRestricted()` is true. A super-track or user waypoint write from
addon code in combat taints the map's pin refresh. Existing tracking resumes on
the post-combat refresh; a new tracking click in combat reports that tracking is
unavailable.

In-game verification: choose Blizzard Map Pins with TomTom disabled, click a
start on both its zone map and a parent map, accept it, progress its objectives,
and turn it in. Repeat with TomTom selected. Check changing provider, manually
replacing a Blizzard pin, abandoning a selected quest, and reloading the saved
provider setting. Stacked start markers select their first quest.

## Quest tracker links

`QuestLinks.lua` appends **Copy Wowhead URL** to `MENU_QUEST_OBJECTIVE_TRACKER`.
Forever's menu does not supply quest context, so secure post-hooks on the tracker
header enter/leave methods identify the hovered block. The menu action captures
its quest ID before the block can be recycled. This supports mouse right-clicks
on Blizzard's quest titles; gamepad menus without a hovered header are unchanged.

The menu tag, hover methods, owner, and popup edit box contract were checked
against the [Forever Blizzard UI source at 734f065](https://github.com/Gethe/wow-ui-source/tree/734f065329cff4992835b01a84f210a297db91b6),
including `Blizzard_QuestObjectiveTracker.lua`, `Blizzard_ObjectiveTrackerModule.lua`,
`Blizzard_StaticPopup/StaticPopup.lua`, and `Blizzard_StaticPopup_Game/GameDialog.lua`.
Runtime tests cover URL selection, invalid IDs, delayed initialization, menu scope,
and capturing the selected quest independently of later hover changes.

In game, right-click two different tracked quest titles and copy each URL. Confirm
the Forever quest IDs, existing tracking/details/share/abandon actions, Escape
closing the copy dialog, and behavior after `/reload`. Combat and taint behavior
require client verification.

## Quest item sparkles

`Sparkle.lua` keeps the client's native quest item sparkle enabled. It writes one
CVar, `outlineModeShowLootEffectWhenDisabled`. Never read or write
`graphicsOutlineMode`, `outlineMode`, or any other outline CVar: those remove the
player's Self Highlight outline, and earlier sparkle addons were changed for that
reason. The client has one switch for quest items and quest givers, so enabling
the option makes quest givers sparkle too.

- The option is `sparkleQuestItems`, default off, and the setup guide offers it
  on the **Navigation** page. It uses the normal defaults and settings mirror, so
  existing installs keep a saved on value and gain the key only when missing.
- `ns.ApplySparkleSetting` runs at `PLAYER_LOGIN`, again after five seconds, and
  one second after `CVAR_UPDATE` for `graphicsquality` or `raidgraphicsquality`.
  Graphics presets reset the CVar, which is why the delayed reapply exists.
- With the option off, both of those paths leave the CVar alone, so a fresh
  install never writes it and a player who set the sparkle in the game's graphics
  options keeps that choice.
- A write during combat is deferred to `PLAYER_REGEN_ENABLED`.
- Turning the option off calls `ns.DisableSparkleSetting`, which writes `"0"` and
  prints one restart notice per off period. The client keeps drawing sparkles
  until the game restarts; `/reload` does not clear them.
- A missing `C_CVar`, missing `GetCVar`/`SetCVar`, or a missing target CVar makes
  the apply a no-op. `/fqp apis` reports the API and CVar state, and `/fqp
  settings` prints the option.

Runtime cases cover the default and settings migration, the single-CVar
boundary, the delayed graphics reapply, combat deferral, the one-time warning,
and missing-API handling. In-game checks still cover the rendered sparkle, the
unchanged character outline, preset recovery, and the restart requirement.
