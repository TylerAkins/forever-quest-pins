package repositorytests

import (
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

func TestDungeonChainGeneratorStartMaps(t *testing.T) {
	luajit, err := exec.LookPath("luajit")
	if err != nil {
		t.Fatal("LuaJIT is required for dungeon chain generator tests: install luajit and put it on PATH")
	}
	base := root(t)
	generator := filepath.Join(base, "tools", "generate-dungeon-chains.lua")
	journal := t.TempDir()
	writeGeneratorFixture(t, journal, fixtureFiles{
		dungeons: `local ADDON_NAME, FDJ = ...
FDJ.DB = {
    ["Test Dungeon"] = {
        level = "10-20",
        quests = {
            {
                id = 1,
                name = "Target",
                level = 10,
                startMap = { mapID = 10, x = 0.10, y = 0.20 },
            },
            {
                id = 2,
                name = "No Map",
                level = 10,
            },
        },
    },
}
`,
		questMaps: `local ADDON_NAME, FDJ = ...
FDJ.QUEST_START_MAPS = {
    [1] = { mapID = 40, x = 0.90, y = 0.90 },
    [3] = { mapID = 20, x = 0.30, y = 0.40 },
    [4] = { mapID = 40, x = 0.90, y = 0.90 },
}
`,
		questChains: `local ADDON_NAME, FDJ = ...
FDJ.QUEST_PREREQ_CHAINS = {
    [1] = {
        { id = 3, name = "Step from start map" },
        { id = 4, name = "Step from details" },
    },
}
FDJ.QUEST_PREREQ_DETAILS = {
    [1] = { map = { mapID = 30, x = 0.70, y = 0.80 } },
    [4] = { map = { mapID = 30, x = 0.50, y = 0.60 } },
}
`,
		questUpdates: "local ADDON_NAME, FDJ = ...\n",
	})

	output := filepath.Join(t.TempDir(), "DungeonChains.lua")
	command := exec.Command(luajit, generator, journal, output)
	command.Dir = base
	if combined, err := command.CombinedOutput(); err != nil {
		t.Fatalf("generator failed: %v\n%s", err, combined)
	}
	generated := read(t, filepath.Dir(output), filepath.Base(output))
	for _, contract := range []string{
		`-- Source: ForeverDungeonJournal 9.9.9`,
		`source = "ForeverDungeonJournal 9.9.9",`,
		`{ id = 1, name = "Target", level = 10, mapID = 10, x = 10.00, y = 20.00,`,
		`{ id = 3, name = "Step from start map", mapID = 20, x = 30.00, y = 40.00 },`,
		`{ id = 4, name = "Step from details", mapID = 30, x = 50.00, y = 60.00 },`,
		"\t\t\t\t{ id = 2, name = \"No Map\", level = 10,\n\t\t\t\t},",
	} {
		if !strings.Contains(generated, contract) {
			t.Errorf("generated dungeon chains missing %q", contract)
		}
	}

	missingMaps := t.TempDir()
	writeGeneratorFixture(t, missingMaps, fixtureFiles{
		dungeons:     "local ADDON_NAME, FDJ = ...\nFDJ.DB = {}\n",
		questMaps:    "local ADDON_NAME, FDJ = ...\n",
		questChains:  "local ADDON_NAME, FDJ = ...\n",
		questUpdates: "local ADDON_NAME, FDJ = ...\n",
	})
	command = exec.Command(luajit, generator, missingMaps, filepath.Join(t.TempDir(), "DungeonChains.lua"))
	command.Dir = base
	combined, err := command.CombinedOutput()
	if err == nil {
		t.Fatal("generator succeeded without QUEST_START_MAPS")
	}
	if !strings.Contains(string(combined), "QUEST_START_MAPS") {
		t.Errorf("generator failure does not name QUEST_START_MAPS: %s", combined)
	}
}

type fixtureFiles struct {
	dungeons     string
	questMaps    string
	questChains  string
	questUpdates string
}

func writeGeneratorFixture(t *testing.T, journal string, files fixtureFiles) {
	t.Helper()
	writeFixtureFile(t, journal, "ForeverDungeonJournal.toc", "## Version: 9.9.9\n")
	writeFixtureFile(t, journal, "Data/Dungeons.lua", files.dungeons)
	writeFixtureFile(t, journal, "Data/QuestMaps.lua", files.questMaps)
	writeFixtureFile(t, journal, "Data/QuestChains.lua", files.questChains)
	writeFixtureFile(t, journal, "Data/QuestUpdates.lua", files.questUpdates)
}

func writeFixtureFile(t *testing.T, base, path, content string) {
	t.Helper()
	full := filepath.Join(base, filepath.FromSlash(path))
	if err := os.MkdirAll(filepath.Dir(full), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(full, []byte(content), 0o644); err != nil {
		t.Fatal(err)
	}
}
