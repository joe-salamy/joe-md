package ui

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"time"

	"github.com/joe-salamy/joe-md/internal/doc"
	"github.com/joe-salamy/joe-md/internal/natural"

	"charm.land/bubbles/v2/textinput"
	tea "charm.land/bubbletea/v2"
	"github.com/charmbracelet/x/ansi"
)

// The menu is a pop-up file browser over the document that lists one
// directory at a time, like lf. Directories are entered and left with l / h,
// and files open in tabs. The name filter runs as you type because it only
// scans one directory's names, which can't lag the way searching file
// contents would.

// Menu is the open pop-up's state. showAll and hideIgnored live on App so
// they survive closing the menu.
//
// Multi-select marks files, like a file manager: shift extends the marks
// from an anchor entry to the cursor, ctrl moves the cursor without touching
// them, space and t flip the entry under the cursor, and enter opens every
// marked file. Only files can be marked: directories are entered, not
// opened, and the ../ entry is never marked. Plain moves clear the marks, a
// new directory clears them, and refiltering keeps the marks that are still
// shown.
type Menu struct {
	list          // over shown
	dir           string
	entries       []entry
	shown         []int // indexes into entries that pass the hidden and filter rules
	filter        textinput.Model
	filtering     bool   // the filter input has the keyboard
	pending       string // the keys so far of a sequence ("g")
	err           string
	sel           map[int]bool // marked entry indexes
	ext           map[int]bool // marks the last extend added, so shrinking it unmarks
	anchor        int          // shown position the next extend starts from
	ignoredLoaded bool         // entries' ignored flags are current
	create        *newFile     // the name of a file to make, while typing it
}

type entry struct {
	name    string
	dir     bool
	parent  bool // the ../ entry
	hidden  bool // a dotfile
	ignored bool // ignored by git
	doc     bool // a markdown or plain-text file, listed by default
}

// isDoc reports whether the file is one joe-md reads: markdown or plain text.
func isDoc(name string) bool { return doc.IsMarkdown(name) || doc.IsPlainText(name) }

// openMenu pops the menu up at dir with the cursor on the entry named sel.
func (a *App) openMenu(dir, sel string) tea.Cmd {
	a.menu = &Menu{filter: newInput(a.opts.Dark, "filter names")}
	if !a.menuLoad(dir, sel) {
		a.menu.dir = dir // show the error in an empty listing
	}
	return nil
}

// menuHere is o: the menu at the current file's directory, on that file.
func (a *App) menuHere() tea.Cmd {
	if a.pane != nil {
		return a.openMenu(filepath.Dir(a.pane.doc.Path), a.pane.doc.Name)
	}
	dir, err := filepath.Abs(".")
	if err != nil {
		dir = "."
	}
	return a.openMenu(dir, "")
}

// menuLoad lists dir, putting the cursor on sel. On error the menu stays
// where it was and shows the error.
func (a *App) menuLoad(dir, sel string) bool {
	m := a.menu
	es, err := listDir(dir)
	if err != nil {
		m.err = err.Error()
		return false
	}
	m.dir, m.entries, m.err = dir, es, ""
	m.ignoredLoaded = false
	warn := ""
	if a.menuHideIgnored || a.menuDimIgnored {
		warn = m.loadIgnored()
	}
	m.shown = nil           // indexes the old listing
	m.sel, m.ext = nil, nil // entries changed: every mark is stale
	m.filter.SetValue("")
	m.filtering = false
	m.cursor, m.offset = 0, 0
	m.refilter(a.menuAll, a.menuHideIgnored, a.menuRows())
	m.selectName(sel, a.menuRows())
	if warn != "" {
		m.err = warn
	}
	return true
}

// ensureMenuIgnored loads the menu's ignored flags if the listing does not
// have them yet, so turning the ignored display on costs one git call per
// directory rather than one per toggle.
func (a *App) ensureMenuIgnored() {
	if a.menu == nil || !a.menuHideIgnored && !a.menuDimIgnored {
		return
	}
	if warn := a.menu.loadIgnored(); warn != "" {
		a.menu.err = warn
	}
}

// loadIgnored asks git which entries of the listing are ignored, once per
// listing: later calls are free. A failure comes back as a warning.
func (m *Menu) loadIgnored() string {
	if m.ignoredLoaded {
		return ""
	}
	ignored, warn := gitIgnored(m.dir, m.entries)
	for i := range m.entries {
		m.entries[i].ignored = ignored[m.entries[i].name]
	}
	m.ignoredLoaded = true
	return warn
}

// listDir reads dir: directories first, then files, each sorted by name
// ignoring case, after a ../ entry unless dir is the root.
func listDir(dir string) ([]entry, error) {
	f, err := os.Open(dir)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	// ReadDir(-1) leaves the entries in directory order: they are sorted
	// below, and os.ReadDir's byte-order sort would only be thrown away.
	des, err := f.ReadDir(-1)
	if err != nil {
		return nil, err
	}
	es := make([]entry, 0, len(des)+1)
	for _, de := range des {
		name := de.Name()
		isDir := de.IsDir()
		if de.Type()&fs.ModeSymlink != 0 {
			if fi, err := os.Stat(filepath.Join(dir, name)); err == nil {
				isDir = fi.IsDir()
			}
		}
		es = append(es, entry{name: name, dir: isDir, hidden: strings.HasPrefix(name, "."), doc: !isDir && isDoc(name)})
	}
	slices.SortFunc(es, func(a, b entry) int {
		if a.dir != b.dir {
			return natural.DirsFirst(a.dir)
		}
		if c := natural.Compare(a.name, b.name); c != 0 {
			return c
		}
		return strings.Compare(a.name, b.name) // differ only in case: one fixed order
	})
	if filepath.Dir(dir) != dir {
		es = append([]entry{{name: "..", dir: true, parent: true}}, es...)
	}
	return es, nil
}

// gitIgnored asks git which entries of dir are ignored. Outside a repository
// (or without git) nothing is; a real failure (a timeout, say) is returned as
// a warning so the menu does not silently pretend nothing is ignored.
func gitIgnored(dir string, es []entry) (map[string]bool, string) {
	var in bytes.Buffer
	for _, e := range es {
		if e.hidden || e.parent {
			continue // hidden anyway; .. is not a path to check
		}
		in.WriteString(e.name)
		if e.dir {
			in.WriteByte('/') // so patterns like build/ match
		}
		in.WriteByte(0)
	}
	if in.Len() == 0 {
		return nil, ""
	}
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, "git", "-C", dir, "check-ignore", "-z", "--stdin")
	cmd.Stdin = &in
	out, err := cmd.Output()
	if err != nil {
		var exit *exec.ExitError
		// 1: nothing ignored; 128: not a repository. Both are normal.
		if errors.As(err, &exit) && (exit.ExitCode() == 1 || exit.ExitCode() == 128) {
			return nil, ""
		}
		return nil, "git check-ignore: " + err.Error()
	}
	ignored := map[string]bool{}
	for _, p := range bytes.Split(out, []byte{0}) {
		if len(p) > 0 {
			ignored[strings.TrimSuffix(string(p), "/")] = true
		}
	}
	return ignored, ""
}

// refilter recomputes the visible entries, keeping the cursor on the same
// entry when it is still visible. Marks stay on entries that are still
// shown; the extend range is dropped, so the next shift-move starts a new one
// from the cursor.
func (m *Menu) refilter(showAll, hideIgnored bool, rows int) {
	sel := ""
	if e, ok := m.current(); ok {
		sel = e.name
	}
	terms := filterTerms(m.filter.Value())
	m.shown = m.shown[:0]
	for i, e := range m.entries {
		switch {
		case e.parent && len(terms) > 0:
			continue
		case hideIgnored && !e.parent && e.ignored:
			continue
		case !showAll && !e.parent && (e.hidden || !e.dir && !e.doc):
			continue
		}
		if hasTerms(e.name, terms) {
			m.shown = append(m.shown, i)
		}
	}
	// shown is in entries order, so a binary search per mark finds the ones
	// that fell out without building a set of every shown index: refilter
	// runs on each keystroke of the filter, over a listing that can be large.
	for j := range m.sel {
		if _, ok := slices.BinarySearch(m.shown, j); !ok {
			delete(m.sel, j)
		}
	}
	if len(m.sel) == 0 {
		m.sel = nil
	}
	m.ext = nil
	m.cursor, m.offset = 0, 0
	m.selectName(sel, rows)
	m.anchor = m.cursor
}

// filterTerms splits a filter into its words, lowercased. A name passes
// when it contains every one, ignoring case: see hasTerms. The file menu and
// the sidebar filter by this rule.
func filterTerms(q string) []string { return strings.Fields(strings.ToLower(q)) }

// hasTerms reports whether s contains every term, ignoring case.
func hasTerms(s string, terms []string) bool {
	if len(terms) == 0 {
		return true
	}
	s = strings.ToLower(s)
	for _, t := range terms {
		if !strings.Contains(s, t) {
			return false
		}
	}
	return true
}

func (m *Menu) current() (entry, bool) {
	if m.cursor < 0 || m.cursor >= len(m.shown) {
		return entry{}, false
	}
	return m.entries[m.shown[m.cursor]], true
}

// selectName puts the cursor on the visible entry called name, if any. An
// empty name skips the ../ entry.
func (m *Menu) selectName(name string, rows int) {
	for i, j := range m.shown {
		e := m.entries[j]
		if name == "" && !e.parent || name != "" && e.name == name {
			m.selectIdx(i, rows)
			return
		}
	}
	m.selectIdx(0, rows)
}

func (m *Menu) selectIdx(i, rows int) { m.list.selectIdx(i, len(m.shown), rows) }

func (m *Menu) scroll(n, rows int) { m.list.scroll(n, len(m.shown), rows) }

// markable reports whether the entry at entries index j can carry a mark:
// files only. Directories are entered, not opened, and .. never opens.
func (m *Menu) markable(j int) bool {
	e := m.entries[j]
	return !e.dir && !e.parent
}

// marked lists the entries indexes of the marked files in shown order.
func (m *Menu) marked() []int {
	var out []int
	for _, j := range m.shown {
		if m.sel[j] {
			out = append(out, j)
		}
	}
	return out
}

// clearSel drops every mark and the pending extend range.
func (m *Menu) clearSel() { m.sel, m.ext = nil, nil }

// clampAnchor keeps the anchor inside the listing.
func (m *Menu) clampAnchor() {
	if len(m.shown) == 0 {
		m.anchor = 0
		return
	}
	m.anchor = max(0, min(m.anchor, len(m.shown)-1))
}

// move puts the cursor on shown position i. Plain moves drop the marks and
// re-anchor the next extend there.
func (m *Menu) move(i, rows int) {
	m.clearSel()
	m.selectIdx(i, rows)
	m.anchor = m.cursor
}

// moveKeep puts the cursor on shown position i, leaving the marks alone.
// Moves with ctrl held go through here. The marks so far become fixed and
// the next extend starts at the new cursor, so ctrl then shift adds a second
// range instead of stretching the first one over the files ctrl skipped.
func (m *Menu) moveKeep(i, rows int) {
	m.ext = nil
	m.selectIdx(i, rows)
	m.anchor = m.cursor
}

// extend puts the cursor on shown position i and marks every file from the
// anchor to there. The previous extend range is replaced, so shrinking the
// range unmarks; plain marks outside it survive. Moves with shift held go
// through here.
func (m *Menu) extend(i, rows int) {
	m.clampAnchor()
	m.selectIdx(i, rows)
	lo, hi := m.anchor, m.cursor
	if lo > hi {
		lo, hi = hi, lo
	}
	for j := range m.ext {
		delete(m.sel, j)
	}
	m.ext = map[int]bool{}
	if m.sel == nil {
		m.sel = map[int]bool{}
	}
	for p := lo; p <= hi; p++ {
		if p < 0 || p >= len(m.shown) {
			continue
		}
		if j := m.shown[p]; m.markable(j) {
			m.sel[j] = true
			m.ext[j] = true
		}
	}
	if len(m.sel) == 0 {
		m.sel = nil
	}
}

// flip toggles the mark on the entry under the cursor and re-anchors the
// next extend there. Directories and .. cannot be marked: the cursor moves
// but nothing is marked.
func (m *Menu) flip() {
	m.clampAnchor()
	if m.cursor < 0 || m.cursor >= len(m.shown) {
		return
	}
	j := m.shown[m.cursor]
	if !m.markable(j) {
		m.anchor = m.cursor
		m.ext = map[int]bool{}
		return
	}
	if m.sel == nil {
		m.sel = map[int]bool{}
	}
	if m.sel[j] {
		delete(m.sel, j)
		if len(m.sel) == 0 {
			m.sel = nil
		}
	} else {
		m.sel[j] = true
	}
	if m.ext != nil {
		delete(m.ext, j)
	}
	m.anchor = m.cursor
}

// markAll marks every shown file; with any marked it unmarks them all.
func (m *Menu) markAll() {
	if len(m.sel) > 0 {
		m.clearSel()
		m.anchor = m.cursor
		return
	}
	for _, j := range m.shown {
		if m.markable(j) {
			if m.sel == nil {
				m.sel = map[int]bool{}
			}
			m.sel[j] = true
		}
	}
	m.ext = map[int]bool{}
	m.anchor = m.cursor
}

// menuActivate is l / enter: go into a directory or open files. With marks,
// every marked file opens along with the file under the cursor when it is not
// already marked; O opens only the file under the cursor, since one pane can
// show one file. Splits all open beside the pane that was focused when the
// menu action started, so they form a row/column instead of a chain. Opening
// nothing keeps the menu open with the error in the footer.
func (a *App) menuActivate(mode openMode) tea.Cmd {
	m := a.menu
	e, ok := m.current()
	switch {
	case !ok:
		return nil
	case e.parent:
		a.menuUp()
	case e.dir:
		if len(m.sel) > 0 {
			m.err = "directories open one at a time: unmark to enter"
			return nil
		}
		a.menuLoad(filepath.Join(m.dir, e.name), "")
	default:
		cur := m.shown[m.cursor]
		var targets []int
		if mode == openReplace {
			if m.markable(cur) {
				targets = append(targets, cur)
			}
		} else {
			targets = m.marked()
			if m.markable(cur) && !m.sel[cur] {
				targets = append(targets, cur)
			}
		}
		if len(targets) == 0 {
			return nil
		}
		var base *Node
		if mode >= openVSplit && a.pane != nil {
			base = a.tab().focus
		}
		opened, failed := 0, 0
		lastErr := ""
		for _, j := range targets {
			if base != nil && a.tab() != nil && a.tab().has(base) {
				a.focusLeaf(base)
			}
			if a.openAt(filepath.Join(m.dir, m.entries[j].name), mode) {
				opened++
				continue
			}
			failed++
			lastErr = a.msg
			a.msg = ""
		}
		switch {
		case opened == 0:
			m.err = lastErr
			if m.err == "" {
				m.err = "nothing opened"
			}
		default:
			a.menu = nil
			a.focus = focusDoc
			if failed > 0 {
				a.msg = fmt.Sprintf("opened %d of %d: %s", opened, opened+failed, lastErr)
			}
		}
	}
	return nil
}

// menuUp is h: the parent directory, with the cursor on where we came from.
func (a *App) menuUp() {
	dir := a.menu.dir
	if parent := filepath.Dir(dir); parent != dir {
		a.menuLoad(parent, filepath.Base(dir))
	}
}

func (a *App) menuKey(msg tea.KeyPressMsg) tea.Cmd {
	m, k := a.menu, msg.String()
	if m.create != nil {
		var none string
		if cmd, ok := a.dispatch(&none, k, 0, ctxNewFile); ok {
			return cmd
		}
		return m.updateNewFile(msg)
	}
	if m.filtering {
		var none string
		if cmd, ok := a.dispatch(&none, k, 0, ctxFilter); ok {
			return cmd
		}
		var cmd tea.Cmd
		before := m.filter.Value()
		m.filter, cmd = m.filter.Update(msg)
		if m.filter.Value() != before {
			m.refilter(a.menuAll, a.menuHideIgnored, a.menuRows())
		}
		return cmd
	}
	if a.countDigit(k, m.pending) {
		return nil
	}
	count := a.count
	a.count = 0
	cmd, _ := a.dispatch(&m.pending, k, count, ctxMenu)
	if m.pending != "" {
		a.count = count // keep the count for the rest of the sequence
	}
	return cmd
}

func (m *Menu) stopFilter() {
	m.filtering = false
	m.filter.Blur()
}

func (m *Menu) setFilter(s string, showAll, hideIgnored bool, rows int) {
	m.filter.SetValue(s)
	m.refilter(showAll, hideIgnored, rows)
}

func (a *App) menuHome() {
	if home, err := os.UserHomeDir(); err == nil {
		a.menuLoad(home, "")
	}
}

// menuRect is where the pop-up sits on screen.
func (a *App) menuRect() (x, y, w, h int) {
	return a.centered(min(max(a.width*3/5, 48), 96), max(a.height*2/3, 12))
}

// menuRows is how many entries the pop-up shows.
func (a *App) menuRows() int {
	_, _, _, h := a.menuRect()
	return popupRows(h)
}

// menuView draws the pop-up: a titled box of entries with a footer showing
// the filter or key hints.
func (a *App) menuView() []string {
	m, th := a.menu, a.theme
	_, _, w, h := a.menuRect()
	inner := max(w-2, 1)
	rows := a.menuRows()

	title := sanitizeLine(tildePath(m.dir))
	if over := cellWidth(title) - (inner - 4); over > 0 {
		title = ansi.TruncateLeft(title, over+1, "…")
	}
	lines := make([]string, 0, rows)

	open := map[string]bool{}
	for _, p := range a.allPanes() {
		open[p.doc.Path] = true
	}
	// With nothing but ../ listed, the row after it explains why.
	empty := len(m.shown) == 0 || len(m.shown) == 1 && m.entries[m.shown[0]].parent
	for r := range rows {
		i := m.offset + r
		line := ""
		switch {
		case i < len(m.shown):
			j := m.shown[i]
			line = a.menuEntry(m.entries[j], i == m.cursor, m.sel[j], open[filepath.Join(m.dir, m.entries[j].name)], inner)
		case i == len(m.shown) && empty && m.err != "":
			line = th.menuErr.Render(" " + sanitizeLine(m.err))
		case i == len(m.shown) && empty && m.filter.Value() != "":
			create := a.hint(ctxMenu, "new_file")
			if m.filtering {
				create = a.hint(ctxFilter, "new_file")
			}
			line = th.dim.Render(" (no names match · " + create + " creates it)")
		case i == len(m.shown) && empty:
			line = th.dim.Render(" (nothing here · " + a.hint(ctxMenu, "new_file") + " makes a file · " + a.hint(ctxMenu, "toggle_all") + " shows hidden and other files)")
		}
		lines = append(lines, line)
	}

	right := th.dim.Render(" " + m.count(m.cursor) + " ")
	var left string
	if m.create != nil {
		left, right = a.newFileFooter(inner)
	} else if m.filtering || m.filter.Value() != "" {
		left = th.barPrompt.Render(" / ") + m.filter.View()
	} else if m.err != "" && !empty {
		left = th.menuErr.Render(" " + sanitizeLine(m.err))
	} else {
		all := "all"
		if a.menuAll {
			all = "md only"
		}
		ignored := "ignored"
		if a.menuHideIgnored {
			ignored = "tracked"
		}
		dim := "dim off"
		if a.menuDimIgnored {
			dim = "dim on"
		}
		h := func(name string) string { return a.hint(ctxMenu, name) }
		left = th.dim.Render(" " + h("toggle") + " mark · " + h("filter") + " filter · " + h("new_file") + " new file · " + h("toggle_all") + " " + all + " · " + h("toggle_ignored") + " " + ignored + " · " + h("toggle_dim") + " " + dim + " · " + h("parent") + " up · " +
			h("open_here") + " here · " + h("open_vsplit") + "/" + h("open_hsplit") + " split · " + h("close") + " close")
	}
	return drawBox(th, " "+title+" ", lines, left, right, w, h)
}

// count is the footer's position: entry i+1 of how many are shown, with the
// number of marked files after it.
func (m *Menu) count(i int) string {
	n := strconv.Itoa(len(m.shown))
	marks := ""
	if len(m.sel) > 0 {
		marks = " +" + strconv.Itoa(len(m.sel))
	}
	if len(m.shown) == 0 {
		return n + marks
	}
	return strconv.Itoa(i+1) + "/" + n + marks
}

// filterWidth is the room the filter input has in the footer, beside the
// widest count it can show.
func (a *App) filterWidth() int {
	_, _, w, _ := a.menuRect()
	widest := " " + a.menu.count(len(a.menu.shown)-1) + " "
	return max(w-2-cellWidth(widest)-4, 1)
}

// menuEntry draws one row. Marked files get a full-width highlight, like a
// file manager's selection; the cursor row is drawn in the stronger cursor
// colour, underlined when the file under it is also marked, so a ctrl move
// shows the cursor leaving the marks behind.
func (a *App) menuEntry(e entry, cursor, marked, open bool, width int) string {
	th := a.theme
	glyph := "  "
	if open {
		glyph = "• "
	}
	name := sanitizeLine(e.name)
	if e.dir {
		name += "/"
	}
	if cursor || marked {
		style := th.menuMark
		switch {
		case cursor && marked:
			style = th.menuMarkCursor
		case cursor:
			style = th.tocCursor
		}
		text := ansi.Truncate(" "+glyph+name, width, "…")
		return style.Render(text + strings.Repeat(" ", max(width-cellWidth(text), 0)))
	}
	style := th.menuFile
	switch {
	case e.hidden || !e.dir && !e.doc:
		style = th.dim
	case e.ignored && a.menuDimIgnored:
		style = th.dim
	case e.dir:
		style = th.menuDir
	}
	return th.menuOpen.Render(" "+glyph) + style.Render(ansi.Truncate(name, max(width-3, 1), "…"))
}

// menuMouse handles the mouse while the menu is open: the wheel scrolls it,
// a click on an entry opens it and a click outside closes the menu. Shift
// click extends the marks to the clicked entry, ctrl click flips the entry;
// both leave the menu open.
func (a *App) menuMouse(msg tea.MouseMsg) tea.Cmd {
	x, y, w, h := a.menuRect()
	step, outside := popupMouse(msg, x, y, w, h)
	a.menu.scroll(step, a.menuRows())
	if outside {
		a.menu = nil
		return nil
	}
	m := msg.Mouse()
	if _, click := msg.(tea.MouseClickMsg); !click || m.Button != tea.MouseLeft {
		return nil
	}
	if a.menu.create != nil { // a click in the menu gives up on the name
		a.menu.create = nil
		return nil
	}
	row := m.Y - y - 1
	if i := a.menu.offset + row; row >= 0 && row < a.menuRows() && i < len(a.menu.shown) {
		switch {
		case m.Mod.Contains(tea.ModShift):
			a.menu.extend(i, a.menuRows())
		case m.Mod.Contains(tea.ModCtrl):
			a.menu.moveKeep(i, a.menuRows())
			a.menu.flip()
		default:
			a.menu.move(i, a.menuRows())
			return a.menuActivate(openNewTab)
		}
	}
	return nil
}
