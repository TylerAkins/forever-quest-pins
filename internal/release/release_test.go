package release

import "testing"

func TestPlanAutomatedRelease(t *testing.T) {
	tests := []struct {
		name, previous, current string
		changed                 bool
		want                    string
		wantErr                 bool
	}{
		{"no change", "1.2.3", "1.2.3", false, "", false},
		{"next patch", "1.2.3", "1.2.4", true, "v1.2.4", false},
		{"manual minor", "1.2.3", "1.3.0", true, "v1.3.0", false},
		{"manual major", "1.2.3", "2.0.0", true, "v2.0.0", false},
		{"wrong increment", "1.2.3", "1.2.5", true, "", true},
		{"downgrade", "1.2.3", "1.2.2", true, "", true},
		{"invalid version", "1.02.3", "1.2.4", true, "", true},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			got, err := PlanAutomatedRelease(tt.previous, tt.current, tt.changed)
			if (err != nil) != tt.wantErr || got != tt.want {
				t.Fatalf("PlanAutomatedRelease() = %q, %v; want %q, error=%v", got, err, tt.want, tt.wantErr)
			}
		})
	}
}

func TestPlanTagRejectsCollision(t *testing.T) {
	if got, err := PlanTag("same", "same"); err != nil || got != "reuse" {
		t.Fatalf("PlanTag(same SHA) = %q, %v; want reuse", got, err)
	}
	if _, err := PlanTag("old", "new"); err == nil {
		t.Fatal("PlanTag accepted a tag pointing at another commit")
	}
}

func TestParseVersionRejectsPrefixedTag(t *testing.T) {
	if _, err := ParseVersion("v0.1.21"); err == nil {
		t.Fatal("tag prefix was accepted as a version")
	}
}

func TestReleaseNotesRequireOneCurrentVersionAndNoEmail(t *testing.T) {
	version := Version{Major: 1, Minor: 2, Patch: 3}
	if err := ValidateReleaseNotes("## 1.2.3 - 2026-01-01\n\nNotes\n", version); err != nil {
		t.Fatal(err)
	}
	for _, notes := range []string{"## 1.2.2 - old\n", "## 1.2.3 - date\n## 1.2.3 - again\n", "## 1.2.3 - date\ncontact x@example.com\n"} {
		if err := ValidateReleaseNotes(notes, version); err == nil {
			t.Fatalf("ValidateReleaseNotes accepted %q", notes)
		}
	}
}
