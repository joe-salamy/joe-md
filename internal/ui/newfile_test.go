package ui

import (
	"os"
	"path/filepath"
	"strings"
	"testing"

	tea "charm.land/bubbletea/v2"
)

// n in the menu names a file: .md is added, missing directories are made,
// the file starts with a title from its name and opens in a new tab.
func TestMenuNewFile(t *testing.T) {
	dir := fixture(t)
	a := newTestApp(t, filepath.Join(dir, "a.md"))
	press(a, "o", "n")
	typeText(a, "ideas/meeting-notes")
	if c := a.menu.create; c.note != "create" || c.target != filepath.Join("ideas", "meeting-notes.md") {
		t.Fatalf("footer before enter: %q %q", c.note, c.target)
	}
	press(a, "enter")
	p := filepath.Join(dir, "ideas", "meeting-notes.md")
	b, err := os.ReadFile(p)
	if err != nil {
		t.Fatal(err)
	}
	if string(b) != "# Meeting notes\n\n" {
		t.Fatalf("body %q", b)
	}
	if a.menu != nil || len(a.tabs) != 2 || a.pane.doc.Path != p {
		t.Fatalf("new file should open in a new tab: menu %v, tabs %d", a.menu != nil, len(a.tabs))
	}
	if !strings.HasPrefix(a.msg, "created ") {
		t.Fatalf("status %q", a.msg)
	}
}

// A name that is already a file opens it, untouched.
func TestMenuNewFileExisting(t *testing.T) {
	dir := fixture(t)
	a := newTestApp(t, filepath.Join(dir, "a.md"))
	press(a, "o", "n")
	typeText(a, "b")
	if c := a.menu.create; c.note != "exists, open" || c.target != "b.md" {
		t.Fatalf("footer: %q %q", c.note, c.target)
	}
	press(a, "enter")
	if b, _ := os.ReadFile(filepath.Join(dir, "b.md")); string(b) != "# b.md\n\ntext\n" {
		t.Fatalf("existing file changed: %q", b)
	}
	if a.menu != nil || a.pane.doc.Name != "b.md" {
		t.Fatal("an existing name should open that file")
	}
}

// Names that can't be a file stay in the footer with the reason, and enter
// does nothing; esc gives up without closing the menu.
func TestMenuNewFileBadNames(t *testing.T) {
	dir := fixture(t)
	a := newTestApp(t, filepath.Join(dir, "a.md"))
	press(a, "o", "n", "enter")
	if a.menu == nil || a.menu.create.note != "type a name" {
		t.Fatal("enter on an empty name should ask for one")
	}
	typeText(a, "docs/")
	press(a, "enter")
	if a.menu == nil || a.menu.create.path != "" || !strings.Contains(a.menu.create.note, "directory") {
		t.Fatalf("a directory name: %+v", a.menu.create)
	}
	typeText(a, "c.md/x")
	if !strings.Contains(a.menu.create.note, "not a directory") {
		t.Fatalf("a file as a directory: %q", a.menu.create.note)
	}
	press(a, "esc")
	if a.menu == nil || a.menu.create != nil {
		t.Fatal("esc should stop naming and keep the menu")
	}
	if _, err := os.Stat(filepath.Join(dir, "docs", "c.md", "x.md")); err == nil {
		t.Fatal("nothing should have been made")
	}
}

// ctrl+n while filtering starts the name from the filter.
func TestMenuNewFileFromFilter(t *testing.T) {
	dir := fixture(t)
	a := newTestApp(t, filepath.Join(dir, "a.md"))
	press(a, "o", "/")
	typeText(a, "todo")
	mkey(a, 'n', "", tea.ModCtrl)
	if a.menu.create == nil || a.menu.create.input.Value() != "todo" || a.menu.filtering {
		t.Fatal("ctrl+n should start the name from the filter")
	}
	typeText(a, ".txt")
	press(a, "enter")
	if b, err := os.ReadFile(filepath.Join(dir, "todo.txt")); err != nil || len(b) != 0 {
		t.Fatalf("a .txt file starts empty: %q, %v", b, err)
	}
}

func TestNewFilePath(t *testing.T) {
	for name, want := range map[string]string{
		"notes":        "/d/notes.md",
		"notes.v2":     "/d/notes.v2.md",
		"README.MD":    "/d/README.MD",
		" a/b.txt ":    "/d/a/b.txt",
		"../up":        "/up.md",
		"/abs/x.mdown": "/abs/x.mdown",
	} {
		if got, err := newFilePath("/d", name); err != nil || got != filepath.FromSlash(want) {
			t.Errorf("%q: %q, %v; want %q", name, got, err, want)
		}
	}
	for _, name := range []string{"a/", "..", "."} {
		if _, err := newFilePath("/d", name); err == nil {
			t.Errorf("%q should be an error", name)
		}
	}
}
