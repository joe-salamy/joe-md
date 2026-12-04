package ui

import (
	"errors"
	"io/fs"
	"os"
	"path/filepath"
	"strings"
	"unicode"
	"unicode/utf8"

	"github.com/joe-salamy/joe-md/internal/doc"

	"charm.land/bubbles/v2/textinput"
	tea "charm.land/bubbletea/v2"
	"github.com/charmbracelet/x/ansi"
)

// New files are made from the file menu, where you already are when you
// look for where a note goes: n asks for a name in the menu's footer and
// says, as you type, what enter will do with it. Enter creates the file in
// the menu's directory, opens it in a new tab and starts micro on it, since
// a new file is made to be written. A name that is already a file opens it
// instead of failing.

// newFile is the name being typed, and what it resolves to.
type newFile struct {
	input  textinput.Model
	path   string // the file enter makes or opens; "" when the name can't be used
	exists bool   // path is a file already: enter opens it
	note   string // the footer's verdict: what enter does, or what is wrong
	target string // the file the note is about, shown after it
}

// startNewFile is n in the menu: the name input, starting from the filter's
// text so a name that matched nothing is one key away from existing.
func (a *App) startNewFile() tea.Cmd {
	m := a.menu
	m.stopFilter()
	in := newInput(a.opts.Dark, "name.md")
	in.SetValue(strings.TrimSpace(m.filter.Value()))
	in.CursorEnd()
	m.create = &newFile{input: in}
	m.create.resolve(m.dir)
	return m.create.input.Focus()
}

// updateNewFile passes msg to the name input and re-resolves the name when
// it changed: keys and pastes both come through here.
func (m *Menu) updateNewFile(msg tea.Msg) tea.Cmd {
	c := m.create
	before := c.input.Value()
	var cmd tea.Cmd
	c.input, cmd = c.input.Update(msg)
	if c.input.Value() != before {
		c.resolve(m.dir)
	}
	return cmd
}

// setNewFile replaces the name.
func (m *Menu) setNewFile(s string) {
	m.create.input.SetValue(s)
	m.create.resolve(m.dir)
}

// resolve works out where the name points and whether enter can use it.
func (c *newFile) resolve(dir string) {
	c.path, c.exists, c.note, c.target = "", false, "", ""
	name := c.input.Value()
	if strings.TrimSpace(name) == "" {
		return
	}
	p, err := newFilePath(dir, name)
	if err != nil {
		c.note = err.Error()
		return
	}
	shown := tildePath(p)
	if rel, err := filepath.Rel(dir, p); err == nil && filepath.IsLocal(rel) {
		shown = rel
	}
	c.target = sanitizeLine(shown)
	switch fi, err := os.Stat(p); {
	case err == nil && fi.IsDir():
		c.note = "already a directory:"
	case err == nil:
		c.path, c.exists, c.note = p, true, "exists, open"
	case errors.Is(err, fs.ErrNotExist):
		c.path, c.note = p, "create"
	default: // a file in the way of a directory, say: the reason without the path
		var pe *fs.PathError
		if errors.As(err, &pe) {
			err = pe.Err
		}
		c.note = err.Error() + ":"
	}
}

// newFilePath is where name, typed in the menu at dir, makes a file: under
// dir unless it is absolute or starts with ~/, with .md added unless it
// already names a file joe-md reads, so "notes" and "notes.v2" become
// markdown files rather than files the menu hides.
func newFilePath(dir, name string) (string, error) {
	name = strings.TrimSpace(name)
	if strings.HasSuffix(name, "/") || strings.HasSuffix(name, string(filepath.Separator)) {
		return "", errors.New("name the file, not just its directory")
	}
	if rest, ok := strings.CutPrefix(name, "~/"); ok {
		home, err := os.UserHomeDir()
		if err != nil {
			return "", err
		}
		name = filepath.Join(home, rest)
	}
	if base := filepath.Base(filepath.Clean(name)); base == "." || base == ".." {
		return "", errors.New("name the file, not just its directory")
	}
	p := name
	if !filepath.IsAbs(p) {
		p = filepath.Join(dir, p)
	}
	p = filepath.Clean(p)
	if !isDoc(p) {
		p += ".md"
	}
	return p, nil
}

// newFileBody is what a new file starts with: a markdown file gets a title
// made from its name ("meeting-notes.md" is "# Meeting notes") and a blank
// line to write under; a text file starts empty.
func newFileBody(path string) string {
	if !doc.IsMarkdown(path) {
		return ""
	}
	title := strings.TrimSuffix(filepath.Base(path), filepath.Ext(path))
	title = strings.Join(strings.Fields(strings.NewReplacer("-", " ", "_", " ").Replace(title)), " ")
	if title == "" {
		return ""
	}
	r, n := utf8.DecodeRuneInString(title)
	return "# " + string(unicode.ToUpper(r)) + title[n:] + "\n\n"
}

// acceptNewFile is enter: create the file (or take the existing one), open
// it in a new tab and edit it. Failures stay in the footer, with the name
// still there to fix.
func (a *App) acceptNewFile() tea.Cmd {
	c := a.menu.create
	if c.path == "" {
		if c.note == "" {
			c.note = "type a name"
		}
		return nil
	}
	line := 1
	if !c.exists {
		body := newFileBody(c.path)
		if err := createFile(c.path, body); err != nil {
			c.path, c.note = "", err.Error()
			return nil
		}
		if body != "" {
			line = strings.Count(body, "\n") + 1
		}
	}
	if !a.openAt(c.path, openNewTab) {
		c.note = a.msg
		a.msg = ""
		return nil
	}
	a.menu = nil
	a.focus = focusDoc
	if c.exists {
		a.msg = "opened " + tildePath(c.path) + ", which already existed"
		return nil
	}
	cmd := a.editAt(line)
	created := "created " + tildePath(c.path)
	if a.msg != "" {
		created += " · " + a.msg
	}
	a.msg = created
	return cmd
}

// createFile makes path, and any directories it needs, holding body. It
// never overwrites: a file that appeared since the name was typed is an
// error.
func createFile(path, body string) error {
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		return err
	}
	f, err := os.OpenFile(path, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o644)
	if err != nil {
		return err
	}
	_, err = f.WriteString(body)
	if cerr := f.Close(); err == nil {
		err = cerr
	}
	if err != nil {
		os.Remove(path)
	}
	return err
}

// newFileFooter is the menu's footer while naming a file: the name on the
// left, what enter does with it on the right. A long target loses its
// start, so the extension enter adds stays in view.
func (a *App) newFileFooter(inner int) (left, right string) {
	th, c := a.theme, a.menu.create
	left = th.barPrompt.Render(" new ") + c.input.View()
	_, room := a.newFileRoom(inner)
	verb, target := a.newFileVerdict()
	if target != "" {
		if over := cellWidth(verb) + 1 + cellWidth(target) - room; over > 0 {
			target = ansi.TruncateLeft(target, min(over+1, cellWidth(target)), "…")
		}
		target = " " + target
	}
	verb = ansi.Truncate(verb, max(room-cellWidth(target), 1), "…")
	switch {
	case c.path == "" && c.note != "":
		right = th.menuErr.Render(" " + verb + target + " ")
	case target == "":
		right = th.dim.Render(" " + verb + " ")
	default:
		right = th.dim.Render(" "+verb) + th.menuFile.Render(target+" ")
	}
	return left, right
}

// newFileVerdict is the footer's right side, unstyled: the note and its
// target, or the keys to use before there is a name.
func (a *App) newFileVerdict() (verb, target string) {
	c := a.menu.create
	if c.note == "" {
		return a.hint(ctxNewFile, "accept") + " create · " + a.hint(ctxNewFile, "cancel") + " cancel", ""
	}
	return c.note, c.target
}

// newFileRoom splits the footer between the name input and the verdict: the
// verdict gets what it needs unless that would squeeze the name, which keeps
// what is typed plus a little.
func (a *App) newFileRoom(inner int) (input, note int) {
	verb, target := a.newFileVerdict()
	want := cellWidth(verb)
	if target != "" {
		want += 1 + cellWidth(target)
	}
	prompt := cellWidth(" new ")
	name := max(cellWidth(a.menu.create.input.Value())+2, 16)
	note = min(want, max(inner-prompt-name-3, 20))
	return max(inner-prompt-note-3, 1), note
}

// newFileWidth is the room the name input has in the footer.
func (a *App) newFileWidth() int {
	_, _, w, _ := a.menuRect()
	input, _ := a.newFileRoom(max(w-2, 1))
	return input
}
