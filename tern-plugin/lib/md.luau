--!strict
-- Markdown structure for the joe-md block, with no Tern calls so it can be
-- tested on its own: the source split into top-level blocks with the source
-- lines each came from, the headings, and estimates of rendered height.
--
-- Each block is drawn as its own `md` node, so the block list is what maps
-- source lines to the view: `{n}G`, the table of contents, search hits and
-- the line micro opens at all go through it.

local M = {}

export type Block = {
	--- Node key: a hash of the text plus its occurrence number, so an
	--- unchanged block keeps its node (and Tern its scroll anchoring) when the
	--- file is reloaded.
	key: string,
	--- What the node shows.
	text: string,
	--- Source lines, 1-based and inclusive.
	first: number,
	last: number,
	--- Index into `Doc.headings` when the block is a heading.
	heading: number?,
	--- Only link reference definitions: drawn by no node of its own.
	refs: boolean,
	--- A fenced or indented code block (estimated without wrapping).
	code: boolean,
}

export type Heading = {
	level: number,
	title: string,
	line: number,
	block: number,
}

export type Doc = {
	blocks: { Block },
	headings: { Heading },
	--- Every link reference definition, appended to each block that may use
	--- one, since each block is parsed alone.
	refs: string,
	--- Source line count.
	lines: number,
	--- A plain-text file: paragraphs drawn as written.
	plain: boolean,
}

--- The extensions read as markdown; `.txt` is shown as plain text.
M.MARKDOWN_EXTS = { "md", "markdown", "mdown", "mdwn", "mkd", "mkdn", "mdx", "mdtext", "mdtxt" }

local markdownSet: { [string]: boolean } = {}
for _, e in M.MARKDOWN_EXTS do
	markdownSet[e] = true
end

--- The lowercase extension of `path`, without the dot, or "".
function M.ext(path: string): string
	local e = string.match(path, "%.([^./]+)$")
	return if e then string.lower(e) else ""
end

function M.isMarkdown(path: string): boolean
	return markdownSet[M.ext(path)] == true
end

--- A file joe-md opens: markdown or `.txt`.
function M.isDoc(path: string): boolean
	local e = M.ext(path)
	return markdownSet[e] == true or e == "txt"
end

--- The source's lines, without their line endings.
function M.splitLines(src: string): { string }
	local out: { string } = {}
	local pos = 1
	local n = #src
	while pos <= n do
		local nl = string.find(src, "\n", pos, true)
		local line = string.sub(src, pos, (nl or n + 1) - 1)
		if string.byte(line, -1) == 13 then
			line = string.sub(line, 1, -2)
		end
		table.insert(out, line)
		if nl == nil then
			break
		end
		pos = nl + 1
	end
	return out
end

-- An unsigned 32-bit djb2 hash, as 8 hex digits.
function M.hash(s: string): string
	local h = 5381
	local n = #s
	local i = 1
	while i <= n do
		local j = math.min(i + 2047, n)
		for _, b in { string.byte(s, i, j) } do
			h = (h * 33 + b) % 4294967296
		end
		i = j + 1
	end
	return string.format("%08x", h)
end

local function blank(l: string): boolean
	return string.find(l, "%S") == nil
end

-- The fence a line opens: its character and length.
local function fenceOpen(l: string): (string?, number)
	local run = string.match(l, "^ ? ? ?(```+)") or string.match(l, "^ ? ? ?(~~~+)")
	if run == nil then
		return nil, 0
	end
	return string.sub(run, 1, 1), #run
end

local function fenceCloses(l: string, ch: string, n: number): boolean
	local run = if ch == "`" then string.match(l, "^%s*(`+)%s*$") else string.match(l, "^%s*(~+)%s*$")
	return run ~= nil and #run >= n
end

-- An ATX heading's level and title.
local function atx(l: string): (number?, string)
	local hashes, rest = string.match(l, "^ ? ? ?(#+)(.*)$")
	if hashes == nil or rest == nil or #hashes > 6 then
		return nil, ""
	end
	if rest ~= "" and string.find(rest, "^[ \t]") == nil then
		return nil, ""
	end
	local title = string.match(rest, "^%s*(.-)%s*$") or ""
	-- An optional closing run of #s, after a space.
	title = string.gsub(title, "%s+#+$", "")
	if string.match(title, "^#+$") then
		title = ""
	end
	return #hashes, title
end

local function thematic(l: string): boolean
	local s = string.gsub(l, "%s", "")
	if #s < 3 or string.find(l, "^    ") then
		return false
	end
	local c = string.sub(s, 1, 1)
	if c ~= "-" and c ~= "*" and c ~= "_" then
		return false
	end
	return string.find(s, "[^" .. (if c == "-" then "%-" else c) .. "]") == nil
end

local function listItem(l: string): boolean
	return string.find(l, "^%s*[-*+][ \t]") ~= nil
		or string.find(l, "^%s*[-*+]$") ~= nil
		or string.find(l, "^%s*%d+[.)][ \t]") ~= nil
		or string.find(l, "^%s*%d+[.)]$") ~= nil
end

local function indented(l: string, n: number): boolean
	if string.sub(l, 1, 1) == "\t" then
		return true
	end
	return string.find(l, "^" .. string.rep(" ", n)) ~= nil
end

local function refDef(l: string): boolean
	return string.find(l, "^ ? ? ?%[[^%]^][^%]]*%]:%s*%S") ~= nil
end

local function setextLevel(l: string): number?
	if string.find(l, "^ ? ? ?=+%s*$") then
		return 1
	elseif string.find(l, "^ ? ? ?%-+%s*$") then
		return 2
	end
	return nil
end

-- Inline markup stripped from a heading's title for the table of contents:
-- emphasis and code marks, links shown as their text, and HTML tags.
function M.plainTitle(t: string): string
	t = string.gsub(t, "!?%[([^%]]*)%]%([^)]*%)", "%1")
	t = string.gsub(t, "%[([^%]]*)%]%[[^%]]*%]", "%1")
	t = string.gsub(t, "<[^>]*>", "")
	t = string.gsub(t, "[*_`~]", "")
	t = string.match(t, "^%s*(.-)%s*$") or t
	return t
end

-- Where the list starting at line i ends: items, their nested content and
-- lazy continuation lines, and blank lines followed by more of the list.
local function listEnd(lines: { string }, i: number): number
	local n = #lines
	local last = i
	local j = i + 1
	local fence: string?, flen = nil, 0
	while j <= n do
		local l = lines[j]
		if fence then
			if fenceCloses(l, fence, flen) then
				fence = nil
			end
			last = j
			j += 1
		elseif blank(l) then
			local k = j + 1
			while k <= n and blank(lines[k]) do
				k += 1
			end
			if k > n or not (listItem(lines[k]) or indented(lines[k], 2)) then
				break
			end
			j = k
		else
			if not indented(l, 2) and not listItem(l) then
				-- A lazy continuation line, unless it starts a block of its own.
				if atx(l) or fenceOpen(l) or thematic(l) or string.find(l, "^>") then
					break
				end
			end
			local ch, len = fenceOpen(l)
			if ch then
				fence, flen = ch, len
			end
			last = j
			j += 1
		end
	end
	return last
end

local function plainDoc(lines: { string }): Doc
	local blocks: { Block } = {}
	local i = 1
	while i <= #lines do
		if blank(lines[i]) then
			i += 1
		else
			local j = i
			while j + 1 <= #lines and not blank(lines[j + 1]) do
				j += 1
			end
			table.insert(blocks, {
				key = "",
				text = table.concat(lines, "\n", i, j),
				first = i,
				last = j,
				heading = nil,
				refs = false,
				code = false,
			})
			i = j + 1
		end
	end
	return { blocks = blocks, headings = {}, refs = "", lines = #lines, plain = true }
end

local function keyBlocks(doc: Doc)
	local seen: { [string]: number } = {}
	for _, b in doc.blocks do
		local h = M.hash(b.text)
		local n = (seen[h] or 0) + 1
		seen[h] = n
		b.key = "b" .. h .. "_" .. n
	end
end

--- Splits `src` into top-level blocks. `plain` reads it as plain text, one
--- block per paragraph.
function M.parse(src: string, plain: boolean?): Doc
	local lines = M.splitLines(src)
	if plain then
		local doc = plainDoc(lines)
		keyBlocks(doc)
		return doc
	end
	local n = #lines
	local blocks: { Block } = {}
	local headings: { Heading } = {}
	local refs: { string } = {}

	local function add(first: number, last: number, text: string?, code: boolean?): Block
		local b: Block = {
			key = "",
			text = text or table.concat(lines, "\n", first, last),
			first = first,
			last = last,
			heading = nil,
			refs = false,
			code = code == true,
		}
		table.insert(blocks, b)
		return b
	end

	local function heading(b: Block, level: number, title: string)
		table.insert(headings, { level = level, title = M.plainTitle(title), line = b.first, block = #blocks })
		b.heading = #headings
	end

	local i = 1
	-- Front matter shows as a YAML code block.
	if n > 1 and lines[1] == "---" then
		for j = 2, n do
			if lines[j] == "---" or lines[j] == "..." then
				add(1, j, "```yaml\n" .. table.concat(lines, "\n", 2, j - 1) .. "\n```", true)
				i = j + 1
				break
			end
		end
	end

	while i <= n do
		local l = lines[i]
		if blank(l) then
			i += 1
			continue
		end
		local ch, len = fenceOpen(l)
		local level, title = atx(l)
		if ch then
			local j = i + 1
			while j <= n and not fenceCloses(lines[j], ch, len) do
				j += 1
			end
			j = math.min(j, n)
			add(i, j, nil, true)
			i = j + 1
		elseif level then
			heading(add(i, i), level, title)
			i += 1
		elseif refDef(l) then
			local j = i
			while j + 1 <= n and refDef(lines[j + 1]) do
				j += 1
			end
			local b = add(i, j)
			b.refs = true
			table.insert(refs, b.text)
			i = j + 1
		elseif thematic(l) then
			add(i, i)
			i += 1
		elseif listItem(l) then
			local j = listEnd(lines, i)
			add(i, j)
			i = j + 1
		elseif indented(l, 4) then
			local j = i
			while j + 1 <= n do
				local nx = lines[j + 1]
				if indented(nx, 4) then
					j += 1
				elseif blank(nx) then
					local k = j + 1
					while k <= n and blank(lines[k]) do
						k += 1
					end
					if k <= n and indented(lines[k], 4) then
						j = k
					else
						break
					end
				else
					break
				end
			end
			add(i, j, nil, true)
			i = j + 1
		else
			-- A paragraph, table, block quote or HTML block: up to a blank line,
			-- or a line that starts a block of its own; a setext underline ends it
			-- as a heading.
			local j = i
			local setext: number? = nil
			while j + 1 <= n do
				local nx = lines[j + 1]
				if blank(nx) or atx(nx) or fenceOpen(nx) then
					break
				end
				local s = setextLevel(nx)
				if s and string.find(l, "^ ? ? ?[|>]") == nil then
					setext = s
					j += 1
					break
				end
				if thematic(nx) then
					break
				end
				j += 1
			end
			local b = add(i, j)
			if setext then
				heading(b, setext, table.concat(lines, " ", i, j - 1))
			end
			i = j + 1
		end
	end

	local doc: Doc = { blocks = blocks, headings = headings, refs = table.concat(refs, "\n"), lines = n, plain = false }
	keyBlocks(doc)
	return doc
end

--- The index of the block holding source line `line`, or the first block after
--- it (the last block past the end); 0 for a document without blocks.
function M.blockAt(doc: Doc, line: number): number
	local blocks = doc.blocks
	local lo, hi = 1, #blocks
	if hi == 0 then
		return 0
	end
	if line > blocks[hi].last then
		return hi
	end
	while lo < hi do
		local mid = (lo + hi) // 2
		if blocks[mid].last < line then
			lo = mid + 1
		else
			hi = mid
		end
	end
	return lo
end

--- Rendered lines a block takes at `cols` characters a line, roughly, with
--- the gap after it.
function M.estimate(b: Block, cols: number): number
	local width = math.max(20, cols)
	local total = 1
	if b.heading then
		total += 1
	end
	local pos = 1
	local text = b.text
	while true do
		local nl = string.find(text, "\n", pos, true)
		local len = utf8.len(string.sub(text, pos, (nl or #text + 1) - 1)) or 0
		if b.code then
			total += 1
		else
			total += math.max(1, math.ceil(len / width))
		end
		if nl == nil then
			break
		end
		pos = nl + 1
	end
	return total
end

--- The heading the view is in: the last one at or above source line `line`
--- (0 when there is none).
function M.headingAt(doc: Doc, line: number): number
	local found = 0
	for i, h in doc.headings do
		if h.line <= line then
			found = i
		else
			break
		end
	end
	return found
end

return M
