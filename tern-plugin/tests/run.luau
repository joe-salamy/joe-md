--!strict
-- Tests for the block's pure modules. Run from the repository root with the
-- `luau` CLI: `luau tern-plugin/tests/run.luau`.

local md = require("../lib/md")
local query = require("../lib/query")
local keys = require("../lib/keys")
local input = require("../lib/input")

local failed = 0
local function check(name: string, cond: boolean, detail: any?)
	if not cond then
		failed += 1
		print("FAIL " .. name .. (if detail ~= nil then ": " .. tostring(detail) else ""))
	end
end

local function eq(name: string, got: any, want: any)
	check(name, got == want, "got " .. tostring(got) .. ", want " .. tostring(want))
end

-- Blocks and their source lines.
do
	local src = table.concat({
		"---", -- 1
		"title: x", -- 2
		"---", -- 3
		"# Title #", -- 4
		"Intro line one", -- 5
		"line two", -- 6
		"", -- 7
		"```lua", -- 8
		"local a = 1", -- 9
		"", -- 10
		"print(a)", -- 11
		"```", -- 12
		"- item", -- 13
		"", -- 14
		"  more of item", -- 15
		"- second", -- 16
		"", -- 17
		"Setext", -- 18
		"------", -- 19
		"[ref]: https://example.com", -- 20
		"See [it][ref].", -- 21
		"", -- 22
		"***", -- 23
		"    indented code", -- 24
		"", -- 25
		"    more code", -- 26
		"", -- 27
		"> quote", -- 28
		"## Last ##", -- 29
	}, "\n") .. "\n"
	local doc = md.parse(src)
	local b = doc.blocks
	local spans = {}
	for _, x in b do
		table.insert(spans, x.first .. "-" .. x.last)
	end
	eq(
		"block spans",
		table.concat(spans, " "),
		"1-3 4-4 5-6 8-12 13-16 18-19 20-20 21-21 23-23 24-26 28-28 29-29"
	)
	eq("front matter as yaml", string.sub(b[1].text, 1, 7), "```yaml")
	eq("line count", doc.lines, 29)
	eq("headings", #doc.headings, 3)
	eq("atx title", doc.headings[1].title, "Title")
	eq("setext title", doc.headings[2].title, "Setext")
	eq("setext level", doc.headings[2].level, 2)
	eq("closing hashes", doc.headings[3].title, "Last")
	eq("heading block", doc.headings[3].block, #b)
	check("refs block", b[7].refs)
	eq("refs text", doc.refs, "[ref]: https://example.com")
	check("code flagged", b[4].code and b[10].code)
	eq("blockAt inside fence", md.blockAt(doc, 10), 4)
	eq("blockAt blank between", md.blockAt(doc, 7), 4)
	eq("blockAt past end", md.blockAt(doc, 99), #b)
	eq("headingAt", md.headingAt(doc, 20), 2)
	eq("headingAt before any", md.headingAt(doc, 1), 0)
end

-- Keys survive edits elsewhere; repeated blocks get distinct keys.
do
	local a = md.parse("# A\n\npara\n\npara\n\nend\n")
	local b = md.parse("# A changed\n\npara\n\npara\n\nend\n")
	check("duplicate keys differ", a.blocks[2].key ~= a.blocks[3].key)
	eq("unchanged block keeps key", b.blocks[4].key, a.blocks[4].key)
	check("changed block changes key", a.blocks[1].key ~= b.blocks[1].key)
end

-- A paragraph runs into a heading or fence without a blank line; CRLF lines.
do
	local doc = md.parse("text\r\n# H\r\nmore\r\n```\r\ncode\r\n```\r\n")
	eq("interrupted blocks", #doc.blocks, 4)
	eq("crlf heading", doc.headings[1].title, "H")
	local open = md.parse("```\nnever closed\n\nstill code")
	eq("unclosed fence runs to the end", #open.blocks, 1)
end

-- Plain text: one block per paragraph, as written.
do
	local doc = md.parse("# not a heading\n*keep*\n\nsecond\n", true)
	eq("plain blocks", #doc.blocks, 2)
	eq("plain headings", #doc.headings, 0)
	eq("plain text kept", doc.blocks[1].text, "# not a heading\n*keep*")
end

eq("plainTitle", md.plainTitle("The [**link**](x.md) and `code` <b>x</b>"), "The link and code x")
check("isDoc", md.isDoc("a/README.MD") and md.isDoc("n.txt") and not md.isDoc("a.go"))
eq("estimate wraps", md.estimate({
	key = "",
	text = string.rep("x", 100),
	first = 1,
	last = 1,
	heading = nil,
	refs = false,
	code = false,
}, 40), 4)

-- Queries.
eq("phrase", query.phrase("a.b c"), "a\\.b" .. query.MARKUP .. "[\\s\\x{a0}]+" .. query.MARKUP .. "c")
eq("phrase folds", query.phrase("don't"), "don['‘’‚‛ʼ′]t")
eq("phrase dash", query.phrase("a-b"), "a[\\-‐‑‒–—―−]b")
eq("regex as written", query.expr("  a|b ", false), "a|b")
local argv = query.rgArgs("x", true, true, { "." })
eq("folder glob", argv[7], "*.{md,markdown,mdown,mdwn,mkd,mkdn,mdx,mdtext,mdtxt,txt}")
eq("hidden files skipped", argv[9], "!.*")
eq("path last", argv[#argv], ".")
check("words", query.words("Session Lifecycle", "life sess") and not query.words("abc", "abd"))

do
	local fake = {
		type = "match",
		data = {
			path = { text = "./a.md" },
			lines = { text = "one fixed string\n" },
			line_number = 7,
			submatches = { { start = 4, ["end"] = 9 } },
		},
	}
	local hits = query.parseRg('{"type":"begin"}\n{"type":"match"}\n', function(_: string): any
		return fake
	end)
	eq("parseRg count", #hits, 1)
	eq("parseRg text", hits[1].text, "one fixed string")
	eq("parseRg submatch", hits[1].texts[1], "fixed")
	eq("parseRg line", hits[1].line, 7)
	local bad = query.parseRg('{"type":"match"}\n', function(_: string): any
		error("bad json")
	end)
	eq("parseRg skips bad json", #bad, 0)
end
-- Key names.
local function key(name: string, text: string?, mods: { [string]: boolean }?): keys.Key
	local m: { [string]: boolean } = mods or {}
	return {
		name = name,
		text = text,
		ctrl = m.ctrl == true,
		alt = m.alt == true,
		shift = m.shift == true,
		meta = m.meta == true,
	}
end
eq("shifted letter", keys.name(key("g", "G", { shift = true })), "G")
eq("ctrl letter", keys.name(key("d", nil, { ctrl = true })), "ctrl+d")
eq("alt digit", keys.name(key("1", "1", { alt = true })), "alt+1")
eq("space", keys.name(key("space", " ")), "space")
eq("shift tab", keys.name(key("tab", nil, { shift = true })), "shift+tab")
eq("question mark", keys.name(key("/", "?", { shift = true })), "?")

do
	local c = keys.chord()
	local p = { g = true, ["ctrl+w"] = true }
	local cmd, n = keys.feed(c, "4", p)
	check("count waits", cmd == nil)
	cmd, n = keys.feed(c, "2", p)
	cmd, n = keys.feed(c, "G", p)
	eq("count command", cmd, "G")
	eq("count value", n, 42)
	cmd = keys.feed(c, "g", p)
	check("prefix waits", cmd == nil and keys.busy(c))
	cmd, n = keys.feed(c, "g", p)
	eq("prefix command", cmd, "g g")
	eq("no count", n, nil)
	cmd = keys.feed(c, "0", p)
	eq("bare zero is a key", cmd, "0")
end

-- The text field.
do
	local f = input.new("héllo wörld")
	check("backspace at end", input.edit(f, "backspace", nil))
	eq("utf8 backspace", f.text, "héllo wörl")
	input.edit(f, "ctrl+w", nil)
	eq("delete word", f.text, "héllo ")
	input.edit(f, "home", nil)
	input.edit(f, "right", nil)
	input.edit(f, "right", nil)
	eq("caret over é", f.caret, 3)
	input.edit(f, "x", "x")
	eq("insert", f.text, "héxllo ")
	input.edit(f, "ctrl+k", nil)
	eq("kill to end", f.text, "héx")
	input.edit(f, "paste", "a\nb")
	eq("paste flattens newlines", f.text, "héxa b")
	input.edit(f, "alt+b", nil)
	eq("word left", f.caret, 6)
	input.edit(f, "alt+b", nil)
	eq("word left again", f.caret, 0)
	check("unknown key", not input.edit(f, "f5", nil))
end

if failed > 0 then
	error(failed .. " failed")
end
print("ok")
