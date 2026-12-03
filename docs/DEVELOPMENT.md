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
| `Eligibility.lua` | Completion, log, source quests, NPC-offered quests |
| `Events.lua` | Holiday windows and AQ war effort phase state from checked-in policy |
| `MapPins.lua` | World-map start pins |
| `Nameplates.lua` | Quest start, turn-in, and objective icons on NPC nameplates |
| `Waypoints.lua` | Optional Blizzard / TomTom navigation and selected quest lifecycle |
| `QuestItemKeybind.lua` | Keybind that uses the special item on the tracked quest |
| `Breadcrumbs.lua` | Skipped-breadcrumb detection, warning dialog, and quest actions |
| `QuestLinks.lua` | Copy Wowhead URL menu entry for tracked quest blocks |
| `ChatQuestLinks.lua` | Turns Questie's plain-text chat links into clickable quest links |
| `TrackerData.lua` | Quest-log zone headers, current-zone chain, distance, and the tracker sort/filter view |
| `Tracker.lua` | Optional beta quest module inside Blizzard's tracker, zone headers, scroll viewport, and gamepad fallback |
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

Quest coordinates, starters, turn-in targets, and restrictions are read from [QuestieDB](https://github.com/Questie/QuestieDB) Forever data at addon load. QuestieDB is a hard dependency (`## Dependencies: QuestieDB`) and the adapter requires contract 5. There is no committed quest table and no database build step.

`Database/QuestieData.lua` runs after the checked-in policy files and builds the same `ns.Quests[questID]` records and `ns.ByMap[mapID]` lists the rest of the addon uses. It reads QuestieDB's `QuestDB`, `NpcDB`, `ObjectDB`, and `ItemDB` getters plus the `ZoneDB` support tables. The build is eager and synchronous: about 6,000 Forever quests take roughly 65 ms under LuaJIT on a development machine, and the result is kept for the session. `/reload` rebuilds it, so a QuestieDB update applies without an addon release.

The adapter keeps the old record shape. `sourceQuestGroup` is AND, `sourceQuestSingle` is OR with `sourceQuestNumRequired`, `coords` holds additional spawn points, and `zone` is QuestieDB's assigned quest zone resolved to a UiMapID. Coordless records stay in the index for tooltips and prerequisites but are excluded from `ns.ByMap`; gossip-learned starts fill their coordinates at runtime. `startsFromItem` marks quests whose only starter is an item that NPCs or objects drop. Turn-in NPC and object ids are shown on NPC tooltips when the quest is active and complete. Nameplate objective icons use the client's unit tooltip (`C_TooltipInfo.GetUnit`) instead of generated objective NPC data.

QuestieDB has no holiday calendar, so `Database/EventPolicy.lua` is checked in. It carries year-less `{ month, day, hour, minute }` windows, per-quest overrides such as the Winter Veil presents, the Lunar Festival year table, disabled events, and the AQ war effort fallback list. The data was originally derived from Questie and is frozen here. Holiday membership is derived first from QuestieDB quest sort keys; `byQuest` is the override/fallback for quests whose sort key is generic or non-holiday. Darkmoon Faire stays disabled: it has no Forever faire window and most of its records mix Mulgore and Elwynn coordinates. Lunar Festival windows end at the pinned year; later years hide with `lunar-year-unknown`.

`Database/QuestTagCorrections.lua` is checked in because QuestieDB has no equivalent static tag field for every quest. It was originally derived from Questie and is frozen here. It gives the runtime a static dungeon, raid, or PvP hint when `C_QuestLog.GetQuestTagInfo` is missing or slow. The adapter also derives instance status from the raid flag, a dungeon quest zone, and `Database/DungeonChains.lua`; the client tag API remains the first check.

`Database/BookQuests.lua` is hand-maintained. QuestieDB quest records still do not identify the library pickup quests reliably. The list matches the quests whose objective is "Collect '<book title>' and bring it to ..." and excludes the Friend of the Library turn-ins (78150, 79536, 82208, 84394). `TestBookQuestListContract` pins the 40 IDs and fails when the list changes.

`Database/ZoneLevels.lua` is hand-maintained from Leatrix Maps' "Level range table" under **Show zone levels**. Quest Finder prefers these ranges. City entries are `false`, which suppresses a computed range. Maps Leatrix does not list fall back to the minimum levels of quests with starts in that zone.

`Database/BreadcrumbTargets.lua` is hand-maintained. Quest Finder derives a breadcrumb's target zone from the follow-up quests that list it in `sourceQuestSingle` or `sourceQuestGroup`. Add an override there when the follow-up starts outside the zone the breadcrumb is meant for, or when the follow-up is missing. Values are a UiMapID or a list of map IDs.

`Database/ExcludedQuests.lua` is hand-maintained and remains the source of truth for quests that should never show map pins. The QuestieDB conversion does not replace or regenerate it.

Quest Finder's Loremaster bar counts quests assigned to the selected zone, including chain steps with no start coordinates. It uses the record's `zone` first and falls back to start coordinates. It keeps quests that match the player's faction, race, and class, and excludes repeatable, monthly, seasonal, and profession quests. Completed counts come from the quest completion API.

`Database/DungeonChains.lua` comes from a local ForeverDungeonJournal install, not QuestieDB. It carries each dungeon's quest list, the required pre-quest chain, and the journal's start coordinates. Regenerate it after a journal update:

```bash
luajit tools/generate-dungeon-chains.lua \
  "/Applications/World of Warcraft/_forever_/Interface/AddOns/ForeverDungeonJournal" \
  Database/DungeonChains.lua
```

The addon marks chain quests as dungeon quests, so a normal outdoor pre-quest that unlocks a dungeon step uses the dungeon pin color and the **Show dungeon / raid quest pins** filter.

### QuestieDB updates

QuestieDB releases do not require an addon build or release. Install the new QuestieDB version and `/reload`; the adapter reads the installed data. The client still enforces the hard dependency, so QuestieDB must be present and enabled.

## Forever interface updates

Workflow **Update Forever interface** (`.github/workflows/update-forever-interface.yml`):

- Runs Wednesday at 12:00 UTC, after the US Tuesday and EU Wednesday maintenance windows
- Reads Blizzard's explicit `wow_classic_beta` product feed and converts versions such as `1.60.1.69913` to Interface `16001`
- Ignores build-only changes when the calculated Interface is unchanged
- Opens or refreshes the reviewed `forever-interface-update` PR with the TOC, next patch version, changelog entry, and current release notes
- Closes that fixed PR if the current Interface is already supported on `main`
- Publishes the prepared GitHub and CurseForge release only after a human merges the PR

Run it manually from `main` when an out-of-cycle Forever patch lands. If Blizzard moves Forever off `wow_classic_beta` after launch, change the single `VersionsURL` constant in `internal/foreverupdate/update.go` rather than falling back to another WoW flavor.

## Tests

```bash
go test ./...
go vet ./...
```

The Go Lua-runtime tests require LuaJIT on `PATH`. On macOS with Homebrew, install it with `brew install luajit`; CI installs the Ubuntu `luajit` package. The QuestieDB adapter tests use mocked `QuestDB`/`NpcDB`/`ObjectDB`/`ItemDB` getters and zone support strings, so they run without a game client or a QuestieDB install.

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

Each run deletes the previous `.compiled/ForeverQuestPins` directory and recreates it from the files shipped by `.pkgmeta`. The generated TOC uses the current Git description as its version. Copy `.compiled/ForeverQuestPins` directly into the client's `Interface/AddOns` directory.

Use `go run ./cmd/fqp compile-addon --dry-run` to list the files without changing `.compiled/`.

## Other repository tools

Run the Blizzard compatibility updater with `go run ./cmd/fqp update-interface`. It fetches the current `wow_classic_beta` version feed and prepares release files only when the interface changes. Use `--versions-file /path/to/feed` to test a saved response, or `--dry-run` to preview it.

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

Addon map pins are ordinary buttons parented to the map canvas and never enter Blizzard's MapCanvas pin pools. Calling `WorldMapFrame:AcquirePin` from addon code adds our template to the canvas `pinPools` table, which is shared Blizzard state that addon code should not write. Keep pin creation on our frames and add a regression case that fails if `AcquirePin` is called.

Never post-hook `WorldMapFrame`. A `hooksecurefunc` post-hook runs inside Blizzard's map execution, so the rest of that execution inherits the addon's taint. In 1.1.1 the `Show`, `Hide`, `OnMapChanged`, `OnCanvasScaleChanged`, and `SynchronizeDisplayState` hooks made `SetDisplayState` write the quest log list and scroll container fields after `ShowUIPanel` as ForeverQuestPins. The next map opened in combat read those fields while placing its pins, and the client refused `SetPassThroughButtons` and `SetPropagateMouseClicks` with this addon named. Open, close, map changes, and canvas scale changes are watched from `mapWatch`'s `OnUpdate`, which runs in the addon's own execution. The watch skips map calls during combat and replays a pending open or close after combat, so opening the map in combat cannot taint Blizzard's pin placement.

## Blizzard map and quest-log calls

Do not call these from addon code. They write Blizzard's map, quest log, or tracker state and leave it tainted for the session, which blocks the protected pin calls later:

- `WorldMapFrame:SetMapID`, `WorldMapFrame:Show`, `WorldMapFrame:Hide`
- `QuestMapFrame_OpenToQuestDetails`
- `ObjectiveTrackerFrame:Update`
- `HideUIPanel(QuestFrame)` or `HideUIPanel(QuestLogFrame)`

Use the client's own entry points instead: `C_Map.OpenWorldMap`, `C_QuestLog.SetSelectedQuest`, `HideUIPanel(WorldMapFrame)` with `UISpecialFrames`, and `ObjectiveTrackerFrame:Show`, `Hide`, or `SetAlpha`. Open the quest log only out of combat.

Super-track and user-waypoint writes go through `ns.SecureCall` or `ns.TrySecureCall` in `SecureCalls.lua`, so the write runs in secure execution when the client provides it. `Waypoints.lua` and `Tracker.lua` use that path and add a TaintWatch note around each write. A refused secure write reports failure and does not fall back to an addon-execution write.

Call `ns.TaintWatch:Note(label, detail)` before every other Blizzard call that can write map, quest-log, tracker, or unit-frame state. The notes become the timeline in the capture report.

The pin filters live in Blizzard's world map tracking menu (`MENU_WORLD_MAP_TRACKING`). Register the menu callback from `ns.TryRegisterWorldMapDropdown` after `Blizzard_WorldMap` loads; the map rebuilds that menu from `OnShow`. The addon no longer draws a second filter button or list over the map. If a future client reports a blocked map action, compare the map-open stack with this callback before changing the menu registration.

`/fqp taint` scans the map, quest log, tracker, and target frames with `issecurevariable` and names the addon that last wrote each tainted field. Run it before `/reload` after a block and check that no map field is tainted. The scan also reports the fields Blizzard writes just before its protected calls: map scroll state, pin pools, quest blob pin state, quest details, tracker layout, and managed frame containers.

Capture is opt-in. `/fqp taint capture on` records the action timeline and polls the watched fields without installing hooks, so it cannot add map or unit taint. Run it, reproduce the block, then run `/fqp taint`. The report lists the tainted fields, the addon that wrote them, the actions before each capture, and the session timeline. Capture stays on until `/reload` or `/fqp taint capture off`. The same scan runs on `ADDON_ACTION_FORBIDDEN`, so enable capture before reproducing the raid-marker failure.

`/fqp taint capture hooks` also installs post-hooks to capture the writer stack. Those hooks run inside Blizzard's execution, so the rest of that execution inherits the addon's taint. The map, quest log, and unit-frame fields can then be reported as tainted by this addon when the hook is the actual writer. Use hook mode only for fields that cannot be checked any other way, and do not use a hook-mode scan to diagnose the map or marker errors. Hook callbacks stay installed until `/reload`, even after `/fqp taint capture off`.

The skipped-breadcrumb dialog no longer abandons the quest from addon code. Selecting a quest with `C_QuestLog.SetSelectedQuest` makes the quest log write `DetailsFrame.questID` and related fields under the addon's taint; the map reads them while placing pins in combat and refuses `SetPassThroughButtons`. The dialog tells the player to abandon from the quest log and sets a waypoint to the skipped breadcrumb through `ns.TrackQuest` when the quest disappears. The dialog's **Set Waypoint** action remains. A waypoint failure reports the reason but does not block the dialog.

The addon keeps each pin's center for its own hover lookup and uses a private tooltip while Gamepad UI is active. Verify in game by hovering an addon pin with the controller, then closing the map, and by opening the map in combat; confirm the tooltip works and no blocked-action popup appears. Do not test with `/console taintLog` on: on Forever it breaks post-hooked methods and does not produce a usable log.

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
on Blizzard's quest titles and on the beta module's quest titles; gamepad menus
without a hovered header are unchanged.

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

## Quest tracker beta

`Tracker.lua` creates a standalone frame, `FQPStandaloneTracker`, parented to
`UIParent` and anchored over Blizzard's tracker. It uses `ObjectiveTrackerModuleTemplate`
for the custom quest module and a second clone module built from
`ProfessionsRecipeTrackerMixin`, so quests and professions share one tracker panel.
Blizzard's `ObjectiveTrackerFrame`, `QuestObjectiveTracker`, and
`ProfessionsRecipeTracker` stay in place. Their header and modules are hidden with
alpha 0, so Blizzard's own layout keeps writing `topModulePadding` and module state
securely. The standalone tracker covers the hidden quest and professions area and
ends at the hidden professions module, or the quest module when professions is
empty. Disabling the option restores the alphas and input and hides the standalone
frame. The addon never removes or moves Blizzard tracker modules.

A tracker-hiding addon can park the whole source frame instead of leaving it at
alpha 0. FlareUI sets `ObjectiveTrackerFrame` to scale 0.001 with alpha 0. The beta
treats a source scale below `PARKED_SCALE_LIMIT` (0.01) as parked: it copies neither
that scale nor its alpha. It anchors to the last rectangle the standalone tracker
had while the source was visible (`lastSourceRect`), and falls back to the top-right
corner with the source width when no rectangle has been recorded yet.

The standalone frame follows Edit Mode through top anchors to the source tracker and
a bottom anchor to the hidden professions or quest module, plus a height poll. While
the source is parked, the last-rectangle placement replaces those anchors, so the
tracker keeps its on-screen position and size instead of collapsing with the source.
The custom modules use the source tracker's available height, which is the tracker
height minus `topModulePadding`, so an empty or collapsed stock module does not cap
the custom list. It has no separate drag handler, so moving it outside Edit Mode does
nothing. Hidden source modules and header also stop taking mouse input, so clicks and
camera drags pass through the uncovered tracker column. The hidden Blizzard quest
and professions modules still update to reserve their layout space, so quest and
professions processing runs twice while the beta is on.

`Tracker.lua` is a beta feature and `enhanceQuestTracker` defaults off. A new
`_trackerBetaSeenV2` marker forces the option off once for installs that had the
retired beta enabled, then respects later choices. The settings section, setup
guide, and tracker right-click menu label it **BETA**. The menu is attached only
to our module header; Blizzard's header is not hooked while the beta is off, so
the stock tracker stays untouched. Enable the beta from settings or the setup
guide.

`TrackerData.lua` annotates each watched quest with its native quest-log header,
current-zone match, instance flag, level, title, and distance. Zone groups put the
current zone first, then sort and filter the view. Combat reuses the cached
annotations; a quest first seen in combat goes under **Other** until the next
out-of-combat layout. Filters never call `AddQuestWatch` or `RemoveQuestWatch`.

- `Tracker.lua` inserts `ObjectiveTrackerBlockTemplate` headers for each zone.
  Header clicks and the collapse arrow toggle the zone, and the state lives in
  `ForeverQuestPinsDB.trackerCollapsedZones["Name-Surname"]`, outside
  `ns.defaults` so settings sync never copies it.
- Zone headers use `ObjectiveTrackerHeaderFont`, `OBJECTIVE_TRACKER_COLOR`, and
  `ObjectiveTrackerModuleMinimizeButtonTemplate`. The **Quests** module header
  stays fixed. All other blocks scroll.
- Scrolling reparents the module's `ContentsFrame` into a `ScrollFrame`. The
  module sets the scroll child's width before the base layout so quest text is
  measured at the real width, then caps `contentsHeight` to the available
  viewport in `UpdateScrollViewport`. The scroll child keeps the full content
  height, and `SetCollapsed` hides and resets the viewport. Mouse wheel handlers
  are attached to the module, scroll frame, content, zone headers, quest blocks,
  item buttons, and POI buttons. Quest blocks keep wheel and hover input but do
  not take clicks, so their header, item, and POI buttons keep working when a
  block is reused. Blizzard turns a POI icon's mouse off during its own updates, so
  the end of every layout re-enables it on each used block's `poiButton` with
  `ClaimRegionMouse`. Zone headers keep their row click so the area beside the
  collapse arrow still toggles, and auto-quest popups keep it so their row opens
  the quest. The bottom inset is configurable as
  `trackerBottomInset`, default 15px and adjustable from 0 to 60px, so the last row
  can clear the action bars without the old large gap.
- Auto-quest popup blocks use a negative offset in Blizzard's module. The
  tracker clamps that offset to zero inside the scroll child so the popup's left
  edge and icon are not clipped.
- Quest blocks use a 30px indent so the visible 20px POI icon stays inside the
  clipped scroll area. The wider POI glow is hidden there instead of clipping
  its edge. Zone headers use a 7px offset so their text lines up with the
  **Quests** module header.
- When a non-all filter has no matches, the module keeps its header available
  with a muted "No tracked quests match this filter." block. The right-click
  menu stays reachable instead of disappearing with the content.
- Sort, filter, and zone changes reset the scroll position to the top. Quest
  updates preserve it and clamp it when the content shrinks.
- Edit Mode is Blizzard's existing Objective Tracker system. Moving the tracker,
  changing its height, text size, or opacity needs no custom mover; the viewport
  follows the height setting. The standalone tracker follows the source tracker's
  Edit Mode position and height; there is no separate header drag.
- `InputUtil.IsGamepadUIEnabled()` is a hard gate. When gamepad UI is active the
  module is not added, the settings controls are disabled with a note, and the
  setup guide disables the same Quest tracker choices. `/fqp nearest` reports
  that the tracker is unavailable. A gamepad init callback restores Blizzard's
  module immediately, even in combat. Uninit re-enables the saved option out of
  combat.
- `ns.SelectNearestQuest` uses the beta module's `BuildQuestWatchInfos`, so the
  active filter shapes the candidate list. With the beta off it uses Blizzard's
  raw watch list and ignores a saved filter.
- Our module's quest events are unregistered when the beta is turned off and
  registered again when it is turned back on, so a hidden module does not keep
  processing watch-list or turn-in events.
- Registration waits for `QuestObjectiveTracker.uiOrder` and the manager's
  container mapping. If the client is not ready, it retries on a one-second
  timer instead of adding a duplicate module before `ObjectiveTrackerManager.Init`.
- During combat, the standalone module stays active. It no longer lives inside
  Blizzard's tracker container, so its layout does not taint the container or quest
  log when the map places pins. Gamepad activation still restores Blizzard's module
  immediately because leaving our module active would disrupt Blizzard's gamepad
  targeting.
- Plain left clicks on quest titles use a `SecureActionButtonTemplate` overlay,
  following Questie's Forever tracker. The overlay selects the quest with
  `C_QuestLog.SetSelectedQuest` and opens its map with `C_Map.OpenWorldMap`
  through `ns.SecureCall`, finds Blizzard's quest title or tracker header, and
  sets `clickbutton` and `type=click` so Blizzard's own secure handler opens the
  details. Both calls write the quest log layout and scroll state, so running
  them from the insecure PreClick script would taint those fields and block
  `SetPassThroughButtons` in combat. Calling `OnBlockHeaderClick` directly from
  addon code has the same effect. Modified clicks fall through to the block's
  own handler, which keeps the secure delegate/fallback. A plain left click opens
  the map and is consumed even when no Blizzard title is found. Scrolling or laying
  out the list detaches the overlay so it cannot stay over the row that was under
  the cursor, and `RefreshSecureQuestButton` attaches it to the hovered header again
  when the mouse is still there. Zone headers
  shadow the block's `OnHeaderClick` in `AddZoneHeader` so they still toggle
  without putting the module in the quest click path. The custom quest module and
  the professions clone override `GetContextMenuParent` to return the standalone
  container, so Blizzard's right-click menu stays on its own handler without
  writing `ObjectiveTrackerManager.moduleToContainerMap`.
- The professions clone is created with `ObjectiveTrackerModuleTemplate` and
  `ProfessionsRecipeTrackerMixin` inside the standalone container. It uses
  Blizzard's recipe data and block rendering but owns every frame and layout write,
  so the map never sees an addon-owned Blizzard module. If the client does not
  expose the mixin, the beta tracker shows quests only.
- `SpokenTracker.lua` attaches Spoken's Play button to quest blocks when `Spoken`
  and `VoiceOver.QuestOverlayUI` are present. It hooks the module's `AddBlock`,
  sweeps the existing `usedBlocks` when Spoken loads and on
  `VOICE_PACKS_LOADED`, `PART_SWITCHED`, and `UpdateTrackerButtons`, and hides the
  button when `ShowsTrackerButton` is false. It never writes
  `block.rightEdgeOffset`, so the item button's click path stays untouched.

Runtime cases cover grouping, every sort and filter, the current-zone match,
**Other**, missing header and distance APIs, the per-character collapse table,
combat caching, combat retention of the standalone tracker, module registration and
restoration, secure quest-click delegation, parked-source placement, overlay
placement after a scroll and after a layout under the mouse, gamepad fallback, zone
header insertion, collapse skipping, and the scroll viewport math. In-game checks
still cover the
side-by-side look, Edit Mode position and height changes, scrolling over every
control, animations,
combat, taint, and the gamepad transition.

Known limits: the module relies on Blizzard's tracker internals; if a client patch
renames them, `CanUseQuestTracker` leaves Blizzard's tracker unchanged. Third-party
addons that enumerate tracker blocks by the `quest` tag also see zone header blocks;
those blocks use string IDs and are ignored by normal quest consumers. The standalone
tracker is not part of Blizzard's Edit Mode system, so it follows the source tracker's
position and height through a poll instead of owning an Edit Mode layout.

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
