// Package ui is the joe-md terminal interface.
package ui

import (
	"cmp"
	"context"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"github.com/joe-salamy/joe-md/internal/config"
	"github.com/joe-salamy/joe-md/internal/doc"
	"github.com/joe-salamy/joe-md/internal/editor"
	"github.com/joe-salamy/joe-md/internal/search"

	"charm.land/bubbles/v2/textinput"
	tea "charm.land/bubbletea/v2"
	"github.com/charmbracelet/x/ansi"
)

type Options struct {
	Style       string // glamour style name, JSON path, or "auto"
	Dark        bool   // terminal has a dark background
	MaxWrap     int    // maximum word-wrap width
	NoTOC       bool   // start with the sidebar hidden
	NoBar       bool   // start with the search bar hidden
	NoTabs      bool   // start with the tab bar hidden
	MenuDir     string // start with the file menu open here
	HideIgnored bool   // start with git-ignored files hidden
	DimIgnored  bool   // gray out git-ignored file names in the menu

	Keymap  *Keymap      // nil for the default keys
	Colors  config.Theme // colour changes; empty ones keep the defaults
	Scope   search.Scope // scope ? starts in
	Mode    search.Mode  // literal and case of searches
	Exclude []string     // paths dir/repo/open searches skip
}

type focus int

const (
	focusDoc focus = iota
	focusTOC
	focusResults
)

const wheelStep = 3

// resizeSettle is how long a resize or a border drag may keep changing the
// screen before the panes are rendered again: a window drag sends a size or a
// motion message many times a second, and rendering a large document at each
// intermediate size costs more than the drag can show.
const resizeSettle = 60 * time.Millisecond

type App struct {
	opts      Options
	theme     theme
	renderer  *doc.Renderer
	showTOC   bool
	tocW      int // cached sidebar width, recomputed on layout
	tocWOK    bool
	autoStyle bool // style was "auto": follow the terminal background

	// Tabs and panes; see tabs.go and split.go. pane is the current tab's
	// focused pane and toc its sidebar state; both are nil only while the
	// start-up menu is open with nothing else to show.
	tabs      []*Tab
	cur       int
	pane      *Pane
	toc       *TOC
	tocFilter tocFilter // the sidebar's heading filter; see toc.go
	showTabs  bool
	drag      *border   // pane border being dragged with the mouse
	closed    []*closed // closed tabs and panes, newest last; see closed.go

	menu            *Menu // the pop-up file menu, nil when closed; see menu.go
	menuAll         bool  // the menu lists hidden and non-markdown files too
	menuHideIgnored bool  // the menu hides files ignored by git
	menuDimIgnored  bool  // the menu grays out files ignored by git

	focus  focus
	width  int
	height int

	keymap  *Keymap
	count   int    // pending numeric prefix, 0 if none
	pending string // the keys so far of a sequence ("g", "]", ...)
	window  bool   // ctrl+w was pressed: the next key is a window command
	msg     string // one-shot status message
	help    *Help  // the help overlay, nil when closed; see help.go

	helpCache    []string // the help's text, laid out for helpCacheKey
	helpCacheKey helpCacheKey

	layoutGen int // id of the latest deferred layout; older timers do nothing

	// Search bar and results; see search.go.
	input       textinput.Model
	typing      bool         // the search bar has the keyboard
	showBar     bool         // keep the search bar visible when not typing
	scope       search.Scope // scope of the search being typed
	crossScope  search.Scope // scope ? starts in: the last cross-file scope used
	mode        search.Mode  // literal and case for the next search
	exclude     []string     // paths dir/repo/open searches skip (search.exclude)
	history     []string
	histIdx     int    // position while recalling history; len(history) when not
	draft       string // what was typed before recalling history
	searching   string // query of the running interactive search, or ""
	seq         int    // id of the latest search; older results are dropped
	cancel      context.CancelFunc
	results     *Results
	showResults bool
}

// New opens one tab per document, skipping any file given twice. With none,
// or with opts.MenuDir set, it starts with the file menu open.
func New(docs []*doc.Doc, opts Options) *App {
	if opts.MaxWrap <= 0 {
		opts.MaxWrap = 120 // the settings default; zero would mean "no wrap"
	}
	autoStyle := opts.Style == "auto"
	if autoStyle {
		opts.Style = "dark"
		if !opts.Dark {
			opts.Style = "light"
		}
	}
	a := &App{
		opts:            opts,
		autoStyle:       autoStyle,
		theme:           newTheme(opts.Dark, opts.Style, opts.Colors),
		renderer:        doc.NewRenderer(opts.Style),
		keymap:          opts.Keymap,
		showTOC:         !opts.NoTOC,
		showTabs:        !opts.NoTabs,
		input:           newInput(opts.Dark, ""), // setPlaceholder fills it in
		tocFilter:       tocFilter{input: newInput(opts.Dark, "filter headings")},
		showBar:         !opts.NoBar,
		crossScope:      opts.Scope,
		mode:            opts.Mode,
		exclude:         opts.Exclude,
		menuHideIgnored: opts.HideIgnored,
		menuDimIgnored:  opts.DimIgnored,
	}
	if a.keymap == nil {
		a.keymap = DefaultKeymap()
	}
	a.setPlaceholder()
	for _, d := range docs {
		if a.tabOf(d.Path) < 0 {
			a.tabs = append(a.tabs, newTab(NewPane(d)))
		}
	}
	a.activate(0)
	if opts.MenuDir != "" || len(docs) == 0 {
		dir := cmp.Or(opts.MenuDir, ".")
		if abs, err := filepath.Abs(dir); err == nil {
			dir = abs
		}
		a.openMenu(dir, "")
	}
	return a
}

func (a *App) Init() tea.Cmd {
	// Ask the terminal in the background; a terminal that does not answer
	// OSC 11 simply keeps the dark default instead of delaying start-up.
	return func() tea.Msg { return tea.RequestBackgroundColor() }
}

// setBackground follows the terminal background: an auto style switches the
// glamour style too, and every pane renders again; a fixed style only changes
// the UI defaults that suit the background.
func (a *App) setBackground(dark bool) {
	if dark == a.opts.Dark {
		return
	}
	a.opts.Dark = dark
	style := a.opts.Style
	if a.autoStyle {
		style = "dark"
		if !dark {
			style = "light"
		}
		a.opts.Style = style
		a.renderer = doc.NewRenderer(style)
	}
	a.theme = newTheme(dark, style, a.opts.Colors)
	a.input.SetStyles(textinput.DefaultStyles(dark))
	a.tocFilter.input.SetStyles(textinput.DefaultStyles(dark))
	if a.menu != nil {
		a.menu.filter.SetStyles(textinput.DefaultStyles(dark))
	}
	if a.help != nil {
		a.help.search.SetStyles(textinput.DefaultStyles(dark))
	}
	a.helpCache = nil
	if a.autoStyle {
		for _, p := range a.allPanes() {
			p.view = nil
		}
	}
	a.layout()
}

// bodyHeight is the height of the document and sidebar: the screen minus the
// tab bar, status line, search bar and results panel.
func (a *App) bodyHeight() int {
	return max(a.height-1-a.tabBarHeight()-a.barHeight()-a.panelHeight(), 1)
}

// tocWidth is the sidebar width. It fits the widest of the tab's documents,
// so moving between panes does not shift them.
func (a *App) tocWidth() int {
	if !a.showTOC || a.pane == nil {
		return 0
	}
	if a.tocWOK {
		return a.tocW
	}
	w := 0
	for _, l := range a.tab().leaves() {
		w = max(w, l.pane.toc.Width(l.pane.doc, a.width))
	}
	// A narrow terminal: the sidebar has a minimum width, but the pane and its
	// separator come first, so the frame never grows wider than the screen.
	w = min(w, max(a.width-2, 0))
	a.tocW, a.tocWOK = w, true
	return w
}

// bodyX is the screen column where the panes start, right of the sidebar.
func (a *App) bodyX() int {
	if a.showTOC && a.pane != nil {
		return a.tocWidth() + 1 // +1 for the separator column
	}
	return 0
}

// layout sizes and re-renders the current tab's panes after a resize, a
// split or a sidebar toggle.
func (a *App) layout() {
	if !a.place() {
		return
	}
	for _, l := range a.tab().leaves() {
		if err := l.pane.Layout(a.renderer, l.pane.width, l.pane.height, a.opts.MaxWrap); err != nil {
			a.msg = "render error: " + err.Error()
		}
	}
}

// place gives the current tab's panes their boxes on screen without rendering
// their documents: a resize or a border drag moves them on every event, and
// rendering at each intermediate size would cost far more than it shows (see
// deferLayout). Sizing the panes keeps their last rendering filling exactly
// the cells View stitches together.
func (a *App) place() bool {
	a.tocWOK = false
	if a.pane == nil || a.width == 0 {
		return false
	}
	t := a.tab()
	x := a.bodyX()
	t.root.place(x, 0, max(a.width-x, 1), a.bodyHeight())
	status := 0
	if t.multi() {
		status = 1 // each pane's own status row
	}
	for _, l := range t.leaves() {
		l.pane.box(l.w, max(l.h-status, 1))
	}
	return true
}

// endDrag ends a border drag, rendering the panes at the width it ended on:
// while it runs, place moves them but does not re-render.
func (a *App) endDrag() {
	if a.drag == nil {
		return
	}
	a.drag = nil
	a.layoutGen++ // the drag's timer has nothing left to do
	a.layout()
}

// relayoutMsg asks for a layout once the resizes or the drag that deferred it
// have settled. gen drops the timers that a later event superseded.
type relayoutMsg struct{ gen int }

// deferLayout schedules a layout once the events that need one stop coming,
// and returns at once: the panes keep their last rendering in the meantime,
// fitted into their new boxes by place.
func (a *App) deferLayout() tea.Cmd {
	a.layoutGen++
	gen := a.layoutGen
	return tea.Tick(resizeSettle, func(time.Time) tea.Msg { return relayoutMsg{gen} })
}

// syncTOC points the sidebar cursor at the section being read, unless the
// user is driving the sidebar.
func (a *App) syncTOC() {
	if a.pane == nil {
		return
	}
	if a.focus != focusDoc {
		// The sidebar has the keyboard: only keep its cursor and scroll
		// position inside the headings, which a reload can shorten.
		a.toc.clamp(len(a.pane.doc.Headings), max(a.bodyHeight()-tocHeader, 1))
		return
	}
	a.toc.Select(a.pane.doc, a.pane.CurrentHeading(), a.bodyHeight())
}

func (a *App) Update(msg tea.Msg) (tea.Model, tea.Cmd) {
	snap := a.scrollSnapshot()
	cmd := a.update(msg)
	a.scrollBind(snap)
	a.keepTOCFilter()
	a.fitInputs()
	// The sidebar follows the document, except that the wheel may scroll it
	// away from the current heading; wheel syncs it when it scrolls a pane.
	if _, ok := msg.(tea.MouseWheelMsg); !ok {
		a.syncTOC()
	}
	return a, cmd
}

// fitInputs sizes what View draws to the state Update left: the search and
// filter inputs to their room, and the help's scroll to its text, which a
// resize may have shortened. View itself changes nothing.
func (a *App) fitInputs() {
	a.input.SetWidth(a.inputWidth())
	a.tocFilter.input.SetWidth(max(a.tocWidth()-4, 1))
	if a.menu != nil {
		a.menu.filter.SetWidth(a.filterWidth())
		if a.menu.create != nil {
			a.menu.create.input.SetWidth(a.newFileWidth())
		}
	}
	if a.help != nil {
		a.help.search.SetWidth(a.helpSearchWidth())
		a.help.scroll(0, len(a.helpLines()), a.helpRows())
	}
}

// resized records a new screen size. The panes move at once but are rendered
// only once the size settles: a window drag would otherwise re-render the
// whole document at every intermediate width.
func (a *App) resized(width, height int) tea.Cmd {
	// With nothing rendered yet — start-up, or a pane whose document was just
	// replaced — moving the boxes would show an empty frame: render at once.
	empty := a.width == 0 || a.pane == nil || a.pane.view == nil
	a.width, a.height = width, height
	a.place()
	if a.menu != nil {
		a.menu.offset = 0 // re-scroll the cursor into the new size
		a.menu.selectIdx(a.menu.cursor, a.menuRows())
	}
	if empty {
		a.layout()
		return nil
	}
	return a.deferLayout()
}

func (a *App) update(msg tea.Msg) tea.Cmd {
	switch msg := msg.(type) {
	case tea.BackgroundColorMsg:
		a.setBackground(msg.IsDark())
	case tea.WindowSizeMsg:
		return a.resized(msg.Width, msg.Height)
	case relayoutMsg:
		if msg.gen == a.layoutGen {
			a.layout()
		}
	case tea.KeyPressMsg:
		if a.menu != nil {
			a.msg = ""
			return a.menuKey(msg)
		}
		return a.key(msg)
	case tea.MouseWheelMsg:
		a.msg = ""
		switch {
		case a.menu != nil:
			return a.menuMouse(msg)
		case a.help != nil:
			a.helpMouse(msg)
		default:
			a.wheel(msg.Mouse())
		}
	case tea.MouseClickMsg:
		a.msg = ""
		a.endDrag() // in case the release was lost
		switch {
		case a.menu != nil:
			return a.menuMouse(msg)
		case a.help != nil:
			a.helpMouse(msg)
			return nil
		}
		return a.click(msg.Mouse())
	case tea.MouseMotionMsg:
		if a.drag != nil {
			m := msg.Mouse()
			a.drag.drag(m.X, m.Y-a.tabBarHeight())
			a.place()
			return a.deferLayout() // endDrag renders at the width it ends on
		}
	case tea.MouseReleaseMsg:
		a.endDrag()
	case editDoneMsg:
		return a.editDone(msg)
	case searchDoneMsg:
		return a.searchDone(msg)
	case indexedMsg:
		return a.matchesIndexed(msg)
	default:
		if a.help != nil && a.help.typing {
			var cmd tea.Cmd
			a.help.search, cmd = a.help.search.Update(msg)
			return cmd
		}
		if a.menu != nil && a.menu.create != nil {
			return a.menu.updateNewFile(msg)
		}
		if a.menu != nil && a.menu.filtering {
			var cmd tea.Cmd
			a.menu.filter, cmd = a.menu.filter.Update(msg)
			return cmd
		}
		if a.tocFilter.on {
			var cmd tea.Cmd
			a.tocFilter.input, cmd = a.tocFilter.input.Update(msg)
			return cmd
		}
		if a.typing { // cursor blink and friends
			var cmd tea.Cmd
			a.input, cmd = a.input.Update(msg)
			return cmd
		}
	}
	return nil
}

func (a *App) key(msg tea.KeyPressMsg) tea.Cmd {
	k := msg.String()
	a.msg = ""
	if a.typing {
		return a.inputKey(msg)
	}
	if a.tocFilter.on {
		return a.tocFilterKey(msg)
	}
	if a.help != nil {
		return a.helpKey(msg)
	}
	if a.countDigit(k, a.pending) {
		return nil
	}
	count := a.count
	a.count = 0

	var ctxs []keyCtx
	switch {
	case a.window:
		ctxs = []keyCtx{ctxWindow}
	case a.focus == focusTOC:
		ctxs = []keyCtx{ctxTOC, ctxNormal}
	case a.focus == focusResults:
		ctxs = []keyCtx{ctxResults, ctxNormal}
	default:
		ctxs = []keyCtx{ctxNormal}
	}
	win := a.window
	cmd, _ := a.dispatch(&a.pending, k, count, ctxs...)
	if a.pending != "" {
		a.count = count // keep the count for the rest of the sequence
	} else if win {
		a.window = false
	}
	return cmd
}

// countDigit adds k to the pending count if it is a count digit: any digit
// before a command, or between ctrl+w and its key, but not a leading 0.
func (a *App) countDigit(k, pending string) bool {
	if len(k) != 1 || k[0] < '0' || k[0] > '9' || pending != "" || a.count == 0 && k == "0" {
		return false
	}
	a.count = min(a.count*10+int(k[0]-'0'), 1_000_000)
	return true
}

// moveFocus is ctrl+w h/j/k/l. Past the edge panes, h reaches the sidebar
// and j the results panel.
func (a *App) moveFocus(dir string) {
	switch a.focus {
	case focusTOC:
		if dir == "l" {
			a.focus = focusDoc
		}
		return
	case focusResults:
		if dir == "k" {
			a.focus = focusDoc
		}
		return
	}
	if n := a.tab().neighbor(dir); n != nil {
		a.focusLeaf(n)
		return
	}
	switch {
	case dir == "h" && a.showTOC:
		a.focus = focusTOC
	case dir == "j" && a.showResults:
		a.focus = focusResults
	}
}

// tocSelect moves the sidebar cursor and scrolls the document along with it,
// so browsing the table of contents previews each section.
func (a *App) tocSelect(i int) {
	a.toc.Select(a.pane.doc, i, a.bodyHeight())
	a.pane.GotoHeading(a.toc.cursor)
}

// cycleFocus moves focus d steps through the visible parts: the sidebar,
// each pane in order, then the results panel.
func (a *App) cycleFocus(d int) {
	type stop struct {
		f focus
		n *Node
	}
	var order []stop
	cur := 0
	add := func(f focus, show bool) {
		if show {
			if a.focus == f {
				cur = len(order)
			}
			order = append(order, stop{f, a.tab().focus})
		}
	}
	add(focusTOC, a.showTOC)
	for _, l := range a.tab().leaves() {
		if a.focus == focusDoc && l == a.tab().focus {
			cur = len(order)
		}
		order = append(order, stop{focusDoc, l})
	}
	add(focusResults, a.showResults)
	s := order[((cur+d)%len(order)+len(order))%len(order)]
	a.focus = s.f
	if s.n != a.tab().focus {
		a.focusLeaf(s.n)
	}
}

// editDoneMsg arrives when micro exits.
type editDoneMsg struct {
	session *editor.Session
	warn    string // plugin install problem, reported once micro exits
	err     error
}

// edit suspends the viewer and opens micro with its cursor on the line at the
// top of the pane.
func (a *App) edit() tea.Cmd { return a.editAt(a.pane.TopSource() + 1) }

// editAt suspends the viewer and opens micro on the focused pane's file with
// its cursor on 1-based line.
func (a *App) editAt(line int) tea.Cmd {
	cmd, s, err := editor.Command(a.pane.doc.Path, line)
	if cmd == nil {
		a.msg = "edit: " + err.Error()
		return nil
	}
	warn := ""
	if err != nil {
		warn = "micro plugin not installed (" + err.Error() + "), line not tracked"
	}
	return tea.ExecProcess(cmd, func(err error) tea.Msg { return editDoneMsg{s, warn, err} })
}

// editDone reloads the file and puts micro's final cursor line at the top of
// the pane: the same line that went into micro comes back out. If the cursor
// never moved, the view stays exactly where it was.
func (a *App) editDone(m editDoneMsg) tea.Cmd {
	line := m.session.Result()
	changed, cmd := a.reload()
	if line != m.session.Line {
		a.pane.GotoLine(line)
	}
	switch {
	case m.err != nil:
		a.msg = "micro: " + m.err.Error()
	case m.warn != "":
		a.msg = m.warn
	case changed:
		a.msg = "reloaded after edit"
	}
	return cmd
}

// reload re-reads the focused pane's file from disk, in every pane showing
// it, and reports whether it changed. The command re-runs the searches of
// the panes that changed. Errors go to the status line.
func (a *App) reload() (bool, tea.Cmd) {
	path := a.pane.doc.Path
	changed := false
	var cmds []tea.Cmd
	for _, p := range a.allPanes() {
		if p.doc.Path != path {
			continue
		}
		c, err := p.Reload(a.renderer, a.opts.MaxWrap)
		if err != nil {
			a.msg = "reload failed: " + err.Error()
		}
		if c {
			changed = true
			cmds = append(cmds, a.refreshSearch(p))
		}
	}
	if changed {
		a.layout()
	}
	return changed, tea.Batch(cmds...)
}

// gotoSourceLine jumps to 1-based source line n, like vim's :n.
func (a *App) gotoSourceLine(n int) {
	a.pane.GotoLine(n)
	a.msg = "line " + strconv.Itoa(n)
}

func (a *App) inTOC(m tea.Mouse) bool {
	return a.showTOC && m.X < a.tocWidth() && m.Y < a.bodyHeight()
}

// inPanel reports whether m is over the results panel, and on which row.
func (a *App) inPanel(m tea.Mouse) (row int, ok bool) {
	row = m.Y - a.bodyHeight()
	return row, a.panelHeight() > 0 && row >= 0 && row < a.panelHeight()
}

func (a *App) wheel(m tea.Mouse) {
	if m.Y < a.tabBarHeight() {
		if m.Button == tea.MouseWheelUp {
			a.stepTab(-1)
		} else if m.Button == tea.MouseWheelDown {
			a.stepTab(1)
		}
		a.syncTOC()
		return
	}
	m.Y -= a.tabBarHeight() // from here on, rows count from the top of the body
	step := wheelStep
	if m.Button == tea.MouseWheelUp {
		step = -step
	} else if m.Button != tea.MouseWheelDown {
		return
	}
	if _, ok := a.inPanel(m); ok {
		a.results.Scroll(step, a.resultRows())
		return
	}
	if a.inTOC(m) {
		if f := a.activeTOCFilter(); f != nil {
			f.view.scroll(step, len(f.shown), a.tocRows())
		} else {
			a.toc.Scroll(a.pane.doc, step, a.bodyHeight())
		}
		return
	}
	if a.pane == nil {
		return
	}
	// The wheel scrolls the pane under the mouse, focused or not.
	if l := a.tab().leafAt(m.X, m.Y); l != nil {
		l.pane.ScrollBy(step)
	}
	a.syncTOC()
}

func (a *App) click(m tea.Mouse) tea.Cmd {
	if m.Y < a.tabBarHeight() {
		// Left click switches tabs, middle click closes them, like browsers.
		if i := a.tabAt(m.X); i >= 0 {
			switch m.Button {
			case tea.MouseLeft:
				a.activate(i)
			case tea.MouseMiddle:
				a.activate(i)
				a.closeTab()
			}
		}
		return nil
	}
	if m.Button != tea.MouseLeft {
		return nil
	}
	m.Y -= a.tabBarHeight() // from here on, rows count from the top of the body
	if row, ok := a.inPanel(m); ok {
		if i := a.results.At(row); i >= 0 {
			a.results.Select(i, a.resultRows())
			return a.openResult(openNewTab)
		}
		return nil
	}
	if a.barHeight() > 0 && m.Y == a.bodyHeight()+a.panelHeight() {
		if !a.typing {
			return a.startSearch(search.File)
		}
		return nil
	}
	if !a.inTOC(m) {
		if m.Y >= a.bodyHeight() || a.pane == nil {
			return nil
		}
		t := a.tab()
		a.drag = t.root.borderAt(m.X, m.Y)
		if l := t.leafAt(m.X, m.Y); l != nil {
			a.focus = focusDoc
			if l != t.focus {
				a.focusLeaf(l)
			}
		}
		return nil
	}
	if i := a.toc.HeadingAt(a.pane.doc, a.activeTOCFilter(), m.Y); i >= 0 {
		if a.tocFilter.on {
			a.tocFilterSelect(i)
		} else {
			a.tocSelect(i)
		}
	}
	return nil
}

func (a *App) View() tea.View {
	v := tea.NewView("")
	v.AltScreen = true
	v.MouseMode = tea.MouseModeCellMotion
	v.WindowTitle = "joe-md"
	if a.pane != nil {
		v.WindowTitle += ": " + a.pane.doc.Name
	}
	if a.width == 0 || a.height == 0 {
		return v
	}

	var screen []string
	if a.tabBarHeight() > 0 {
		screen = append(screen, a.tabBar())
	}
	body := make([]string, a.bodyHeight())
	if a.pane != nil {
		body = a.renderNode(a.tab(), a.tab().root)
	} else if a.menu == nil {
		a.emptyScreen(body)
	}
	if a.showTOC && a.pane != nil {
		tw := a.tocWidth()
		side := a.toc.Render(a.pane.doc, a.activeTOCFilter(), a.pane.CurrentHeading(), a.focus == focusTOC, tw, len(body), a.theme)
		sep := a.theme.separator.Render("│")
		for y := range body {
			body[y] = side[y] + "\x1b[0m" + sep + body[y]
		}
	}

	screen = append(screen, body...)
	if h := a.panelHeight(); h > 0 {
		screen = append(screen, a.results.Render(a.width, h, a.focus == focusResults, a.theme)...)
	}
	if a.barHeight() > 0 {
		screen = append(screen, a.barView())
	}
	screen = append(screen, a.statusLine())
	// A terminal shorter than the bars still gets exactly its rows: the
	// status line stays, and the rows just above it — the search bar, the
	// results panel, then the body — give way.
	if over := len(screen) - a.height; over > 0 {
		screen = append(screen[:max(len(screen)-1-over, 0)], screen[len(screen)-1])
	}
	if a.menu != nil {
		x, y, _, _ := a.menuRect()
		overlay(screen, a.menuView(), x, y, a.width)
	}
	if a.help != nil {
		x, y, _, _ := a.helpRect()
		overlay(screen, a.helpView(), x, y, a.width)
	}
	v.SetContent(strings.Join(screen, "\n"))
	return v
}

// emptyScreen fills body, the screen with no file open, with a title and the
// keys that get somewhere, centred.
func (a *App) emptyScreen(body []string) {
	type row struct{ key, what string }
	var rows []row
	keyW, w := 0, 0
	add := func(name, what string) {
		if k := a.hint(ctxNormal, name); k != unbound {
			rows = append(rows, row{k, what})
			keyW = max(keyW, cellWidth(k))
		}
	}
	add("open_menu", "open a file")
	if len(a.closed) > 0 {
		add("reopen", "reopen the last closed tab")
	}
	add("help", "show the keys")
	add("quit", "quit")
	for _, r := range rows {
		w = max(w, keyW+2+cellWidth(r.what))
	}
	const title = "no file open"
	lines := []string{a.theme.tocLevel(0).Render(title), ""}
	for _, r := range rows {
		pad := strings.Repeat(" ", keyW-cellWidth(r.key)+2)
		lines = append(lines, a.theme.tocCurrent.Render(r.key)+pad+a.theme.dim.Render(r.what))
	}
	top := max((len(body)-len(lines))/2, 0)
	left := strings.Repeat(" ", max((a.width-w)/2, 0))
	titleLeft := strings.Repeat(" ", max((a.width-len(title))/2, 0))
	for i, l := range lines {
		if top+i >= len(body) {
			break
		}
		if i == 0 {
			l = titleLeft + l
		} else if l != "" {
			l = left + l
		}
		body[top+i] = fit(l, a.width)
	}
}

func (a *App) statusLine() string {
	th := a.theme
	mode := th.statusMode.Render(" DOC ")
	switch {
	case a.help != nil:
		mode = th.statusModeTOC.Render(" HELP ")
	case a.menu != nil:
		mode = th.statusModeTOC.Render(" MENU ")
	case a.typing:
		mode = th.statusModeSearch.Render(" SEARCH ")
	case a.focus == focusTOC:
		mode = th.statusModeTOC.Render(" TOC ")
	case a.focus == focusResults:
		mode = th.statusModeSearch.Render(" RESULTS ")
	}
	if a.pane == nil {
		return fit(mode+th.status.Render(" "+sanitizeLine(a.msg)+strings.Repeat(" ", a.width)), a.width)
	}
	left := mode + th.status.Render(" "+sanitizeLine(a.pane.doc.Name)+" ")
	if len(a.tabs) > 1 && a.tabBarHeight() == 0 {
		left += th.statusDim.Render("[" + strconv.Itoa(a.cur+1) + "/" + strconv.Itoa(len(a.tabs)) + "] ")
	}
	if a.msg != "" {
		left += th.statusDim.Render(" " + sanitizeLine(a.msg) + " ")
	}

	keys := displayKey(a.pending)
	if a.window {
		keys = strings.TrimSpace(a.windowKey() + " " + keys)
	}
	if a.count > 0 {
		keys = strconv.Itoa(a.count) + keys
	}
	pos := "Ln " + strconv.Itoa(a.pane.TopSource()+1) + "/" + strconv.Itoa(a.pane.doc.Lines) +
		"  " + a.pane.Percent() + " "
	right := th.statusDim.Render(keys+"   ") + th.status.Render(pos)

	gap := a.width - cellWidth(left) - cellWidth(right)
	if gap < 1 {
		// Squeeze the left side (name, tab count, message) so the position
		// stays visible; drop the pending keys first if it still won't fit.
		if a.width-cellWidth(right) < cellWidth(mode)+2 {
			right = th.status.Render(pos)
		}
		left = ansi.Truncate(left, max(a.width-cellWidth(right)-1, 0), "…")
		gap = max(a.width-cellWidth(left)-cellWidth(right), 1)
		return fit(left+th.status.Render(strings.Repeat(" ", gap))+right, a.width)
	}
	return left + th.status.Render(strings.Repeat(" ", gap)) + right
}
