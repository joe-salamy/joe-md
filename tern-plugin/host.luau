--!strict
-- The `view` block: a markdown file drawn by Tern's own Markdown view, read
-- with joe-md's keys. The file path is the first launch argument (the window
-- half's route, "Open with › joe-md", or a joe-md:// link); optional ones are
-- the line to show, a search to highlight, and "literal" or "regex".
--
-- Each top-level markdown block is its own `md` node inside one scroller,
-- keyed by a hash of its text. That keeps the map from source lines to the
-- view that joe-md's line tracking gave: `{n}G`, headings, search hits and the
-- micro line all reveal a block. Where the view is comes back from the
-- scroller's `scroll` reports, as an estimate between the blocks the block
-- itself revealed.
--
-- Tabs, splits and pane focus are Tern's: those keys ask the window half to
-- run Tern's actions through joe-md:// links, as does `e`, which opens micro
-- in a split below. The block re-reads its file every 1.5 s when it changed.

local md = require("./lib/md")
local query = require("./lib/query")
local keys = require("./lib/keys")
local input = require("./lib/input")

local ui = tern.ui

-- Files above this are refused.
local MAX_BYTES = 16 * 1024 * 1024
-- How often the file is checked for changes.
local POLL_MS = 1500
-- Cross-file matches kept; the results list says when more matched.
local RESULT_LIMIT = 2000
-- The scroller holding the document's blocks.
local DOC_ID = "main.doc"
local TOC_LIST = "layer.toc.items"
local RESULTS_LIST = "layer.results.items"
local MENU_LIST = "layer.menu.items"

type Focus = "doc" | "toc" | "results" | "menu" | "help"
type EditKind = "search" | "toc" | "menu" | "newfile"

type Edit = {
	kind: EditKind,
	field: input.Field,
	--- Search: "file", "dir" or "repo".
	scope: string,
	--- ctrl+c already cleared the field once.
	cleared: boolean,
}

type Entry = { name: string, dir: boolean, doc: boolean, hidden: boolean }

type Menu = {
	dir: string,
	entries: { Entry },
	--- Indices into `entries` that the filter and the hidden-files switch let through.
	shown: { number },
	--- Index into `shown`.
	sel: number,
	all: boolean,
	filter: string,
	loading: boolean,
	error: string?,
	--- The name to put the cursor on once the listing arrives.
	want: string?,
}

type Result = { path: string, rel: string, line: number, text: string, texts: { string } }

type State = {
	cx: BlockCx,
	stopped: boolean,
	path: string?,
	name: string,
	dir: string,
	src: string,
	doc: md.Doc,
	--- Estimated rendered lines of each block, and their sum.
	est: { number },
	estTotal: number,
	estCols: number,
	problem: string?,
	--- The block at the top of the view, as far as the block knows.
	top: number,
	--- The block the last reveal put at the top, until a scroll report confirms it.
	revealed: number?,
	--- Scroll offsets (px) at which revealed blocks sat at the top.
	anchors: { [number]: number },
	chord: keys.Chord,
	focus: Focus,
	edit: Edit?,
	toc: boolean,
	--- `g c` showed the contents, so leaving them hides them again.
	tocAuto: boolean,
	tocSel: number,
	tocFilter: string,
	literal: boolean,
	--- Where `?` starts: "dir" or "repo".
	xscope: string,
	--- The file search: its query, matches by line, the current one.
	q: string?,
	matches: { query.Hit },
	cur: number,
	qseq: number,
	--- The cross-file search.
	xq: string?,
	results: { Result },
	rfiles: number,
	rtrunc: boolean,
	rsel: number,
	rshown: boolean,
	xseq: number,
	xrunning: boolean,
	history: { string },
	hpos: number,
	menu: Menu?,
	help: boolean,
	msg: string?,
	tone: string?,
}

local HELP: { { string } } = {
	{ "j k ↓ ↑", "scroll one line" },
	{ "d u ctrl+d ctrl+u", "half page down / up" },
	{ "ctrl+f ctrl+b space b", "page down / up" },
	{ "gg G", "top / bottom" },
	{ "{n}G {n}gg", "go to source line n" },
	{ "]] [[ } {", "next / previous heading" },
	{ "e", "edit in micro (split below) at the top line" },
	{ "r", "reload the file (it also reloads by itself)" },
	{ "/", "search this file" },
	{ "?", "search across files (tab: file, dir, repo)" },
	{ "n N", "next / previous match" },
	{ "]q [q", "open next / previous search result here" },
	{ "gr", "show / hide the results list" },
	{ "esc", "kill the search" },
	{ "ctrl+t", "show / hide the table of contents" },
	{ "tab", "focus the contents or the results" },
	{ "gc", "search the table of contents" },
	{ "o", "open the file menu" },
	{ "yn yp yf", "copy the file's name / path / contents" },
	{ "ctrl+g", "show the file's full path" },
	{ "gt gT {n}gt alt+n", "next / previous / n-th tab" },
	{ "<< >>", "move the tab left / right" },
	{ "x X", "close the tab / reopen a closed tab" },
	{ "ctrl+w v ctrl+w s", "this file in a split beside / below" },
	{ "ctrl+w h j k l", "focus the pane left / below / above / right" },
	{ "ctrl+w w ctrl+w W", "next / previous pane" },
	{ "ctrl+w = > < + -", "even out / grow / shrink panes" },
	{ "q", "kill the search, else close the pane" },
	{ "Q ctrl+c", "close the pane" },
	{ "f1 g?", "this list" },
}

local function basename(p: string): string
	return string.match(p, "([^/]+)/*$") or p
end

local function dirname(p: string): string
	local d = string.match(p, "^(.*)/[^/]*/*$")
	if d == nil then
		return "."
	end
	return if d == "" then "/" else d
end

local function home(): string
	return tern.getenv("HOME") or "/"
end

local function tilde(p: string): string
	local h = home()
	if p == h then
		return "~"
	elseif string.sub(p, 1, #h + 1) == h .. "/" then
		return "~" .. string.sub(p, #h + 1)
	end
	return p
end

local function join(dir: string, name: string): string
	return if string.sub(dir, -1) == "/" then dir .. name else dir .. "/" .. name
end

local function resolve(p: string, cwd: string?): string
	if string.sub(p, 1, 2) == "~/" then
		return join(home(), string.sub(p, 3))
	elseif string.sub(p, 1, 1) ~= "/" and cwd then
		return join(cwd, p)
	end
	return p
end

local function trim(s: string): string
	return string.match(s, "^%s*(.-)%s*$") or s
end

local function say(state: State, text: string, tone: string?)
	state.msg = text
	state.tone = tone
end

-- Whether the block's pane still runs; background work stops once it doesn't.
local function alive(state: State): boolean
	if state.stopped then
		return false
	end
	for _, p in tern.pane.list() do
		if p.pane == state.cx.pane then
			return true
		end
	end
	state.stopped = true
	return false
end

-- A joe-md:// link the window half acts on.
local function pct(s: string): string
	return (string.gsub(s, "[^%w%-%._~/]", function(c: string): string
		return string.format("%%%02X", string.byte(c))
	end))
end

local function link(verb: string, params: { [string]: string | number }): string
	local names: { string } = {}
	for k in params do
		table.insert(names, k)
	end
	table.sort(names)
	local parts: { string } = {}
	for _, k in names do
		table.insert(parts, k .. "=" .. pct(tostring(params[k])))
	end
	return "joe-md://" .. verb .. "?" .. table.concat(parts, "&")
end

-- Runs Tern action `name` (`next_tab`, `focus_pane:left`) `n` times.
local function action(state: State, name: string, n: number?)
	state.cx:open(link("action", { name = name, n = n or 1 }))
end

local function blocks(state: State): { md.Block }
	return state.doc.blocks
end

local function topLine(state: State): number
	local b = blocks(state)[state.top]
	return if b then b.first else 1
end

local function nodeId(state: State, i: number): string
	return DOC_ID .. "." .. blocks(state)[i].key
end

-- The nearest block at or after `i` (else before it) that draws a node.
local function drawn(state: State, i: number): number
	local bs = blocks(state)
	for j = math.max(1, i), #bs do
		if not bs[j].refs then
			return j
		end
	end
	for j = math.min(i, #bs), 1, -1 do
		if not bs[j].refs then
			return j
		end
	end
	return 0
end

local function estimate(state: State)
	local cols = state.cx.cols
	state.est = {}
	state.estTotal = 0
	state.estCols = cols
	for i, b in blocks(state) do
		local e = if b.refs then 0 else md.estimate(b, cols)
		state.est[i] = e
		state.estTotal += e
	end
	state.anchors = {}
end

local function reveal(state: State, i: number)
	local b = drawn(state, i)
	if b == 0 then
		return
	end
	state.top = b
	state.revealed = b
	state.cx:frame({ { "reveal", nodeId(state, b), "start" } })
end

local function gotoLine(state: State, line: number)
	reveal(state, md.blockAt(state.doc, line))
end

local function scrollBy(state: State, op: string, n: number)
	local ops: { any } = {}
	for _ = 1, math.clamp(n, 1, 2000) do
		table.insert(ops, { "scroll", DOC_ID, op })
	end
	state.revealed = nil
	state.cx:frame(ops)
end

-- Where the view is, from a scroll report of the document's scroller: the
-- block the last reveal put at the top, else an estimate from the nearest
-- known block above, by the blocks' estimated heights.
local function onScroll(state: State, v: any)
	if type(v) ~= "table" or type(v.top) ~= "number" then
		return
	end
	local bs = blocks(state)
	if #bs == 0 then
		return
	end
	local top = v.top
	local view = if type(v.view) == "table" and type(v.view.h) == "number" then v.view.h else 0
	local content = if type(v.content) == "table" and type(v.content.h) == "number" then v.content.h else 0
	-- At the end, a revealed block may sit below the top.
	local atEnd = content > 0 and top >= content - view - 2
	local revealed = state.revealed
	state.revealed = nil
	if revealed and not atEnd then
		state.anchors[revealed] = top
		state.top = revealed
		return
	end
	if top <= 1 then
		state.top = drawn(state, 1)
		return
	end
	if state.estCols ~= state.cx.cols then
		estimate(state)
	end
	local ratio = if content > 0 and state.estTotal > 0 then content / state.estTotal else 18
	local b0, px0 = 1, 0
	for b, px in state.anchors do
		if px <= top and px >= px0 then
			b0, px0 = b, px
		end
	end
	local acc, b = px0, b0
	while b < #bs do
		local h = state.est[b] * ratio
		if acc + h > top + 1 then
			break
		end
		acc += h
		b += 1
	end
	state.top = drawn(state, b)
end

local function readFile(path: string): (boolean, string)
	local ok, src = pcall(tern.fs.read, path, MAX_BYTES)
	return ok, if ok then src else tostring(src)
end

local function setSource(state: State, src: string)
	local path = state.path or ""
	state.src = src
	state.doc = md.parse(src, md.ext(path) == "txt")
	estimate(state)
end

-- Runs the file search over the open file. `jump` "first" goes to the first
-- match from the view, a number makes the match on that line current.
local runFile: (state: State, jump: string | number | nil) -> ()

local function nextMatch(state: State, dir: number, n: number?)
	local m = state.matches
	if #m == 0 then
		if state.q then
			say(state, "no matches for " .. state.q, "warning")
		end
		return
	end
	local line = topLine(state)
	local i = state.cur
	local onView = i > 0 and m[i] and md.blockAt(state.doc, m[i].line) == state.top
	for _ = 1, n or 1 do
		if onView then
			i = (i - 1 + dir) % #m + 1
		elseif dir > 0 then
			i = 1
			for j, h in m do
				if h.line >= line then
					i = j
					break
				end
			end
		else
			i = #m
			for j = #m, 1, -1 do
				if m[j].line < line then
					i = j
					break
				end
			end
		end
		onView = true
	end
	state.cur = i
	gotoLine(state, m[i].line)
	say(state, "match " .. i .. "/" .. #m)
end

runFile = function(state: State, jump: string | number | nil)
	local path, q = state.path, state.q
	if path == nil or q == nil then
		return
	end
	state.qseq += 1
	local seq = state.qseq
	state.matches = {}
	state.cur = 0
	local argv = query.rgArgs(q, state.literal, false, { path })
	local ok, err = pcall(function()
		tern.process.run(argv, { timeout_ms = 30000 }, function(r: ProcessResult, _)
			if state.stopped or seq ~= state.qseq then
				return
			end
			if r.status ~= 0 and r.status ~= 1 then
				say(state, "search failed: " .. query.rgError(r.stderr), "error")
			else
				state.matches = query.parseRg(r.stdout, tern.json.decode)
				table.sort(state.matches, function(a: query.Hit, b: query.Hit): boolean
					return a.line < b.line
				end)
				if #state.matches == 0 then
					say(state, "no matches for " .. q, "warning")
				elseif jump == "first" then
					nextMatch(state, 1)
				elseif type(jump) == "number" then
					for j, h in state.matches do
						if h.line >= jump then
							state.cur = j
							break
						end
					end
				end
			end
			state.cx:render()
		end)
	end)
	if not ok then
		say(state, "could not run rg: " .. tostring(err), "error")
	end
end

local function load(state: State, path: string, line: number?)
	state.path = path
	state.name = basename(path)
	state.dir = dirname(path)
	state.matches = {}
	state.cur = 0
	state.qseq += 1
	local ok, src = readFile(path)
	if not ok then
		state.problem = "Could not read " .. tilde(path) .. ": " .. src
		setSource(state, "")
		return
	end
	state.problem = nil
	setSource(state, src)
	state.top = drawn(state, 1)
	state.revealed = nil
	if line and line > 1 then
		gotoLine(state, line)
	elseif #blocks(state) > 0 then
		state.cx:frame({ { "scroll", DOC_ID, "start" } })
	end
end

-- Re-reads the file; keeps the view on the same source line. Returns whether
-- the text changed (always true for a manual reload that read the file).
local function reload(state: State, manual: boolean): boolean
	local path = state.path
	if path == nil then
		return false
	end
	local ok, src = readFile(path)
	if not ok then
		if manual then
			say(state, "could not read " .. tilde(path) .. ": " .. src, "error")
		end
		return false
	end
	if src == state.src and state.problem == nil and not manual then
		return false
	end
	local line = topLine(state)
	state.problem = nil
	setSource(state, src)
	state.revealed = nil
	state.top = drawn(state, md.blockAt(state.doc, line))
	if state.q then
		runFile(state, nil)
	end
	return true
end

local function poll(state: State)
	tern.timer(POLL_MS, function(_)
		if not alive(state) then
			return
		end
		if reload(state, false) then
			state.cx:render()
		end
		poll(state)
	end)
end

local function editAt(state: State, line: number)
	local path = state.path
	if path == nil then
		return
	end
	state.cx:open(link("edit", { path = path, line = line, pane = state.cx.pane }))
end

-- Opens `path` here, or in a new joe-md block placed by `how` (tab, beside,
-- below). Files joe-md doesn't read go to Tern's own open.
local function openFile(state: State, path: string, how: string, line: number?, q: string?)
	if not md.isDoc(path) then
		state.cx:open(path)
		return
	end
	if how == "here" then
		load(state, path, line)
		state.focus = "doc"
		state.menu = nil
		return
	end
	local params: { [string]: string | number } = { path = path, how = how }
	if line then
		params.line = line
	end
	if q then
		params.q = q
		params.lit = if state.literal then "literal" else "regex"
	end
	state.cx:open(link("open", params))
end

local function killSearch(state: State)
	state.q = nil
	state.matches = {}
	state.cur = 0
	state.qseq += 1
	state.xq = nil
	state.results = {}
	state.rshown = false
	state.xseq += 1
	state.xrunning = false
	if state.focus == "results" then
		state.focus = "doc"
	end
end

local function repoRoot(dir: string): string
	local d = dir
	while true do
		if tern.fs.exists(join(d, ".git")) then
			return d
		end
		local p = dirname(d)
		if p == d then
			return dir
		end
		d = p
	end
end

local function openResult(state: State, i: number, how: string)
	local r = state.results[i]
	if r == nil then
		return
	end
	state.rsel = i
	if how ~= "here" then
		openFile(state, r.path, how, r.line, state.xq)
		return
	end
	state.q = state.xq
	if r.path ~= state.path then
		load(state, r.path, r.line)
	else
		gotoLine(state, r.line)
	end
	runFile(state, r.line)
	say(state, "result " .. i .. "/" .. #state.results)
end

local function runCross(state: State, scope: string)
	local q = state.xq
	if q == nil then
		return
	end
	local root = if scope == "repo" then repoRoot(state.dir) else state.dir
	state.xseq += 1
	local seq = state.xseq
	state.xrunning = true
	state.results = {}
	say(state, "searching " .. tilde(root) .. "…")
	local argv = query.rgArgs(q, state.literal, true, { "." })
	local ok, err = pcall(function()
		tern.process.run(argv, { cwd = root, timeout_ms = 60000 }, function(r: ProcessResult, _)
			if state.stopped or seq ~= state.xseq then
				return
			end
			state.xrunning = false
			if r.status ~= 0 and r.status ~= 1 then
				say(state, "search failed: " .. query.rgError(r.stderr), "error")
				state.cx:render()
				return
			end
			local hits = query.parseRg(r.stdout, tern.json.decode)
			local results: { Result } = {}
			for _, h in hits do
				local rel = if string.sub(h.path, 1, 2) == "./" then string.sub(h.path, 3) else h.path
				table.insert(results, { path = join(root, rel), rel = rel, line = h.line, text = h.text, texts = h.texts })
			end
			table.sort(results, function(a: Result, b: Result): boolean
				if a.rel ~= b.rel then
					return a.rel < b.rel
				end
				return a.line < b.line
			end)
			state.rtrunc = #results > RESULT_LIMIT
			while #results > RESULT_LIMIT do
				table.remove(results)
			end
			local files = 0
			for i, res in results do
				if i == 1 or res.rel ~= results[i - 1].rel then
					files += 1
				end
			end
			state.results = results
			state.rfiles = files
			state.rsel = 1
			if #results == 0 then
				say(state, "no matches for " .. q .. " in " .. tilde(root), "warning")
			else
				state.rshown = true
				state.focus = "results"
				say(state, #results .. " matches in " .. files .. " files" .. (if state.rtrunc then " (limit reached)" else ""))
			end
			state.cx:render()
		end)
	end)
	if not ok then
		state.xrunning = false
		say(state, "could not run rg: " .. tostring(err), "error")
	end
end

-- The table of contents: headings matching the filter, by index.
local function tocShown(state: State): { number }
	local out: { number } = {}
	for i, h in state.doc.headings do
		if state.tocFilter == "" or query.words(h.title, state.tocFilter) then
			table.insert(out, i)
		end
	end
	return out
end

local function tocGo(state: State, i: number)
	local h = state.doc.headings[i]
	if h then
		state.tocSel = i
		reveal(state, h.block)
	end
end

-- Moves the contents' cursor by `d` among the shown headings.
local function tocMove(state: State, d: number)
	local shown = tocShown(state)
	if #shown == 0 then
		return
	end
	local at = table.find(shown, state.tocSel)
	local to = if at then math.clamp(at + d, 1, #shown) elseif d >= 0 then 1 else #shown
	tocGo(state, shown[to])
end

local function leaveToc(state: State)
	state.focus = "doc"
	state.edit = nil
	if state.tocAuto then
		state.toc = false
		state.tocAuto = false
	end
end

-- Keeps the contents' cursor where the filter still matches, else moves it to
-- the first match.
local function tocRefilter(state: State)
	local shown = tocShown(state)
	if #shown > 0 and table.find(shown, state.tocSel) == nil then
		tocGo(state, shown[1])
	end
end

-- The file menu.
local function menuFilter(state: State)
	local m = state.menu
	if m == nil then
		return
	end
	local cur = m.shown[m.sel]
	m.shown = {}
	for i, e in m.entries do
		if (m.all or (not e.hidden and (e.dir or e.doc))) and query.words(e.name, m.filter) then
			table.insert(m.shown, i)
		end
	end
	m.sel = 1
	for j, i in m.shown do
		if i == cur or (m.want and m.entries[i].name == m.want) then
			m.sel = j
		end
	end
	m.want = nil
end

local function menuRead(state: State)
	local m = state.menu
	if m == nil then
		return
	end
	m.loading = true
	m.error = nil
	local ok, err = pcall(function()
		tern.process.run({ "ls", "-1Ap", "--", m.dir }, { timeout_ms = 10000 }, function(r: ProcessResult, _)
			if state.stopped or state.menu ~= m then
				return
			end
			m.loading = false
			if r.status ~= 0 then
				m.error = query.rgError(r.stderr)
				m.entries = {}
			else
				local entries: { Entry } = {}
				for name in string.gmatch(r.stdout, "[^\n]+") do
					local isDir = string.sub(name, -1) == "/"
					if isDir then
						name = string.sub(name, 1, -2)
					end
					table.insert(entries, {
						name = name,
						dir = isDir,
						doc = not isDir and md.isDoc(name),
						hidden = string.sub(name, 1, 1) == ".",
					})
				end
				table.sort(entries, function(a: Entry, b: Entry): boolean
					if a.dir ~= b.dir then
						return a.dir
					end
					return string.lower(a.name) < string.lower(b.name)
				end)
				m.entries = entries
			end
			menuFilter(state)
			state.cx:render()
		end)
	end)
	if not ok then
		m.loading = false
		m.error = tostring(err)
	end
end

local function openMenu(state: State, dir: string, want: string?)
	local all = if state.menu then state.menu.all else false
	state.menu = {
		dir = dir,
		entries = {},
		shown = {},
		sel = 1,
		all = all,
		filter = "",
		loading = true,
		error = nil,
		want = want,
	}
	state.focus = "menu"
	state.edit = nil
	menuRead(state)
end

local function closeMenu(state: State)
	state.menu = nil
	state.edit = nil
	state.focus = "doc"
end

local function menuEntry(state: State): (Entry?, string)
	local m = state.menu
	if m == nil then
		return nil, ""
	end
	local e = m.entries[m.shown[m.sel] or 0]
	return e, if e then join(m.dir, e.name) else m.dir
end

-- Enters the directory under the cursor, or opens the file `how`.
local function menuOpen(state: State, how: string)
	local e, path = menuEntry(state)
	if e == nil then
		return
	end
	if e.dir then
		openMenu(state, path, nil)
	else
		openFile(state, path, how, nil, nil)
		if how ~= "here" then
			closeMenu(state)
		end
	end
end

-- What `enter` does with the new-file name typed so far.
local function newFileTarget(state: State, name: string): (string?, string)
	local m = state.menu
	name = trim(name)
	if m == nil or name == "" then
		return nil, "type a name"
	end
	if string.find(name, "^%.%.?/") or string.find(name, "/%.%.?/") or string.sub(name, -1) == "/" then
		return nil, "not a file name"
	end
	if not md.isDoc(name) then
		name ..= ".md"
	end
	local path = resolve(name, m.dir)
	if tern.fs.exists(path) then
		return path, "exists: open " .. basename(path)
	end
	return path, "create " .. tilde(path)
end

local function createFile(state: State, name: string)
	local path = newFileTarget(state, name)
	if path == nil then
		return
	end
	if not tern.fs.exists(path) then
		local stem = string.gsub(basename(path), "%.[^.]*$", "")
		local title = string.gsub(stem, "[-_]+", " ")
		title = string.upper(string.sub(title, 1, 1)) .. string.sub(title, 2)
		local ok, err = pcall(function()
			tern.fs.mkdir(dirname(path))
			tern.fs.write(path, "# " .. title .. "\n\n")
		end)
		if not ok then
			say(state, "could not create " .. tilde(path) .. ": " .. tostring(err), "error")
			return
		end
		load(state, path, nil)
		closeMenu(state)
		editAt(state, 3)
		return
	end
	load(state, path, nil)
	closeMenu(state)
end

local function startSearch(state: State, scope: string)
	state.edit = { kind = "search", field = input.new(""), scope = scope, cleared = false }
	state.hpos = #state.history + 1
end

local function submitSearch(state: State, e: Edit)
	local q = e.field.text
	if trim(q) == "" then
		q = state.history[#state.history] or ""
	end
	state.edit = nil
	if trim(q) == "" then
		return
	end
	if state.history[#state.history] ~= q then
		table.insert(state.history, q)
		if #state.history > 50 then
			table.remove(state.history, 1)
		end
	end
	if e.scope == "file" then
		state.q = q
		runFile(state, "first")
	else
		state.xscope = e.scope
		state.xq = q
		runCross(state, e.scope)
	end
end

local SCOPES = { "file", "dir", "repo" }

-- Keys while a field has the keyboard.
local function editKey(state: State, e: Edit, k: string, key: Key): boolean
	if k == "ctrl+c" then
		if e.field.text ~= "" and not e.cleared then
			e.field = input.new("")
			e.cleared = true
			if e.kind == "toc" then
				state.tocFilter = ""
			elseif e.kind == "menu" and state.menu then
				state.menu.filter = ""
				menuFilter(state)
			end
			return true
		end
		k = "escape"
	end
	e.cleared = false
	if e.kind == "search" then
		if k == "enter" then
			submitSearch(state, e)
		elseif k == "escape" then
			state.edit = nil
			killSearch(state)
		elseif k == "tab" or k == "shift+tab" then
			local i = table.find(SCOPES, e.scope) or 1
			e.scope = SCOPES[(i - 1 + (if k == "tab" then 1 else -1)) % #SCOPES + 1]
		elseif k == "ctrl+r" then
			state.literal = not state.literal
		elseif k == "up" or k == "down" then
			local h = state.history
			state.hpos = math.clamp(state.hpos + (if k == "up" then -1 else 1), 1, #h + 1)
			e.field = input.new(h[state.hpos] or "")
		else
			return input.edit(e.field, k, key.text)
		end
		return true
	elseif e.kind == "toc" then
		if k == "enter" then
			leaveToc(state)
		elseif k == "escape" then
			state.edit = nil
			state.tocFilter = ""
		elseif k == "up" or k == "down" then
			tocMove(state, if k == "up" then -1 else 1)
		elseif input.edit(e.field, k, key.text) then
			state.tocFilter = e.field.text
			tocRefilter(state)
		else
			return false
		end
		return true
	elseif e.kind == "menu" then
		local m = state.menu
		if m == nil then
			state.edit = nil
			return true
		end
		if k == "enter" then
			state.edit = nil
			menuOpen(state, "tab")
		elseif k == "escape" then
			state.edit = nil
			m.filter = ""
			menuFilter(state)
		elseif k == "up" or k == "down" then
			m.sel = math.clamp(m.sel + (if k == "up" then -1 else 1), 1, math.max(1, #m.shown))
		elseif k == "ctrl+n" then
			state.edit = { kind = "newfile", field = input.new(m.filter), scope = "", cleared = false }
		elseif input.edit(e.field, k, key.text) then
			m.filter = e.field.text
			menuFilter(state)
		else
			return false
		end
		return true
	else -- newfile
		if k == "enter" then
			state.edit = nil
			createFile(state, e.field.text)
		elseif k == "escape" then
			state.edit = nil
		else
			return input.edit(e.field, k, key.text)
		end
		return true
	end
end

local function nextHeading(state: State, dir: number, n: number)
	local hs = state.doc.headings
	local line = topLine(state)
	local target: number? = nil
	for _ = 1, n do
		local found: number? = nil
		if dir > 0 then
			for i, h in hs do
				if h.line > line then
					found = i
					break
				end
			end
		else
			for i = #hs, 1, -1 do
				if hs[i].line < line then
					found = i
					break
				end
			end
		end
		if found == nil then
			break
		end
		target = found
		line = hs[found].line
	end
	if target then
		tocGo(state, target)
	end
end

local function copy(state: State, what: string)
	local path = state.path
	if path == nil then
		return
	end
	local text = if what == "n" then state.name elseif what == "p" then path else state.src
	state.cx:copy(text)
	say(state, if what == "f" then "copied the contents of " .. state.name else "copied " .. text, "success")
end

local DOC_PREFIXES = { g = true, ["]"] = true, ["["] = true, y = true, ["<"] = true, [">"] = true, ["ctrl+w"] = true }
local PANE_FOCUS = { h = "left", j = "down", k = "up", l = "right" }

local function docKey(state: State, cmd: string, n: number?): boolean
	local cx = state.cx
	local count = n or 1
	local half = math.max(1, cx.rows // 2) * count
	if cmd == "j" or cmd == "down" or cmd == "ctrl+e" then
		scrollBy(state, "line-down", count)
	elseif cmd == "k" or cmd == "up" or cmd == "ctrl+y" then
		scrollBy(state, "line-up", count)
	elseif cmd == "d" or cmd == "ctrl+d" then
		scrollBy(state, "line-down", half)
	elseif cmd == "u" or cmd == "ctrl+u" then
		scrollBy(state, "line-up", half)
	elseif cmd == "ctrl+f" or cmd == "space" or cmd == "page_down" then
		scrollBy(state, "page-down", count)
	elseif cmd == "ctrl+b" or cmd == "b" or cmd == "page_up" then
		scrollBy(state, "page-up", count)
	elseif cmd == "g g" or cmd == "home" or ((cmd == "G" or cmd == "end") and n) then
		if n then
			gotoLine(state, n)
		else
			state.top = drawn(state, 1)
			scrollBy(state, "start", 1)
		end
	elseif cmd == "G" or cmd == "end" then
		state.top = drawn(state, #blocks(state))
		scrollBy(state, "end", 1)
	elseif cmd == "] ]" or cmd == "}" then
		nextHeading(state, 1, count)
	elseif cmd == "[ [" or cmd == "{" then
		nextHeading(state, -1, count)
	elseif cmd == "e" then
		editAt(state, topLine(state))
	elseif cmd == "r" then
		if reload(state, true) then
			say(state, "reloaded " .. state.name)
		end
	elseif cmd == "/" then
		startSearch(state, "file")
	elseif cmd == "?" then
		startSearch(state, state.xscope)
	elseif cmd == "n" then
		nextMatch(state, 1, count)
	elseif cmd == "N" then
		nextMatch(state, -1, count)
	elseif cmd == "] q" or cmd == "[ q" then
		if #state.results == 0 then
			say(state, "no search results", "warning")
		else
			local d = if cmd == "] q" then count else -count
			openResult(state, math.clamp(state.rsel + d, 1, #state.results), "here")
		end
	elseif cmd == "g r" then
		if #state.results > 0 then
			state.rshown = not state.rshown
		else
			say(state, "no search results", "warning")
		end
	elseif cmd == "escape" then
		killSearch(state)
	elseif cmd == "tab" or cmd == "shift+tab" then
		if state.toc then
			state.focus = "toc"
		elseif state.rshown then
			state.focus = "results"
		end
	elseif cmd == "ctrl+t" then
		state.toc = not state.toc
		state.tocAuto = false
	elseif cmd == "g c" then
		state.tocAuto = not state.toc
		state.toc = true
		state.focus = "toc"
		state.tocFilter = ""
		state.edit = { kind = "toc", field = input.new(""), scope = "", cleared = false }
	elseif cmd == "ctrl+g" then
		say(state, if state.path then tilde(state.path :: string) else "no file")
	elseif cmd == "y n" or cmd == "y p" or cmd == "y f" then
		copy(state, string.sub(cmd, 3))
	elseif cmd == "o" then
		openMenu(state, state.dir, if state.path then state.name else nil)
	elseif cmd == "q" then
		if state.q or state.xq then
			killSearch(state)
		else
			action(state, "close_pane")
		end
	elseif cmd == "Q" or cmd == "ctrl+c" then
		action(state, "close_pane")
	elseif cmd == "f1" or cmd == "g ?" then
		state.help = true
		state.focus = "help"
	elseif cmd == "g t" then
		if n then
			action(state, "goto_tab:" .. n)
		else
			action(state, "next_tab")
		end
	elseif cmd == "g T" then
		action(state, "previous_tab", count)
	elseif string.match(cmd, "^alt%+[1-9]$") then
		action(state, "goto_tab:" .. string.sub(cmd, 5))
	elseif cmd == "< <" then
		action(state, "move_tab_left", count)
	elseif cmd == "> >" then
		action(state, "move_tab_right", count)
	elseif cmd == "x" then
		action(state, "close_tab")
	elseif cmd == "X" then
		action(state, "reopen_closed_tab", count)
	elseif cmd == "ctrl+w v" or cmd == "ctrl+w s" then
		if state.path then
			openFile(state, state.path :: string, if cmd == "ctrl+w v" then "beside" else "below", topLine(state), state.q)
		end
	elseif string.sub(cmd, 1, 7) == "ctrl+w " and PANE_FOCUS[string.sub(cmd, 8)] then
		action(state, "focus_pane:" .. PANE_FOCUS[string.sub(cmd, 8)])
	elseif cmd == "ctrl+w w" then
		action(state, "next_pane", count)
	elseif cmd == "ctrl+w W" then
		action(state, "previous_pane", count)
	elseif cmd == "ctrl+w =" then
		action(state, "equalize")
	elseif cmd == "ctrl+w >" or cmd == "ctrl+w +" then
		action(state, "grow_pane", count)
	elseif cmd == "ctrl+w <" or cmd == "ctrl+w -" then
		action(state, "shrink_pane", count)
	else
		return false
	end
	return true
end

local function tocKey(state: State, cmd: string, n: number?): boolean
	local shown = tocShown(state)
	if cmd == "j" or cmd == "down" then
		tocMove(state, n or 1)
	elseif cmd == "k" or cmd == "up" then
		tocMove(state, -(n or 1))
	elseif cmd == "g g" or cmd == "home" then
		if #shown > 0 then
			tocGo(state, shown[math.clamp(n or 1, 1, #shown)])
		end
	elseif cmd == "G" or cmd == "end" then
		if #shown > 0 then
			tocGo(state, shown[math.clamp(n or #shown, 1, #shown)])
		end
	elseif cmd == "/" then
		state.edit = { kind = "toc", field = input.new(state.tocFilter), scope = "", cleared = false }
	elseif cmd == "ctrl+t" then
		state.toc = false
		state.tocAuto = false
		state.focus = "doc"
	elseif cmd == "escape" and state.tocFilter ~= "" then
		state.tocFilter = ""
	elseif
		cmd == "enter"
		or cmd == "escape"
		or cmd == "l"
		or cmd == "h"
		or cmd == "q"
		or cmd == "tab"
		or cmd == "shift+tab"
		or cmd == "ctrl+w l"
	then
		leaveToc(state)
	else
		return false
	end
	return true
end

local function resultsKey(state: State, cmd: string, n: number?): boolean
	local count = n or 1
	local rs = state.results
	if cmd == "j" or cmd == "down" then
		state.rsel = math.clamp(state.rsel + count, 1, math.max(1, #rs))
	elseif cmd == "k" or cmd == "up" then
		state.rsel = math.clamp(state.rsel - count, 1, math.max(1, #rs))
	elseif cmd == "g g" or cmd == "home" then
		state.rsel = math.clamp(n or 1, 1, math.max(1, #rs))
	elseif cmd == "G" or cmd == "end" then
		state.rsel = math.clamp(n or #rs, 1, math.max(1, #rs))
	elseif cmd == "enter" or cmd == "l" then
		openResult(state, state.rsel, "tab")
	elseif cmd == "O" then
		openResult(state, state.rsel, "here")
		state.focus = "doc"
	elseif cmd == "v" then
		openResult(state, state.rsel, "beside")
	elseif cmd == "s" then
		openResult(state, state.rsel, "below")
	elseif cmd == "] q" or cmd == "[ q" then
		openResult(state, math.clamp(state.rsel + (if cmd == "] q" then count else -count), 1, #rs), "here")
	elseif cmd == "q" or cmd == "escape" then
		killSearch(state)
	elseif cmd == "g r" then
		state.rshown = false
		state.focus = "doc"
	elseif cmd == "tab" or cmd == "shift+tab" or cmd == "ctrl+w k" then
		state.focus = "doc"
	else
		return false
	end
	return true
end

local function menuKey(state: State, cmd: string, n: number?): boolean
	local m = state.menu
	if m == nil then
		state.focus = "doc"
		return true
	end
	local count = n or 1
	local half = math.max(1, state.cx.rows // 2) * count
	local last = math.max(1, #m.shown)
	if cmd == "j" or cmd == "down" then
		m.sel = math.clamp(m.sel + count, 1, last)
	elseif cmd == "k" or cmd == "up" then
		m.sel = math.clamp(m.sel - count, 1, last)
	elseif cmd == "d" or cmd == "ctrl+d" then
		m.sel = math.clamp(m.sel + half, 1, last)
	elseif cmd == "u" or cmd == "ctrl+u" then
		m.sel = math.clamp(m.sel - half, 1, last)
	elseif cmd == "g g" or cmd == "home" then
		m.sel = 1
	elseif cmd == "G" or cmd == "end" then
		m.sel = last
	elseif cmd == "l" or cmd == "enter" or cmd == "right" then
		menuOpen(state, "tab")
	elseif cmd == "O" then
		menuOpen(state, "here")
	elseif cmd == "v" then
		menuOpen(state, "beside")
	elseif cmd == "s" then
		menuOpen(state, "below")
	elseif cmd == "h" or cmd == "-" or cmd == "backspace" or cmd == "left" then
		local parent = dirname(m.dir)
		if parent ~= m.dir then
			openMenu(state, parent, basename(m.dir))
		end
	elseif cmd == "~" or cmd == "g h" then
		openMenu(state, home(), nil)
	elseif cmd == "g r" then
		openMenu(state, repoRoot(m.dir), nil)
	elseif cmd == "." then
		m.all = not m.all
		menuFilter(state)
	elseif cmd == "/" then
		state.edit = { kind = "menu", field = input.new(m.filter), scope = "", cleared = false }
	elseif cmd == "n" or cmd == "a" then
		state.edit = { kind = "newfile", field = input.new(""), scope = "", cleared = false }
	elseif cmd == "r" then
		menuRead(state)
	elseif cmd == "escape" or cmd == "q" or cmd == "o" then
		if cmd == "escape" and m.filter ~= "" then
			m.filter = ""
			menuFilter(state)
		elseif state.path == nil and cmd == "q" then
			action(state, "close_pane")
		else
			closeMenu(state)
		end
	elseif cmd == "Q" or cmd == "ctrl+c" then
		action(state, "close_pane")
	else
		return false
	end
	return true
end

local MODE_PREFIXES: { [string]: { [string]: boolean } } = {
	doc = DOC_PREFIXES,
	toc = { g = true },
	results = { g = true, ["]"] = true, ["["] = true },
	menu = { g = true },
	help = {},
}

-- The view.

local function field(e: Edit, prompt: string): Node
	local before, after = input.split(e.field)
	return ui.text({
		ui.span(prompt, "accent"),
		ui.span(before),
		ui.span("▏", "accent"),
		ui.span(after),
	})
end

local function dockView(state: State): Node
	local e = state.edit
	if e and e.kind == "search" then
		return ui.row({
			field(e, if e.scope == "file" then "/" else "?"),
			ui.badge(e.scope, "accent"),
			ui.badge(if state.literal then "literal" else "regex", "muted"),
		})
	elseif e and e.kind == "newfile" then
		local _, hint = newFileTarget(state, e.field.text)
		return ui.row({ field(e, "new file: "), ui.text({ ui.span(hint, "muted") }) })
	elseif e and e.kind == "toc" then
		return ui.row({ field(e, "contents: ") })
	elseif e and e.kind == "menu" then
		return ui.row({ field(e, "filter: "), ui.text({ ui.span("ctrl+n new file", "muted") }) })
	end
	local spans: { Span | string } = {}
	table.insert(spans, ui.span(state.name, "strong"))
	if state.path then
		table.insert(spans, ui.span("  Ln " .. topLine(state) .. "/" .. state.doc.lines, "muted mono"))
	end
	if state.q then
		local pos = if state.cur > 0 then state.cur .. "/" .. #state.matches else tostring(#state.matches)
		table.insert(spans, ui.span("  /" .. (state.q :: string) .. " ", "muted"))
		table.insert(spans, ui.span(pos, "mono"))
	end
	if state.xq then
		local what = if state.xrunning then "…" else #state.results .. " in " .. state.rfiles .. " files"
		table.insert(spans, ui.span("  ?" .. (state.xq :: string) .. " " .. what, "muted"))
	end
	if keys.busy(state.chord) then
		table.insert(spans, ui.span("  " .. state.chord.count .. (state.chord.pending or ""), "accent mono"))
	end
	if state.msg then
		table.insert(spans, ui.span("  " .. (state.msg :: string), state.tone or "muted"))
	end
	return ui.row({ ui.text(spans) })
end

-- Search hits of each block, as marks drawn over their text. ripgrep's
-- match text is source text, which may hold markup the rendering drops
-- (`one **fixed** string`), so a literal query is marked as typed too.
local function marks(state: State): { [number]: { Span } }
	local out: { [number]: { Span } } = {}
	local seen: { [number]: { [string]: boolean } } = {}
	local cur = state.matches[state.cur]
	local curBlock = if cur then md.blockAt(state.doc, cur.line) else 0
	local term = if state.literal and state.q then query.term(state.q :: string) else nil
	for _, m in state.matches do
		local b = md.blockAt(state.doc, m.line)
		local list = out[b] or {}
		local set = seen[b] or {}
		out[b], seen[b] = list, set
		local texts = table.clone(m.texts)
		if term and term ~= "" then
			table.insert(texts, term)
		end
		for _, t in texts do
			if not set[t] then
				set[t] = true
				table.insert(list, ui.span(t, if b == curBlock then "mark strong" else "mark"))
			end
		end
	end
	return out
end

local function docView(state: State): Node
	if state.problem then
		return ui.node("empty", {
			tone = "error",
			title = "Could not open the file",
			text = state.problem,
		})
	end
	local nodes: { Node } = {}
	local hl = marks(state)
	local refs = state.doc.refs
	for i, b in blocks(state) do
		if b.refs then
			continue
		end
		local node: Node
		if state.doc.plain then
			local lines: { Node } = {}
			for l in string.gmatch(b.text .. "\n", "([^\n]*)\n") do
				table.insert(lines, ui.text({ ui.span(l) }))
			end
			node = ui.lines(lines)
			local p: { [string]: any } = node.p or {}
			p.key = b.key
			node.p = p
		else
			local text = if refs ~= "" and string.find(b.text, "]", 1, true) then b.text .. "\n\n" .. refs else b.text
			node = ui.node("md", { key = b.key, text = text, cwd = state.dir, marks = hl[i] })
		end
		table.insert(nodes, node)
	end
	return ui.node("scroll", { key = "doc", report = true, grow = 1, max = { h = 1 } }, nodes)
end

local function item(key: string, label: Spans, detail: Spans?, value: Spans?, props: { [string]: any }?): Node
	local p: { [string]: any } = props or {}
	p.key = key
	p.label = label
	p.detail = detail
	p.value = value
	return ui.node("item", p)
end

local function listRows(state: State): number
	return math.max(5, state.cx.rows - 8)
end

local function tocView(state: State): Node
	local items: { Node } = {}
	local hs = state.doc.headings
	local minLevel = 6
	for _, h in hs do
		minLevel = math.min(minLevel, h.level)
	end
	for _, i in tocShown(state) do
		local h = hs[i]
		local indent = string.rep("\u{2003}", h.level - minLevel)
		table.insert(items, item("h" .. i, indent .. h.title))
	end
	local focused = state.focus == "toc"
	return ui.node("overlay", {
		key = "toc",
		side = "left",
		variant = "inset",
		size = 0.3,
		head = "Contents",
		meta = if focused then "focused" else nil,
	}, {
		ui.node("list", {
			key = "items",
			selected = TOC_LIST .. ".h" .. state.tocSel,
			filter = state.tocFilter,
			empty = { ui.span(if #hs == 0 then "No headings" else "No headings match", "muted") },
			max = { lines = listRows(state) },
		}, items),
	})
end

local function resultsView(state: State): Node
	local items: { Node } = {}
	for i, r in state.results do
		table.insert(items, item("r" .. i, r.rel .. ":" .. r.line, trim(r.text)))
	end
	local meta = #state.results .. " matches in " .. state.rfiles .. " files"
	if state.rtrunc then
		meta ..= " (limit reached)"
	end
	return ui.node("overlay", {
		key = "results",
		side = "bottom",
		size = 0.4,
		head = "?" .. (state.xq or ""),
		meta = meta,
	}, {
		ui.node("list", {
			key = "items",
			selected = RESULTS_LIST .. ".r" .. state.rsel,
			max = { lines = math.max(4, state.cx.rows // 3) },
		}, items),
	})
end

local function menuView(state: State, m: Menu): Node
	local items: { Node } = {}
	for j, i in m.shown do
		local e = m.entries[i]
		local open = state.path ~= nil and join(m.dir, e.name) == state.path
		table.insert(
			items,
			item(
				"e" .. j,
				if e.dir then e.name .. "/" else e.name,
				nil,
				if open then "•" else nil,
				{
					icon = if e.dir then "folder" elseif e.doc then "markdown" else "file",
					tone = if e.dir or e.doc then nil else "muted",
				}
			)
		)
	end
	local empty = if m.loading then "Reading…" elseif m.error then m.error :: string else "Nothing to show (. shows every file)"
	return ui.node("overlay", {
		key = "menu",
		anchor = "top",
		size = "lg",
		head = tilde(m.dir),
		meta = if m.filter ~= "" then "/" .. m.filter elseif m.all then "all files" else nil,
		actions = { outside = "close" },
	}, {
		ui.node("list", {
			key = "items",
			selected = MENU_LIST .. ".e" .. m.sel,
			filter = m.filter,
			empty = { ui.span(empty, if m.error then "error" else "muted") },
			max = { lines = listRows(state) },
		}, items),
	})
end

local function helpView(): Node
	local rows: { { Spans } } = {}
	for _, r in HELP do
		table.insert(rows, { { ui.span(r[1], "mono") }, { ui.span(r[2]) } })
	end
	return ui.node("overlay", {
		key = "help",
		size = "lg",
		modal = true,
		head = "joe-md keys",
		meta = "esc closes",
		actions = { outside = "close" },
	}, { ui.kv(rows) })
end

-- The block.

local function newState(cx: BlockCx): State
	return {
		cx = cx,
		stopped = false,
		path = nil,
		name = "joe-md",
		dir = cx.cwd or home(),
		src = "",
		doc = md.parse(""),
		est = {},
		estTotal = 0,
		estCols = cx.cols,
		problem = nil,
		top = 0,
		revealed = nil,
		anchors = {},
		chord = keys.chord(),
		focus = "doc",
		edit = nil,
		toc = false,
		tocAuto = false,
		tocSel = 0,
		tocFilter = "",
		literal = true,
		xscope = "repo",
		q = nil,
		matches = {},
		cur = 0,
		qseq = 0,
		xq = nil,
		results = {},
		rfiles = 0,
		rtrunc = false,
		rsel = 1,
		rshown = false,
		xseq = 0,
		xrunning = false,
		history = {},
		hpos = 1,
		menu = nil,
		help = false,
		msg = nil,
		tone = nil,
	}
end

local function listIndex(item: any, list: string, prefix: string): number?
	if type(item) ~= "string" or string.sub(item, 1, #list + 1) ~= list .. "." then
		return nil
	end
	local digits = string.match(string.sub(item, #list + 2), "^" .. prefix .. "(%d+)$")
	return if digits then tonumber(digits) else nil
end

local view: BlockDef<State> = {
	font = "sans",

	init = function(cx: BlockCx, args: { string }, saved: any): State
		local state = newState(cx)
		local path: string? = if args[1] and args[1] ~= "" then resolve(args[1], cx.cwd) else nil
		local line = tonumber(args[2])
		local q = if args[3] and args[3] ~= "" then args[3] else nil
		if args[4] == "regex" then
			state.literal = false
		end
		if type(saved) == "table" then
			if type(saved.path) == "string" then
				path = saved.path
			end
			if type(saved.line) == "number" then
				line = saved.line
			end
			if type(saved.q) == "string" then
				q = saved.q
			end
			if type(saved.literal) == "boolean" then
				state.literal = saved.literal
			end
			if saved.scope == "dir" or saved.scope == "repo" then
				state.xscope = saved.scope
			end
			state.toc = saved.toc == true
		end
		if path then
			load(state, path, line)
			if q then
				state.q = q
				runFile(state, line)
			end
		else
			openMenu(state, state.dir, nil)
		end
		poll(state)
		return state
	end,

	unmount = function(state: State, _cx: BlockCx)
		state.stopped = true
	end,

	title = function(state: State): string?
		return state.name
	end,

	view = function(state: State, _cx: BlockCx): BlockView
		if state.focus ~= "toc" then
			state.tocSel = md.headingAt(state.doc, topLine(state))
		end
		local layer: { Node } = {}
		if state.toc then
			table.insert(layer, tocView(state))
		end
		if state.rshown and #state.results > 0 then
			table.insert(layer, resultsView(state))
		end
		if state.menu then
			table.insert(layer, menuView(state, state.menu :: Menu))
		end
		if state.help then
			table.insert(layer, helpView())
		end
		return {
			main = ui.col({ docView(state) }),
			dock = ui.col({ dockView(state) }),
			layer = if #layer > 0 then ui.col(layer) else nil,
		}
	end,

	key = function(state: State, key: Key, _cx: BlockCx): boolean?
		local k = keys.name(key)
		local had = state.msg ~= nil
		state.msg = nil
		state.tone = nil
		local e = state.edit
		if e then
			keys.reset(state.chord)
			return editKey(state, e, k, key) or had
		end
		if state.focus == "help" then
			if k == "escape" or k == "q" or k == "f1" or k == "?" then
				state.help = false
				state.focus = "doc"
				return true
			elseif k == "j" or k == "down" then
				state.cx:frame({ { "scroll", "layer.help", "line-down" } })
			elseif k == "k" or k == "up" then
				state.cx:frame({ { "scroll", "layer.help", "line-up" } })
			end
			return had
		end
		if k == "escape" and keys.busy(state.chord) then
			keys.reset(state.chord)
			return true
		end
		local wasBusy = keys.busy(state.chord)
		local cmd, n = keys.feed(state.chord, k, MODE_PREFIXES[state.focus])
		if cmd == nil then
			return true
		end
		local handled
		if state.focus == "toc" then
			handled = tocKey(state, cmd, n)
		elseif state.focus == "results" then
			handled = resultsKey(state, cmd, n)
		elseif state.focus == "menu" then
			handled = menuKey(state, cmd, n)
		else
			handled = docKey(state, cmd, n)
		end
		return handled or had or wasBusy
	end,

	event = function(state: State, ev: UiEvent, _cx: BlockCx)
		if ev.ev == "scroll" and ev.id == DOC_ID then
			onScroll(state, ev.value)
		elseif (ev.ev == "select" or ev.ev == "activate") and ev.id == TOC_LIST then
			local i = listIndex(ev.item, TOC_LIST, "h")
			if i then
				tocGo(state, i)
				if ev.ev == "activate" then
					leaveToc(state)
				end
			end
		elseif (ev.ev == "select" or ev.ev == "activate") and ev.id == RESULTS_LIST then
			local i = listIndex(ev.item, RESULTS_LIST, "r")
			if i then
				state.rsel = i
				if ev.ev == "activate" then
					openResult(state, i, "tab")
				end
			end
		elseif (ev.ev == "select" or ev.ev == "activate") and ev.id == MENU_LIST and state.menu then
			local i = listIndex(ev.item, MENU_LIST, "e")
			if i then
				(state.menu :: Menu).sel = i
				if ev.ev == "activate" then
					menuOpen(state, "tab")
				end
			end
		elseif ev.ev == "action" and ev.act == "close" then
			if ev.id == "layer.menu" then
				closeMenu(state)
			elseif ev.id == "layer.help" then
				state.help = false
				state.focus = "doc"
			end
		end
	end,

	resize = function(state: State, _cols: number, _rows: number, _cx: BlockCx)
		estimate(state)
	end,

	save = function(state: State): any
		return {
			path = state.path or tern.json.null,
			line = topLine(state),
			q = state.q or tern.json.null,
			literal = state.literal,
			scope = state.xscope,
			toc = state.toc,
		}
	end,
}

tern.block.define("view", view)
