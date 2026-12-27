package repositorytests

import (
	"os"
	"path/filepath"
	"regexp"
	"runtime"
	"strconv"
	"strings"
	"testing"
)

func root(t *testing.T) string {
	t.Helper()
	_, file, _, ok := runtime.Caller(0)
	if !ok {
		t.Fatal("could not locate repository test source")
	}
	return filepath.Clean(filepath.Join(filepath.Dir(file), "..", ".."))
}

func read(t *testing.T, base, path string) string {
	t.Helper()
	data, err := os.ReadFile(filepath.Join(base, path))
	if err != nil {
		t.Fatal(err)
	}
	return strings.ReplaceAll(string(data), "\r\n", "\n")
}

func TestAddonTOCAndPackagingContract(t *testing.T) {
	base := root(t)
	toc := read(t, base, "ForeverQuestPins.toc")
	if !regexp.MustCompile(`(?m)^## Interface: [0-9]+(?:, *[0-9]+)*$`).MatchString(toc) {
		t.Error("TOC is missing a numeric Interface line")
	}
	for _, required := range []string{
		"## Dependencies: QuestieDB",
		"## SavedVariables: ForeverQuestPinsDB, ForeverQuestPinsDB_Settings",
		"## SavedVariablesPerCharacter: ForeverQuestPinsCharDB, ForeverQuestPinsCharacterSettings",
		"## X-License: GPL-3.0-or-later",
		"## X-Website: https://github.com/TylerAkins/forever-quest-markers",
		`Database\QuestieData.lua`,
		`Database\QuestTagCorrections.lua`,
		`Database\EventPolicy.lua`,
		`Database\DungeonChains.lua`,
		`Database\ProfessionQuests.lua`,
		`Database\BookQuests.lua`,
		`Database\ZoneLevels.lua`,
		`Database\BreadcrumbTargets.lua`,
		"MinimapButton.lua",
		"QuestFinder.lua",
		"ChatQuestLinks.lua",
		"Events.lua",
		"Localization.lua",
		"TaintWatch.lua",
		"SecureCalls.lua",
	} {
		if !strings.Contains(toc, required) {
			t.Errorf("TOC missing %q", required)
		}
	}
	if strings.Contains(toc, "Database\\ForeverQuests.lua") || strings.Contains(toc, "Database\\Metadata.lua") {
		t.Error("TOC still loads a generated quest database or metadata file")
	}
	if strings.Contains(toc, "QuestRoute.lua") {
		t.Error("TOC still loads the removed QuestRoute.lua")
	}
	if strings.Contains(toc, "DungeonRoutes.lua") {
		t.Error("TOC still loads the removed Database/DungeonRoutes.lua")
	}
	if _, err := os.Stat(filepath.Join(base, "Bindings.xml")); err != nil {
		t.Errorf("Bindings.xml is missing: %v", err)
	}
	if strings.Contains(toc, "Bindings.xml") {
		t.Error("Bindings.xml is loaded automatically and must not be listed in the TOC")
	}
	if _, err := os.Stat(filepath.Join(base, "Media/QuestBook.tga")); err != nil {
		t.Errorf("book pin texture is missing: %v", err)
	}
	for before, after := range map[string]string{
		"Localization.lua":                  "Database\\EventPolicy.lua",
		"Database\\EventPolicy.lua":         "Database\\QuestTagCorrections.lua",
		"Database\\QuestTagCorrections.lua": "Database\\DungeonChains.lua",
		"Database\\DungeonChains.lua":       "Database\\ProfessionQuests.lua",
		"Database\\ProfessionQuests.lua":    "Database\\QuestieData.lua",
		"Database\\QuestieData.lua":         "Database\\ExcludedQuests.lua",
		"Database\\ExcludedQuests.lua":      "Database\\VanillaQuests.lua",
		"Database\\VanillaQuests.lua":       "Database\\BookQuests.lua",
		"Database\\BookQuests.lua":          "Database\\ZoneLevels.lua",
		"Database\\ZoneLevels.lua":          "Database\\BreadcrumbTargets.lua",
		"Database\\BreadcrumbTargets.lua":   "Config.lua",
		"Config.lua":                        "Sparkle.lua",
		"Sparkle.lua":                       "HiddenQuests.lua",
		"HiddenQuests.lua":                  "Eligibility.lua",
		"WarEffort.lua":                     "Events.lua",
		"Events.lua":                        "Eligibility.lua",
		"Eligibility.lua":                   "Waypoints.lua",
		"NPCTooltips.lua":                   "Nameplates.lua",
		"Nameplates.lua":                    "Waypoints.lua",
		"Waypoints.lua":                     "Breadcrumbs.lua",
		"Breadcrumbs.lua":                   "MapPins.lua",
		"QuestLinks.lua":                    "Core.lua",
		"QuestFinder.lua":                   "Core.lua",
	} {
		if strings.Index(toc, before) < 0 || strings.Index(toc, after) < strings.Index(toc, before) {
			t.Errorf("TOC load order does not place %s before %s", before, after)
		}
	}
	metadata := read(t, base, ".pkgmeta")
	for _, excluded := range []string{"tests", "cmd", "internal", "tools", "go.mod", "go.sum", "CONTRIBUTING.md"} {
		if !strings.Contains(metadata, "- "+excluded) {
			t.Errorf("packager does not exclude %s", excluded)
		}
	}
	for _, removed := range []string{"Database/ForeverQuests.lua", "Database/Metadata.lua", "Database/build_report.json"} {
		if _, err := os.Stat(filepath.Join(base, removed)); err == nil {
			t.Errorf("generated data file %s still exists", removed)
		}
	}
}

func TestDungeonChainDatabaseContract(t *testing.T) {
	base := root(t)
	source := read(t, base, "Database/DungeonChains.lua")
	for _, header := range []string{
		"-- AUTO-GENERATED FILE",
		"-- DO NOT EDIT MANUALLY",
		"-- Source: ForeverDungeonJournal",
		"ns.DungeonChains = {",
	} {
		if !strings.Contains(source, header) {
			t.Errorf("Database/DungeonChains.lua missing %q", header)
		}
	}
	for _, contract := range []string{
		`["The Deadmines"] = {`,
		`[65] = { dungeons = { "The Deadmines" }, chains = { { dungeon = "The Deadmines", index = 1, total = 7, target = 166 }`,
		`[166] = { dungeons = { "The Deadmines" }, chains = { { dungeon = "The Deadmines", index = 7, total = 7, target = 166 }`,
		`{ id = 971, name = "Knowledge in the Deeps", level = 23, faction = "Alliance", mapID = 1455, x = 50.83, y = 5.61,`,
		"\t\t\t\t{ id = 7848, name = \"Attunement to the Core\", level = 60,\n\t\t\t\t},",
	} {
		if !strings.Contains(source, contract) {
			t.Errorf("Database/DungeonChains.lua missing %q", contract)
		}
	}
	header := regexp.MustCompile(`(?m)^-- Source: ForeverDungeonJournal ([^\r\n]+)$`).FindStringSubmatch(source)
	field := regexp.MustCompile(`(?m)^\tsource = "ForeverDungeonJournal ([^"]+)",$`).FindStringSubmatch(source)
	if header == nil || field == nil {
		t.Fatal("Database/DungeonChains.lua does not report the ForeverDungeonJournal version")
	}
	if header[1] != field[1] {
		t.Errorf("DungeonChains header version %q does not match source field %q", header[1], field[1])
	}
	if !journalVersionAtLeast(header[1], 3, 0, 9) {
		t.Errorf("DungeonChains source %q predates the start-map fix; regenerate from ForeverDungeonJournal 3.0.9 or newer", header[1])
	}
	if got := countMatches(luaSection(source, "order"), `(?m)^\t\t"[^"]+",$`); got != 38 {
		t.Errorf("DungeonChains order has %d dungeons, want 38", got)
	}
	for _, line := range strings.Split(source, "\n") {
		if strings.Contains(line, "startsInDungeon = true") && strings.Contains(line, "mapID = ") {
			t.Errorf("chain step that starts inside a dungeon has a map location: %s", strings.TrimSpace(line))
		}
	}
	// These totals are the ForeverDungeonJournal 3.0.9 snapshot floors.
	quests, questsWithMap := dungeonEntryCoverage(source, `(?m)^\t{4}\{ id = \d+,.*$`)
	if quests < 392 || questsWithMap < 275 {
		t.Errorf("dungeon quests with coordinates = %d/%d, want at least 275/392", questsWithMap, quests)
	}
	steps, stepsWithMap := dungeonEntryCoverage(source, `(?m)^\t{4}    \{ id = \d+,.*$`)
	if steps < 680 || stepsWithMap < 595 {
		t.Errorf("chain steps with coordinates = %d/%d, want at least 595/680", stepsWithMap, steps)
	}
}

func journalVersionAtLeast(version string, wantMajor, wantMinor, wantPatch int) bool {
	parts := strings.Split(version, ".")
	if len(parts) < 3 {
		return false
	}
	numbers := make([]int, 3)
	for i := range numbers {
		number, err := strconv.Atoi(parts[i])
		if err != nil {
			return false
		}
		numbers[i] = number
	}
	if numbers[0] != wantMajor {
		return numbers[0] > wantMajor
	}
	if numbers[1] != wantMinor {
		return numbers[1] > wantMinor
	}
	return numbers[2] >= wantPatch
}

func dungeonEntryCoverage(source, pattern string) (total, withMap int) {
	for _, line := range regexp.MustCompile(pattern).FindAllString(source, -1) {
		total++
		if strings.Contains(line, "mapID = ") {
			withMap++
		}
	}
	return total, withMap
}

func TestBookQuestListContract(t *testing.T) {
	base := root(t)
	source := read(t, base, "Database/BookQuests.lua")

	expected := []string{
		"78124", "78127", "78142", "78143", "78145", "78146", "78147", "78148", "78149", "79091",
		"79092", "79093", "79094", "79095", "79096", "79097", "79535", "79947", "79948", "79949",
		"79950", "79951", "79952", "79953", "81947", "81949", "81951", "81952", "81953", "81954",
		"81955", "81956", "84395", "84396", "84397", "84398", "84399", "84400", "84401", "84402",
	}

	entry := regexp.MustCompile(`(?m)^\s*\[(\d+)\]\s*=\s*true,`)
	found := map[string]bool{}
	for _, match := range entry.FindAllStringSubmatch(source, -1) {
		found[match[1]] = true
	}
	if len(found) != len(expected) {
		t.Errorf("book quest list has %d IDs, want %d", len(found), len(expected))
	}
	for _, id := range expected {
		if !found[id] {
			t.Errorf("book quest list is missing %s", id)
		}
		delete(found, id)
	}
	for id := range found {
		t.Errorf("book quest list has unexpected ID %s", id)
	}
	for _, turnIn := range []string{"78150", "79536", "82208", "84394"} {
		if strings.Contains(source, "["+turnIn+"]") {
			t.Errorf("Friend of the Library turn-in %s must not be a book pickup", turnIn)
		}
	}
	for _, contract := range []string{"ns.BookQuests", "function ns.IsBookQuest("} {
		if !strings.Contains(source, contract) {
			t.Errorf("Database/BookQuests.lua missing %q", contract)
		}
	}
}

func TestRuntimeQuestDataAdapterContract(t *testing.T) {
	base := root(t)
	source := read(t, base, "Database/QuestieData.lua")
	for _, contract := range []string{
		"local addonName, ns = ...",
		"local REQUIRED_CONTRACT = 5",
		"GetLibQuestieDB(6, addonName)",
		"ns.LibQuestieDB",
		"legacyQuestieDB",
		"library.RequireContract(REQUIRED_CONTRACT)",
		`library.flavor.name ~= "Forever"`,
		`library.Support.Get("ZoneDB")`,
		"library.Quest",
		"library.Npc",
		"library.Object",
		"library.Item",
		"areaIdToUiMapId",
		"areaIdToUiMapIdOverride",
		"subZoneToParentZone",
		"subZoneToParentZoneOverride",
		"private.dungeons",
		"questDB.GetAllIds()",
		"questDB.startedBy",
		"questDB.finishedBy",
		"questDB.requiredRaces",
		"questDB.requiredClasses",
		"questDB.zoneOrSort",
		"npcDB.spawns",
		"npcDB.waypoints",
		"objectDB.spawns",
		"objectDB.waypoints",
		"itemDB.npcDrops",
		"itemDB.objectDrops",
		"record.mapID, record.x, record.y",
		"ns.ByMap",
		"ns.Metadata",
		"startsFromItem",
		"isInstanceQuest",
		"isPvPQuest",
		"isYearly",
		"HOLIDAY_SORT_EVENTS",
		"ns.QuestieBuildStats",
	} {
		if !strings.Contains(source, contract) {
			t.Errorf("Database/QuestieData.lua missing %q", contract)
		}
	}
	for _, retired := range []string{"Database/ForeverQuests.lua", "cmd/fqp build-db", "QuestieDB-Forever.zip"} {
		if strings.Contains(source, retired) {
			t.Errorf("Database/QuestieData.lua still references retired data path %q", retired)
		}
	}
	for _, globalName := range []string{"QuestDB", "NpcDB", "ObjectDB", "ItemDB"} {
		if strings.Contains(source, globalName) {
			t.Errorf("Database/QuestieData.lua still reads deprecated global %s", globalName)
		}
	}
}

func TestStaticPolicyAndCustomDataContracts(t *testing.T) {
	base := root(t)
	eventPolicy := read(t, base, "Database/EventPolicy.lua")
	for _, contract := range []string{
		"-- CHECKED-IN STATIC DATA",
		"ns.EventPolicy = {",
		"byQuest = {",
		"events = {",
		"overrides = {",
		"lunar = {",
		"lunarYears = { first = 2019, last = 2028 }",
		"disabled = {",
		`["Darkmoon Faire"] = true`,
		"warEffort = {",
	} {
		if !strings.Contains(eventPolicy, contract) {
			t.Errorf("Database/EventPolicy.lua missing %q", contract)
		}
	}
	if strings.Contains(eventPolicy, "AUTO-GENERATED FILE") || strings.Contains(eventPolicy, "cmd/fqp build-db") {
		t.Fatal("Database/EventPolicy.lua is still marked as generated output")
	}
	tagCorrections := read(t, base, "Database/QuestTagCorrections.lua")
	for _, contract := range []string{
		"-- CHECKED-IN STATIC DATA",
		"ns.QuestTagCorrections = {",
		"[17] = 81",
		"[30567] = 98",
	} {
		if !strings.Contains(tagCorrections, contract) {
			t.Errorf("Database/QuestTagCorrections.lua missing %q", contract)
		}
	}
	if strings.Contains(tagCorrections, "AUTO-GENERATED FILE") || strings.Contains(tagCorrections, "cmd/fqp build-db") {
		t.Fatal("Database/QuestTagCorrections.lua is still marked as generated output")
	}
	excluded := read(t, base, "Database/ExcludedQuests.lua")
	for _, id := range []string{"[60860]", "[60870]", "[96339]", "[96383]"} {
		if !strings.Contains(excluded, id) {
			t.Errorf("Database/ExcludedQuests.lua lost custom exclusion %s", id)
		}
	}
	for _, path := range []string{
		"Database/BookQuests.lua",
		"Database/ProfessionQuests.lua",
		"Database/ZoneLevels.lua",
		"Database/BreadcrumbTargets.lua",
		"Database/VanillaQuests.lua",
	} {
		if source := read(t, base, path); strings.TrimSpace(source) == "" {
			t.Errorf("%s is empty", path)
		}
	}
}

func TestEventPolicyStaticInvariants(t *testing.T) {
	base := root(t)
	source := read(t, base, "Database/EventPolicy.lua")

	byQuest := regexp.MustCompile(`(?m)^\t\t\[(\d+)\] = "([^"]+)",$`).FindAllStringSubmatch(source, -1)
	if len(byQuest) == 0 {
		t.Fatal("EventPolicy.byQuest is empty")
	}
	events := luaSection(source, "events")
	overrides := luaSection(source, "overrides")
	lunar := luaSection(source, "lunar")
	disabled := luaSection(source, "disabled")
	warEffort := luaSection(source, "warEffort")
	if events == "" || lunar == "" || disabled == "" || warEffort == "" {
		t.Fatal("EventPolicy is missing a required section")
	}

	referenced := map[string]bool{}
	for _, row := range byQuest {
		if strings.TrimSpace(row[2]) == "" {
			t.Errorf("quest %s has an empty event name", row[1])
		}
		referenced[row[2]] = true
	}
	for event := range referenced {
		if event == "Lunar Festival" {
			if !strings.Contains(lunar, "= { {") {
				t.Error("Lunar Festival has no year table")
			}
			continue
		}
		if !strings.Contains(events, `["`+event+`"] = { {`) &&
			!strings.Contains(disabled, `["`+event+`"] = true`) {
			t.Errorf("event %q has neither a window nor a disabled marker", event)
		}
	}

	windowPattern := `(?m)^\t\t\["[^"]+"\] = \{ \{ -?\d+, \d+, \d+, \d+ \}, \{ -?\d+, \d+, \d+, \d+ \} \},`
	questWindowPattern := `(?m)^\t\t\[\d+\] = \{ \{ -?\d+, \d+, \d+, \d+ \}, \{ -?\d+, \d+, \d+, \d+ \} \},`
	keyPattern := `(?m)^\t\t\[[^\]]+\] = `
	if countMatches(events, keyPattern) != countMatches(events, windowPattern) {
		t.Error("EventPolicy.events has a malformed or incomplete window")
	}
	if countMatches(overrides, keyPattern) != countMatches(overrides, questWindowPattern) {
		t.Error("EventPolicy.overrides has a malformed or incomplete window")
	}
	if countMatches(lunar, keyPattern) != countMatches(lunar, questWindowPattern) {
		t.Error("EventPolicy.lunar has a malformed or incomplete window")
	}

	lunarYears := regexp.MustCompile(`(?m)^\tlunarYears = \{ first = (\d+), last = (\d+) \},`).FindStringSubmatch(source)
	if lunarYears == nil {
		t.Fatal("EventPolicy.lunarYears is missing")
	}
	first, err := strconv.Atoi(lunarYears[1])
	if err != nil {
		t.Fatalf("EventPolicy.lunarYears.first is not numeric: %v", err)
	}
	last, err := strconv.Atoi(lunarYears[2])
	if err != nil {
		t.Fatalf("EventPolicy.lunarYears.last is not numeric: %v", err)
	}
	if first > last {
		t.Fatalf("EventPolicy.lunarYears starts after it ends: %d > %d", first, last)
	}

	for _, questID := range []string{"8811", "8792"} {
		if !strings.Contains(warEffort, "["+questID+"] = true") {
			t.Errorf("EventPolicy.warEffort is missing quest %s", questID)
		}
	}
	if strings.Contains(warEffort, "[8789] = true") {
		t.Error("8789 is not an AQ war effort quest")
	}
}

func countMatches(text, pattern string) int {
	return len(regexp.MustCompile(pattern).FindAllString(text, -1))
}

func luaSection(text, name string) string {
	marker := "\t" + name + " = {\n"
	start := strings.Index(text, marker)
	if start < 0 {
		return ""
	}
	start += len(marker)
	end := strings.Index(text[start:], "\n\t},")
	if end < 0 {
		return ""
	}
	return text[start : start+end]
}

func TestWorkflowsRunGoToolsAndRetainLuaJITTestsWithoutPython(t *testing.T) {
	base := root(t)
	for _, workflow := range []string{"ci.yml", "release.yml", "update-forever-interface.yml"} {
		text := read(t, base, filepath.Join(".github", "workflows", workflow))
		if strings.Contains(text, "actions/setup-python") || strings.Contains(text, "python3 ") || strings.Contains(text, "pip install") {
			t.Errorf("%s still depends on Python", workflow)
		}
		if !strings.Contains(text, "actions/setup-go@") || !strings.Contains(text, "go test ./...") {
			t.Errorf("%s does not set up Go and run the Go tests", workflow)
		}
		if !strings.Contains(text, "luajit") {
			t.Errorf("%s does not install LuaJIT for runtime tests", workflow)
		}
	}
	if _, err := os.Stat(filepath.Join(base, ".github", "workflows", "update-att-db.yml")); err == nil {
		t.Fatal("obsolete ATT update workflow still exists")
	}
	if _, err := os.Stat(filepath.Join(base, ".github", "workflows", "update-questie-db.yml")); err == nil {
		t.Fatal("obsolete QuestieDB database update workflow still exists")
	}
	if strings.Contains(read(t, base, "go.mod"), "lupa") {
		t.Fatal("Go module still depends on Lupa")
	}
}

func TestLuaFilesAndDocumentationDescribeGoTooling(t *testing.T) {
	base := root(t)
	toc := read(t, base, "ForeverQuestPins.toc")
	for _, line := range strings.Split(toc, "\n") {
		entry := strings.TrimSpace(line)
		if entry == "" || strings.HasPrefix(entry, "#") {
			continue
		}
		path := filepath.Join(base, filepath.FromSlash(strings.ReplaceAll(entry, `\`, "/")))
		if _, err := os.Stat(path); err != nil {
			t.Errorf("TOC entry %s does not exist: %v", entry, err)
		}
	}
	readme := read(t, base, "README.md")
	development := read(t, base, "docs/DEVELOPMENT.md")
	for _, text := range []string{readme, development} {
		if strings.Contains(text, ".py") || strings.Contains(text, "python3") {
			t.Error("active documentation still points to Python tools")
		}
	}
	for _, command := range []string{"release", "update-interface", "compile-addon", "repair-settings", "generate-icon"} {
		if !strings.Contains(readme+development, "./cmd/fqp "+command) {
			t.Errorf("documentation omits Go command %s", command)
		}
	}
	if strings.Contains(readme+development, "./cmd/fqp build-db") || strings.Contains(readme+development, "--questiedb") {
		t.Error("documentation still describes the retired QuestieDB build pipeline")
	}
	if !strings.Contains(readme, "QuestieDB") || !strings.Contains(readme, "hard dependency") {
		t.Error("README does not describe QuestieDB as a hard dependency")
	}
	for _, path := range []string{"cmd/fqp/main.go", "internal/release/release.go", "internal/foreverupdate/update.go", "internal/addontools/addontools.go"} {
		if _, err := os.Stat(filepath.Join(base, path)); err != nil {
			t.Errorf("missing Go implementation %s", path)
		}
	}
	for _, retired := range []string{"internal/attdsl", "tools/att_dsl", "internal/questdb", "internal/questiedb", "internal/questiepolicy"} {
		if _, err := os.Stat(filepath.Join(base, retired)); err == nil {
			t.Errorf("obsolete implementation still exists at %s", retired)
		}
	}
}

func TestMapFiltersUseBlizzardsTrackingMenu(t *testing.T) {
	base := root(t)
	mapPins := read(t, base, "MapPins.lua")
	if strings.Contains(mapPins, "hooksecurefunc(WorldMapFrame") {
		t.Fatal("MapPins.lua must not post-hook WorldMapFrame: the rest of Blizzard's map-open execution inherits the addon's taint")
	}
	config := read(t, base, "Config.lua")
	for _, contract := range []string{
		"function ns.TryRegisterWorldMapDropdown()",
		`Menu.ModifyMenu`,
		`"MENU_WORLD_MAP_TRACKING"`,
		`"showBooks"`,
	} {
		if !strings.Contains(config, contract) {
			t.Errorf("Config.lua missing map menu contract %q", contract)
		}
	}
	if strings.Contains(config, "EnsureWorldMapFilterButton") {
		t.Fatal("Config.lua must not add a second filter button over the map")
	}
}

func TestAddonAvoidsBlizzardMapNavigationCalls(t *testing.T) {
	base := root(t)
	toc := read(t, base, "ForeverQuestPins.toc")
	forbidden := []string{
		"WorldMapFrame:SetMapID",
		"WorldMapFrame:Show(",
		"WorldMapFrame:Hide(",
		"QuestMapFrame_OpenToQuestDetails",
		"ObjectiveTrackerFrame:Update(",
		"HideUIPanel(QuestFrame",
		"HideUIPanel(QuestLogFrame",
	}
	for _, line := range strings.Split(toc, "\n") {
		entry := strings.TrimSpace(line)
		if entry == "" || strings.HasPrefix(entry, "#") || !strings.HasSuffix(entry, ".lua") {
			continue
		}
		path := filepath.FromSlash(strings.ReplaceAll(entry, `\`, "/"))
		source := read(t, base, path)
		for _, call := range forbidden {
			if strings.Contains(source, call) {
				t.Errorf("%s calls %s from addon code; use the client entry point instead", entry, call)
			}
		}
	}
	waypoints := read(t, base, "Waypoints.lua")
	for _, contract := range []string{
		"ns.TrySecureCall",
		"SetSuperTrackedQuest",
		`TaintNote("SetUserWaypoint"`,
	} {
		if !strings.Contains(waypoints, contract) {
			t.Errorf("Waypoints.lua missing secure write contract %q", contract)
		}
	}
}

func TestAddonSourceKeepsImportantRuntimeContracts(t *testing.T) {
	base := root(t)
	eligibility := read(t, base, "Eligibility.lua")
	for _, contract := range []string{
		"function ns.IsQuestAvailable(questID, data, options)",
		"function ns.IsSourceSatisfied(questID)",
		"function ns.HasQuestGiver(data)",
		"function ns.HasRequiredSkill(requiredSkill)",
		"function ns.IsInstanceQuest(questID, data)",
		"function ns.InvalidateInstanceQuestCache(questID)",
		"GetAllCompletedQuestIDs",
		"function ns.NoteQuestAccepted",
		"data.title",
		"sourceQuestGroup",
		"sourceQuestSingle",
	} {
		if !strings.Contains(eligibility, contract) {
			t.Errorf("Eligibility.lua missing %q", contract)
		}
	}
	if strings.Contains(eligibility, "data.attTitle") || strings.Contains(eligibility, "isAttunement") {
		t.Fatal("Eligibility.lua still reads retired ATT fields")
	}
	if strings.Contains(eligibility, "IsEventActive") {
		t.Fatal("Eligibility.lua still uses the retired event-ID probe")
	}
	events := read(t, base, "Events.lua")
	for _, contract := range []string{
		"function ns.CalendarNow()",
		"function ns.EventStamp(month, day, hour, minute)",
		"function ns.InWindow(window, stamp)",
		"function ns.GetEventState(questID)",
		"lunar-year-unknown",
		"event-disabled",
		"calendar-unknown",
	} {
		if !strings.Contains(events, contract) {
			t.Errorf("Events.lua missing %q", contract)
		}
	}
	warEffort := read(t, base, "WarEffort.lua")
	for _, contract := range []string{
		"function ns.IsWarEffortQuest(questID, data)",
		"function ns.NoteWarEffortQuest(questID)",
		"function ns.HasConfirmedWarEffort()",
		"function ns.ResetWarEffortState()",
		"ns.EventPolicy.warEffort",
	} {
		if !strings.Contains(warEffort, contract) {
			t.Errorf("WarEffort.lua missing %q", contract)
		}
	}
	if strings.Contains(warEffort, "questID >= 8780 and questID <= 8789") {
		t.Fatal("WarEffort.lua still classifies the old quest range")
	}
	mapPins := read(t, base, "MapPins.lua")
	for _, contract := range []string{
		`NORMAL_ICON_ATLAS = "QuestNormal"`,
		`REPEATABLE_ICON_ATLAS = "QuestDaily"`,
		`TrySetTintedAtlas(tex, NORMAL_ICON_ATLAS, 1.00, 0.32, 0.08)`,
		`Media\\QuestAvailable`,
		`Media\\QuestRepeatable`,
		`Media\\QuestAttunement`,
		`local function IsInstanceOnly(pin)`,
		`ns.IsInstanceQuest(quest.id, quest.data)`,
	} {
		if !strings.Contains(mapPins, contract) {
			t.Errorf("MapPins.lua missing %q", contract)
		}
	}
	if strings.Contains(mapPins, "isAttunement") || strings.Contains(mapPins, "IsAttunementOnly") {
		t.Fatal("MapPins.lua still uses ATT attunement terms")
	}
	waypoints := read(t, base, "Waypoints.lua")
	if strings.Contains(waypoints, "HereBeDragons") || strings.Contains(waypoints, "LibStub") {
		t.Fatal("waypoint implementation gained a HereBeDragons dependency")
	}
	for _, contract := range []string{"C_Map.SetUserWaypoint", "C_SuperTrack.SetSuperTrackedQuestID", "TomTom.AddWaypoint", "function ns.CanTrackQuest(questID, data)"} {
		if !strings.Contains(waypoints, contract) {
			t.Errorf("Waypoints.lua missing %q", contract)
		}
	}
	breadcrumbs := read(t, base, "Breadcrumbs.lua")
	for _, contract := range []string{
		"function ns.Breadcrumbs.OnQuestAccepted",
		"function ns.Breadcrumbs.OnQuestEnded",
		"function ns.Breadcrumbs.ShowPreview",
		"isBreadcrumb",
		"altQuests",
		"SetBreadcrumbWaypoint",
		"ns.CanTrackQuest",
		"ns.TrackQuest",
	} {
		if !strings.Contains(breadcrumbs, contract) {
			t.Errorf("Breadcrumbs.lua missing %q", contract)
		}
	}
	if strings.Contains(breadcrumbs, "C_Map.SetUserWaypoint") {
		t.Fatal("Breadcrumbs.lua must create waypoints through ns.TrackQuest")
	}
	if strings.Contains(breadcrumbs, "C_QuestLog.SetSelectedQuest") ||
		strings.Contains(breadcrumbs, "C_QuestLog.AbandonQuest") {
		t.Fatal("Breadcrumbs.lua must not select or abandon quests from addon code")
	}
	tooltips := read(t, base, "NPCTooltips.lua")
	for _, contract := range []string{"function Tooltips:GetTurnInRows(npcID)", "turnIns", "marker = \"?\"", "fqpQuestRows"} {
		if !strings.Contains(tooltips, contract) {
			t.Errorf("NPCTooltips.lua missing %q", contract)
		}
	}
	config := read(t, base, "Config.lua")
	for _, contract := range []string{"showNPCTooltips = true", "showNameplateIcons = true", "showMinimapButton = true", "Show minimap button", "showWarEffortAlways = false", "warnSkippedBreadcrumb = true", `key == "iconScale"`, `key == "showInGameNavigation"`, "Dungeon, raid, and attunement quest starts."} {
		if !strings.Contains(config, contract) {
			t.Errorf("Config.lua missing %q", contract)
		}
	}
	for _, contract := range []string{"GetWatchedValues", "taint capture on", "_taintCapture"} {
		if !strings.Contains(config, contract) {
			t.Errorf("Config.lua missing taint capture contract %q", contract)
		}
	}
	questFinder := read(t, base, "QuestFinder.lua")
	for _, contract := range []string{
		"local showAll = { false, false, false }",
		`local showAllButton = CreateFrame("CheckButton"`,
		"showAll[activeTab] = self:GetChecked() and true or false",
	} {
		if !strings.Contains(questFinder, contract) {
			t.Errorf("QuestFinder.lua missing %q", contract)
		}
	}
	if strings.Contains(questFinder, "local showAll = CreateFrame") {
		t.Fatal("QuestFinder.lua shadows the show-all state table with its checkbox frame")
	}
	if strings.Contains(questFinder, "QuestRoute") ||
		strings.Contains(questFinder, "Zone checklist") {
		t.Fatal("QuestFinder.lua still contains the removed zone checklist")
	}
	for _, contract := range []string{
		`row:RegisterForClicks("LeftButtonUp", "RightButtonUp")`,
		`mouseButton == "RightButton"`,
		"ns.ShowWowheadQuestURL(entry.questID)",
		`L["Right-click to open the Wowhead URL."]`,
	} {
		if !strings.Contains(questFinder, contract) {
			t.Errorf("QuestFinder.lua missing %q", contract)
		}
	}
	if _, err := os.Stat(filepath.Join(base, "QuestRoute.lua")); err == nil {
		t.Error("QuestRoute.lua should be removed")
	}
	if _, err := os.Stat(filepath.Join(base, "Database", "DungeonRoutes.lua")); err == nil {
		t.Error("Database/DungeonRoutes.lua should be removed")
	}
	minimap := read(t, base, "MinimapButton.lua")
	for _, contract := range []string{
		"ns.ShowQuestFinder()",
		`L["Right-click: addon settings"]`,
	} {
		if !strings.Contains(minimap, contract) {
			t.Errorf("MinimapButton.lua missing %q", contract)
		}
	}
	if strings.Contains(minimap, "QuestRoute") || strings.Contains(minimap, "IsShiftKeyDown") {
		t.Error("MinimapButton.lua still contains the removed route toggle")
	}
	core := read(t, base, "Core.lua")
	if !strings.Contains(core, `"SKILL_LINES_CHANGED"`) || !strings.Contains(core, "NPCTooltips:Initialize") || !strings.Contains(core, "InvalidateInstanceQuestCache") {
		t.Fatal("Core.lua is missing a required refresh, tooltip, or instance-cache hook")
	}
	if !strings.Contains(core, "ADDON_ACTION_FORBIDDEN") || !strings.Contains(core, "TAINT_BREADCRUMBS") {
		t.Fatal("Core.lua does not capture both blocked and forbidden taint events")
	}
	if !strings.Contains(core, "ns.Breadcrumbs.OnQuestAccepted") || !strings.Contains(core, "ns.Breadcrumbs.OnQuestEnded") {
		t.Fatal("Core.lua does not route quest lifecycle events to breadcrumb warnings")
	}
}
