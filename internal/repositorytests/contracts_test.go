package repositorytests

import (
	"encoding/json"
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
	return string(data)
}

func TestAddonTOCAndPackagingContract(t *testing.T) {
	base := root(t)
	toc := read(t, base, "ForeverQuestPins.toc")
	for _, required := range []string{
		"## Interface: 16001",
		"## SavedVariables: ForeverQuestPinsDB, ForeverQuestPinsDB_Settings",
		"## SavedVariablesPerCharacter: ForeverQuestPinsCharDB, ForeverQuestPinsCharacterSettings",
		"## X-License: GPL-3.0-or-later",
		"## X-Website: https://github.com/TylerAkins/forever-quest-markers",
		`Database\QuestTagCorrections.lua`,
		`Database\EventPolicy.lua`,
		`Database\DungeonChains.lua`,
		`Database\BookQuests.lua`,
		`Database\ZoneLevels.lua`,
		`Database\BreadcrumbTargets.lua`,
		"MinimapButton.lua",
		"QuestFinder.lua",
		"ChatQuestLinks.lua",
		"Events.lua",
		"Localization.lua",
	} {
		if !strings.Contains(toc, required) {
			t.Errorf("TOC missing %q", required)
		}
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
		"Database\\ForeverQuests.lua":       "Database\\QuestTagCorrections.lua",
		"Database\\QuestTagCorrections.lua": "Database\\EventPolicy.lua",
		"Database\\EventPolicy.lua":         "Config.lua",
		"Database\\DungeonChains.lua":       "Database\\ExcludedQuests.lua",
		"Database\\VanillaQuests.lua":       "Database\\BookQuests.lua",
		"Database\\BookQuests.lua":          "Localization.lua",
		"Localization.lua":                  "Config.lua",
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
		"QuestLinks.lua":                    "TrackerData.lua",
		"TrackerData.lua":                   "Tracker.lua",
		"Tracker.lua":                       "Core.lua",
		"QuestFinder.lua":                   "Core.lua",
	} {
		if strings.Index(toc, before) < 0 || strings.Index(toc, after) < strings.Index(toc, before) {
			t.Errorf("TOC load order does not place %s before %s", before, after)
		}
	}
	metadata := read(t, base, ".pkgmeta")
	for _, excluded := range []string{"tests", "cmd", "internal", "tools", "go.mod", "go.sum", "CONTRIBUTING.md", "Database/build_report.json"} {
		if !strings.Contains(metadata, "- "+excluded) {
			t.Errorf("packager does not exclude %s", excluded)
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
	} {
		if !strings.Contains(source, contract) {
			t.Errorf("Database/DungeonChains.lua missing %q", contract)
		}
	}
}

func TestBookQuestListMatchesGeneratedDatabase(t *testing.T) {
	base := root(t)
	source := read(t, base, "Database/BookQuests.lua")
	quests := read(t, base, "Database/ForeverQuests.lua")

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
		if !strings.Contains(quests, "["+id+"] = {") {
			t.Errorf("book quest %s is missing from Database/ForeverQuests.lua", id)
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

func TestAddonLeavesBlizzardTrackerNavigationAlone(t *testing.T) {
	base := root(t)
	toc := read(t, base, "ForeverQuestPins.toc")
	if !strings.Contains(toc, "Tracker.lua") {
		t.Fatal("ForeverQuestPins.toc must load the quest tracker module")
	}
	replaced := regexp.MustCompile(`\.(?:BuildQuestWatchInfos|EnumQuestWatchData|SetTrackerTargetButton|SelectFirstButton|UpdateSmartNavigationOverrides)\s*=`)
	for _, line := range strings.Split(toc, "\n") {
		entry := strings.TrimSpace(line)
		if entry == "" || strings.HasPrefix(entry, "#") || !strings.HasSuffix(entry, ".lua") {
			continue
		}
		path := filepath.FromSlash(strings.ReplaceAll(entry, `\`, "/"))
		if match := replaced.FindString(read(t, base, path)); match != "" {
			t.Errorf("%s replaces Blizzard's tracker method %s", entry, match)
		}
	}
	tracker := read(t, base, "Tracker.lua")
	for _, contract := range []string{
		"SetModuleContainerSecurely",
		"target:SetModuleContainer",
		"InputUtil.IsGamepadUIEnabled",
		"InputUtil.RegisterForInterfaceTransitions",
		"C_XMLUtil.GetTemplateInfo",
		"SetScrollChild",
		"QuestObjectiveTrackerMixin.LayoutContents",
		"AddFilterEmptyBlock",
		"RegisterModuleEvents",
		"UnregisterModuleEvents",
		"UnregisterEvent(QuestObjectiveTracker.events[i])",
		"RegisterEvent(QuestObjectiveTracker.events[i])",
		"CopyFramePosition",
		"FramePositionKey",
		"self.sourcePoint",
	} {
		if !strings.Contains(tracker, contract) {
			t.Errorf("Tracker.lua missing %q", contract)
		}
	}
	for _, forbidden := range []string{
		"StartMoving",
		"SetMovable(true)",
		"SetUserPlaced(true)",
		"RegisterForDrag",
	} {
		if strings.Contains(tracker, forbidden) {
			t.Errorf("Tracker.lua still makes the tracker movable outside Edit Mode with %q", forbidden)
		}
	}
	if strings.Contains(tracker, "HookTrackerMenu(QuestObjectiveTracker") {
		t.Fatal("Tracker.lua must not hook Blizzard's header while the beta is off")
	}
}

func TestGeneratedDatabaseMatchesReportAndStableContracts(t *testing.T) {
	base := root(t)
	quests := read(t, base, "Database/ForeverQuests.lua")
	metadata := read(t, base, "Database/Metadata.lua")
	tagCorrections := read(t, base, "Database/QuestTagCorrections.lua")
	eventPolicy := read(t, base, "Database/EventPolicy.lua")
	var report struct {
		Artifact struct {
			Commit   string `json:"commit"`
			SHA256   string `json:"sha256"`
			Flavor   string `json:"flavor"`
			Contract int    `json:"contract_version"`
		} `json:"artifact"`
		Policy struct {
			Commit          string `json:"commit"`
			EventWindows    int    `json:"event_windows"`
			EventOverrides  int    `json:"event_overrides"`
			DisabledEvents  int    `json:"disabled_events"`
			WarEffortQuests int    `json:"war_effort_quests"`
			LunarYears      int    `json:"lunar_years"`
		} `json:"policy"`
		PolicyCoverage struct {
			YearlyMarked   int `json:"yearly_marked"`
			InstanceStatic int `json:"instance_static"`
		} `json:"policy_coverage"`
		Counts struct {
			Quests              int `json:"quests"`
			QuestsWithCoords    int `json:"quests_with_coords"`
			CoordPins           int `json:"coord_pins"`
			QuestsWithTurnIns   int `json:"quests_with_turn_ins"`
			TurnInNPCs          int `json:"turn_in_npcs"`
			TurnInObjects       int `json:"turn_in_objects"`
			InstanceQuests      int `json:"instance_quests"`
			YearlyQuests        int `json:"yearly_quests"`
			RepeatableQuests    int `json:"repeatable_quests"`
			MonthlyQuests       int `json:"monthly_quests"`
			BreadcrumbQuests    int `json:"breadcrumb_quests"`
			QuestsWithRaces     int `json:"quests_with_races"`
			QuestsWithClasses   int `json:"quests_with_classes"`
			QuestsWithSkill     int `json:"quests_with_skill"`
			QuestsWithPrereqs   int `json:"quests_with_prereqs"`
			QuestsWithAltQuests int `json:"quests_with_alt_quests"`
		} `json:"counts"`
		StartGaps map[string]int `json:"start_gaps"`
	}
	if err := json.Unmarshal([]byte(read(t, base, "Database/build_report.json")), &report); err != nil {
		t.Fatal(err)
	}
	if report.Artifact.Flavor != "Forever" || report.Artifact.Contract != 5 {
		t.Fatalf("unexpected artifact contract: %+v", report.Artifact)
	}
	for _, content := range []string{quests, metadata, tagCorrections, eventPolicy} {
		for _, header := range []string{"-- AUTO-GENERATED FILE", "-- DO NOT EDIT MANUALLY", "-- Generated by cmd/fqp build-db"} {
			if !strings.Contains(content, header) {
				t.Errorf("generated output missing %q", header)
			}
		}
	}
	if !strings.Contains(quests, "-- Source: QuestieDB-Forever") ||
		!strings.Contains(quests, "-- Artifact commit: "+report.Artifact.Commit) ||
		!strings.Contains(quests, "-- Artifact SHA-256: "+report.Artifact.SHA256) ||
		!strings.Contains(quests, "-- Policy commit: "+report.Policy.Commit) {
		t.Fatal("quest database headers disagree with the build report provenance")
	}
	for _, contract := range []string{
		`source = "QuestieDB-Forever"`,
		`artifactCommit = "` + report.Artifact.Commit + `"`,
		`artifactSHA256 = "` + report.Artifact.SHA256 + `"`,
		`policyCommit = "` + report.Policy.Commit + `"`,
		`flavor = "Forever"`,
		`contractVersion = 5`,
		`questCount = ` + strconv.Itoa(report.Counts.Quests),
		`coordCount = ` + strconv.Itoa(report.Counts.CoordPins),
	} {
		if !strings.Contains(metadata, contract) {
			t.Errorf("metadata missing %q", contract)
		}
	}
	if !strings.Contains(tagCorrections, "-- Policy commit: "+report.Policy.Commit) {
		t.Fatal("tag correction output disagrees with the build report policy commit")
	}
	if !strings.Contains(eventPolicy, "-- Policy commit: "+report.Policy.Commit) {
		t.Fatal("event policy output disagrees with the build report policy commit")
	}
	questPart := strings.SplitN(quests, "ns.ByMap = {", 2)[0]
	questRows := regexp.MustCompile(`(?m)^\s*\[(\d+)\] = \{([^\n]*)`).FindAllStringSubmatch(questPart, -1)
	if len(questRows) != report.Counts.Quests {
		t.Fatalf("database has %d quest records, report says %d", len(questRows), report.Counts.Quests)
	}
	questSet := make(map[int]struct{}, len(questRows))
	yearlySet := make(map[int]struct{})
	withCoords := 0
	for _, match := range questRows {
		id, _ := strconv.Atoi(match[1])
		questSet[id] = struct{}{}
		if strings.Contains(match[2], "isYearly=true") {
			yearlySet[id] = struct{}{}
		}
		if strings.Contains(match[2], "mapID=") {
			withCoords++
		}
	}
	if withCoords != report.Counts.QuestsWithCoords {
		t.Fatalf("database has %d quest records with coordinates, report says %d", withCoords, report.Counts.QuestsWithCoords)
	}
	byMap := strings.SplitN(quests, "ns.ByMap = {", 2)
	if len(byMap) != 2 {
		t.Fatal("generated database is missing its map index")
	}
	mapRows := regexp.MustCompile(`(?m)^\s*\[(\d+)\] = \{([^}]*)\}`).FindAllStringSubmatch(byMap[1], -1)
	for _, row := range mapRows {
		for _, value := range regexp.MustCompile(`\d+`).FindAllString(row[2], -1) {
			id, _ := strconv.Atoi(value)
			if _, exists := questSet[id]; !exists {
				t.Errorf("map index references missing quest %d", id)
			}
		}
	}
	flagCounts := map[string]int{
		"isAttunement":    countMatches(questPart, `isAttunement=true`),
		"isInstanceQuest": countMatches(questPart, `isInstanceQuest=true`),
		"isYearly":        countMatches(questPart, `isYearly=true`),
		"repeatable":      countMatches(questPart, `repeatable=true`),
		"isMonthly":       countMatches(questPart, `isMonthly=true`),
		"isBreadcrumb":    countMatches(questPart, `isBreadcrumb=true`),
		"startsFromItem":  countMatches(questPart, `startsFromItem=true`),
	}
	if flagCounts["isAttunement"] != 0 {
		t.Fatal("ATT-only isAttunement flag survived generation")
	}
	if flagCounts["isInstanceQuest"] != report.Counts.InstanceQuests {
		t.Fatalf("isInstanceQuest count = %d, report says %d", flagCounts["isInstanceQuest"], report.Counts.InstanceQuests)
	}
	if flagCounts["isYearly"] != report.Counts.YearlyQuests {
		t.Fatalf("isYearly count = %d, report says %d", flagCounts["isYearly"], report.Counts.YearlyQuests)
	}
	if flagCounts["repeatable"] != report.Counts.RepeatableQuests {
		t.Fatalf("repeatable count = %d, report says %d", flagCounts["repeatable"], report.Counts.RepeatableQuests)
	}
	if flagCounts["isMonthly"] != report.Counts.MonthlyQuests {
		t.Fatalf("isMonthly count = %d, report says %d", flagCounts["isMonthly"], report.Counts.MonthlyQuests)
	}
	if flagCounts["isBreadcrumb"] != report.Counts.BreadcrumbQuests {
		t.Fatalf("isBreadcrumb count = %d, report says %d", flagCounts["isBreadcrumb"], report.Counts.BreadcrumbQuests)
	}
	if flagCounts["startsFromItem"] <= 0 {
		t.Fatal("generation produced no item-drop quest starts")
	}
	if report.PolicyCoverage.YearlyMarked != report.Counts.YearlyQuests {
		t.Fatalf("yearly policy coverage = %d, report counts %d", report.PolicyCoverage.YearlyMarked, report.Counts.YearlyQuests)
	}
	if report.PolicyCoverage.InstanceStatic != report.Counts.InstanceQuests {
		t.Fatalf("instance policy coverage = %d, report counts %d", report.PolicyCoverage.InstanceStatic, report.Counts.InstanceQuests)
	}
	byQuestRows := regexp.MustCompile(`(?m)^\t\t\[(\d+)\] = "([^"]+)",$`).FindAllStringSubmatch(eventPolicy, -1)
	byQuestEvent := make(map[int]string, len(byQuestRows))
	referencedEvents := make(map[string]bool)
	for _, row := range byQuestRows {
		id, _ := strconv.Atoi(row[1])
		if _, exists := yearlySet[id]; !exists {
			t.Errorf("event policy maps non-yearly quest %d", id)
		}
		byQuestEvent[id] = row[2]
		referencedEvents[row[2]] = true
	}
	for id := range yearlySet {
		if _, exists := byQuestEvent[id]; !exists {
			t.Errorf("yearly quest %d has no event mapping in EventPolicy.lua", id)
		}
	}
	eventsSection := luaSection(eventPolicy, "events")
	overridesSection := luaSection(eventPolicy, "overrides")
	lunarSection := luaSection(eventPolicy, "lunar")
	disabledSection := luaSection(eventPolicy, "disabled")
	warEffortSection := luaSection(eventPolicy, "warEffort")
	for eventName := range referencedEvents {
		if eventName == "Lunar Festival" {
			if lunarSection == "" {
				t.Error("Lunar Festival quests need a lunar year table")
			}
			continue
		}
		if !strings.Contains(eventsSection, `["`+eventName+`"] = { {`) &&
			!strings.Contains(disabledSection, `["`+eventName+`"] = true`) {
			t.Errorf("event %q has neither a window nor a disabled marker", eventName)
		}
	}
	windowCount := countMatches(eventsSection, `(?m)^\t\t\["[^"]+"\] = \{ \{`)
	if windowCount != report.Policy.EventWindows {
		t.Errorf("event policy has %d windows, report says %d", windowCount, report.Policy.EventWindows)
	}
	overrideCount := countMatches(overridesSection, `(?m)^\t\t\[\d+\] = \{ \{`)
	if overrideCount != report.Policy.EventOverrides {
		t.Errorf("event policy has %d overrides, report says %d", overrideCount, report.Policy.EventOverrides)
	}
	lunarCount := countMatches(lunarSection, `(?m)^\t\t\[\d+\] = \{ \{`)
	if lunarCount != report.Policy.LunarYears {
		t.Errorf("event policy has %d lunar years, report says %d", lunarCount, report.Policy.LunarYears)
	}
	disabledCount := countMatches(disabledSection, `= true`)
	if disabledCount != report.Policy.DisabledEvents {
		t.Errorf("event policy has %d disabled events, report says %d", disabledCount, report.Policy.DisabledEvents)
	}
	warEffortCount := countMatches(warEffortSection, `= true`)
	if warEffortCount != report.Policy.WarEffortQuests {
		t.Errorf("event policy has %d war effort quests, report says %d", warEffortCount, report.Policy.WarEffortQuests)
	}
	for _, questID := range []string{"8811", "8792"} {
		if !strings.Contains(warEffortSection, "["+questID+"] = true") {
			t.Errorf("war effort list is missing quest %s", questID)
		}
	}
	if strings.Contains(warEffortSection, "[8789] = true") {
		t.Error("8789 is not an AQ war effort quest")
	}
	if report.Counts.TurnInNPCs <= 0 || report.Counts.TurnInObjects <= 0 || report.Counts.QuestsWithTurnIns <= 0 {
		t.Fatal("generation produced no turn-in targets")
	}
	for questID, pattern := range map[string]string{
		"754":   `\[754\] = \{ zone=1412, mapID=1412, x=47\.52, y=63\.58`,
		"8673":  `\[8673\] = \{[^\n]*isYearly=true`,
		"17":    `\[17\] = \{[^\n]*isInstanceQuest=true`,
		"96102": `\[96102\] = \{[^\n]*requireSkill=197`,
		"123":   `\[123\] = \{[^\n]*startsFromItem=true`,
		"184":   `\[184\] = \{[^\n]*startsFromItem=true`,
	} {
		if !regexp.MustCompile(pattern).MatchString(questPart) {
			t.Errorf("quest %s does not match its generated-data contract", questID)
		}
	}
	for _, retired := range []string{"attTitle", "isAttunement", "databaseCommit", "attCommit", "event=", "isDaily=", "isWeekly=", "isWorldQuest="} {
		if strings.Contains(quests, retired) || strings.Contains(metadata, retired) {
			t.Errorf("generated files contain retired field %q", retired)
		}
	}
	if report.StartGaps["unmapped_zone"] != 0 || report.StartGaps["no_dungeon_entrance"] != 0 || report.StartGaps["missing_entity"] != 0 {
		t.Fatalf("build report contains unresolved data errors: %v", report.StartGaps)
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
	for _, workflow := range []string{"ci.yml", "release.yml", "update-questie-db.yml", "update-forever-interface.yml"} {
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
	releaseWorkflow := read(t, base, filepath.Join(".github", "workflows", "release.yml"))
	if !strings.Contains(releaseWorkflow, "Database/ForeverQuests.lua Database/EventPolicy.lua") {
		t.Error("release workflow does not treat EventPolicy.lua changes as release content")
	}
	ciWorkflow := read(t, base, filepath.Join(".github", "workflows", "ci.yml"))
	if !strings.Contains(ciWorkflow, "Database/EventPolicy.lua") {
		t.Error("CI does not validate EventPolicy.lua drift")
	}
	updateWorkflow := read(t, base, filepath.Join(".github", "workflows", "update-questie-db.yml"))
	if !strings.Contains(updateWorkflow, "Database/EventPolicy.lua") {
		t.Error("QuestieDB update workflow does not include EventPolicy.lua")
	}
	if strings.Contains(read(t, base, "go.mod"), "lupa") {
		t.Fatal("Go module still depends on Lupa")
	}
}

func TestQuestieDBUpdateUsesStableRelease(t *testing.T) {
	base := root(t)
	workflow := read(t, base, filepath.Join(".github", "workflows", "update-questie-db.yml"))
	for _, expected := range []string{
		"https://api.github.com/repos/Questie/QuestieDB/releases/latest",
		`--questiedb-ref "$QUESTIEDB_REF"`,
		"ref=${RELEASE_TAG}",
	} {
		if !strings.Contains(workflow, expected) {
			t.Errorf("QuestieDB update workflow is missing %q", expected)
		}
	}
	for _, retired := range []string{"releases/tags/preview", "--questiedb-ref preview"} {
		if strings.Contains(workflow, retired) {
			t.Errorf("QuestieDB update workflow still uses the preview artifact: %q", retired)
		}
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
	for _, command := range []string{"build-db", "release", "update-interface", "compile-addon", "repair-settings", "generate-icon"} {
		if !strings.Contains(readme+development, "./cmd/fqp "+command) {
			t.Errorf("documentation omits Go command %s", command)
		}
	}
	if !strings.Contains(readme+development, "--questiedb") || !strings.Contains(readme+development, "QuestieDB") {
		t.Error("documentation does not describe the QuestieDB build source")
	}
	for _, path := range []string{"cmd/fqp/main.go", "internal/questdb/build.go", "internal/questiedb/artifact.go", "internal/questiepolicy/policy.go", "internal/release/release.go", "internal/foreverupdate/update.go", "internal/addontools/addontools.go"} {
		if _, err := os.Stat(filepath.Join(base, path)); err != nil {
			t.Errorf("missing Go implementation %s", path)
		}
	}
	for _, retired := range []string{"internal/attdsl", "tools/att_dsl"} {
		if _, err := os.Stat(filepath.Join(base, retired)); err == nil {
			t.Errorf("obsolete ATT implementation still exists at %s", retired)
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
	if !strings.Contains(core, "ns.Breadcrumbs.OnQuestAccepted") || !strings.Contains(core, "ns.Breadcrumbs.OnQuestEnded") {
		t.Fatal("Core.lua does not route quest lifecycle events to breadcrumb warnings")
	}
}
