package release

import (
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
)

var (
	versionPattern = regexp.MustCompile(`^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$`)
	emailPattern   = regexp.MustCompile(`[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}`)
	dateHeading    = regexp.MustCompile(`(?m)^## (\d+\.\d+\.\d+)(?:\s+[-—].*)?$`)
)

type Version struct {
	Major int
	Minor int
	Patch int
}

func ParseVersion(value string) (Version, error) {
	parts := versionPattern.FindStringSubmatch(strings.TrimSpace(value))
	if parts == nil {
		return Version{}, fmt.Errorf("invalid stable version: %q", value)
	}
	numbers := make([]int, 3)
	for i := range numbers {
		number, err := strconv.Atoi(parts[i+1])
		if err != nil {
			return Version{}, fmt.Errorf("invalid stable version: %q", value)
		}
		numbers[i] = number
	}
	return Version{Major: numbers[0], Minor: numbers[1], Patch: numbers[2]}, nil
}

func (v Version) NextPatch() Version { return Version{v.Major, v.Minor, v.Patch + 1} }

func (v Version) Compare(other Version) int {
	if v.Major != other.Major {
		if v.Major < other.Major {
			return -1
		}
		return 1
	}
	if v.Minor != other.Minor {
		if v.Minor < other.Minor {
			return -1
		}
		return 1
	}
	if v.Patch != other.Patch {
		if v.Patch < other.Patch {
			return -1
		}
		return 1
	}
	return 0
}

func (v Version) String() string { return fmt.Sprintf("%d.%d.%d", v.Major, v.Minor, v.Patch) }

func PlanAutomatedRelease(previousText, currentText string, changed bool) (string, error) {
	if !changed {
		return "", nil
	}
	previous, err := ParseVersion(previousText)
	if err != nil {
		return "", err
	}
	current, err := ParseVersion(currentText)
	if err != nil {
		return "", err
	}
	if current.Compare(previous) <= 0 {
		return "", fmt.Errorf("release content changed, but VERSION must advance from %s; found %s", previous, current)
	}
	// Automated database and interface PRs bump the patch. A maintainer may
	// prepare a minor or major release manually.
	if current.Major == previous.Major && current.Minor == previous.Minor {
		expected := previous.NextPatch()
		if current != expected {
			return "", fmt.Errorf("release content changed, but VERSION must advance from %s to %s; found %s", previous, expected, current)
		}
	}
	return "v" + current.String(), nil
}

func PlanTag(existingSHA, targetSHA string) (string, error) {
	if targetSHA == "" {
		return "", errors.New("target tag commit SHA is required")
	}
	if existingSHA == "" {
		return "create", nil
	}
	if existingSHA != targetSHA {
		return "", fmt.Errorf("tag already points to %s, not target commit %s", existingSHA, targetSHA)
	}
	return "reuse", nil
}

func ValidateReleaseNotes(notes string, version Version) error {
	matches := dateHeading.FindAllStringSubmatch(notes, -1)
	if len(matches) != 1 || matches[0][1] != version.String() {
		return fmt.Errorf("RELEASE_NOTES.md must contain exactly one release heading for %s", version)
	}
	if emailPattern.MatchString(notes) {
		return errors.New("RELEASE_NOTES.md must not contain email addresses")
	}
	return nil
}

func ReleaseNotes(entry string, version Version) (string, error) {
	notes := strings.TrimRight(entry, " \t\r\n") + "\n"
	if err := ValidateReleaseNotes(notes, version); err != nil {
		return "", err
	}
	return notes, nil
}

func ReplaceOrInsertChangelogEntry(changelog string, version Version, entry string) (string, error) {
	var sectionPattern = regexp.MustCompile(`(?m)^## (\d+\.\d+\.\d+)(?:\s+[-—].*)?$`)
	headings := sectionPattern.FindAllStringSubmatchIndex(changelog, -1)
	for index, heading := range headings {
		if changelog[heading[2]:heading[3]] != version.String() {
			continue
		}
		end := len(changelog)
		if index+1 < len(headings) {
			end = headings[index+1][0]
		}
		return changelog[:heading[0]] + strings.TrimRight(entry, " \t\r\n") + "\n\n" + changelog[end:], nil
	}
	firstRelease := regexp.MustCompile(`(?m)^## \d+\.\d+\.\d+`).FindStringIndex(changelog)
	if firstRelease == nil {
		return "", errors.New("CHANGELOG.md has no release heading")
	}
	return changelog[:firstRelease[0]] + entry + "\n" + changelog[firstRelease[0]:], nil
}

func Run(args []string, stdout io.Writer) error {
	if len(args) == 0 {
		return errors.New("release requires validate, validate-notes, or validate-tag")
	}
	switch args[0] {
	case "validate":
		flags := flag.NewFlagSet("validate", flag.ContinueOnError)
		flags.SetOutput(io.Discard)
		previous := flags.String("previous-version", "", "previous stable version")
		current := flags.String("current-version", "", "current stable version")
		changed := flags.Bool("release-content-changed", false, "release content changed")
		root := flags.String("root", ".", "repository root")
		if err := flags.Parse(args[1:]); err != nil {
			return err
		}
		tag, err := PlanAutomatedRelease(*previous, *current, *changed)
		if err != nil || tag == "" {
			return err
		}
		version, err := ParseVersion(*current)
		if err != nil {
			return err
		}
		notes, err := os.ReadFile(filepath.Join(*root, "RELEASE_NOTES.md"))
		if err != nil {
			return err
		}
		if err := ValidateReleaseNotes(string(notes), version); err != nil {
			return err
		}
		_, err = fmt.Fprintln(stdout, tag)
		return err
	case "validate-notes":
		flags := flag.NewFlagSet("validate-notes", flag.ContinueOnError)
		flags.SetOutput(io.Discard)
		versionText := flags.String("version", "", "stable version")
		root := flags.String("root", ".", "repository root")
		if err := flags.Parse(args[1:]); err != nil {
			return err
		}
		version, err := ParseVersion(*versionText)
		if err != nil {
			return err
		}
		notes, err := os.ReadFile(filepath.Join(*root, "RELEASE_NOTES.md"))
		if err != nil {
			return err
		}
		return ValidateReleaseNotes(string(notes), version)
	case "validate-tag":
		flags := flag.NewFlagSet("validate-tag", flag.ContinueOnError)
		flags.SetOutput(io.Discard)
		existing := flags.String("existing-sha", "", "existing tag commit SHA")
		target := flags.String("target-sha", "", "target commit SHA")
		if err := flags.Parse(args[1:]); err != nil {
			return err
		}
		decision, err := PlanTag(*existing, *target)
		if err != nil {
			return err
		}
		_, err = fmt.Fprintln(stdout, decision)
		return err
	default:
		return fmt.Errorf("unknown release command %q", args[0])
	}
}
