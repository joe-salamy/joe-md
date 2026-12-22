--!strict
-- Search queries for the joe-md block, as joe-md's Go search package builds
-- them: a literal query is one phrase that tolerates inline markup and
-- typographic look-alikes between and inside its words; a regex query goes
-- to ripgrep as written. No Tern calls, so it can be tested on its own.

local md = require("./md")

local M = {}

--- Inline markup that may sit next to the spaces of a phrase: emphasis and
--- code marks, link brackets and targets, and HTML tags.
M.MARKUP = "(?:[*_~`]|\\[|\\]\\([^)]*\\)|\\]|<[^>]*>)*"

-- Characters a phrase treats as the same: typographic quotes and dashes stand
-- in for the ' " and - people type.
local FOLDS = { "'‘’‚‛ʼ′", "\"“”„‟″", "-‐‑‒–—―−" }

-- Go's regexp.QuoteMeta set.
local META: { [string]: boolean } = {}
for c in string.gmatch("\\.+*?()|[]{}^$", ".") do
	META[c] = true
end

local foldOf: { [string]: string } = {}
for _, set in FOLDS do
	for _, c in utf8.codes(set) do
		foldOf[utf8.char(c)] = set
	end
end

local function foldClass(set: string): string
	local parts: { string } = { "[" }
	for _, c in utf8.codes(set) do
		local ch = utf8.char(c)
		if ch == "-" then
			table.insert(parts, "\\-")
		else
			table.insert(parts, ch)
		end
	end
	table.insert(parts, "]")
	return table.concat(parts)
end

--- The regex for literal phrase `q`: its words, quoted, with any whitespace
--- between them (a no-break space included) and markup allowed on either side.
function M.phrase(q: string): string
	local words: { string } = {}
	for w in string.gmatch(q, "%S+") do
		local b: { string } = {}
		for _, c in utf8.codes(w) do
			local ch = utf8.char(c)
			local set = foldOf[ch]
			if set then
				table.insert(b, foldClass(set))
			elseif META[ch] then
				table.insert(b, "\\" .. ch)
			else
				table.insert(b, ch)
			end
		end
		table.insert(words, table.concat(b))
	end
	return table.concat(words, M.MARKUP .. "[\\s\\x{a0}]+" .. M.MARKUP)
end

--- The query trimmed: a literal phrase ignores the spaces at its ends.
function M.term(q: string): string
	return string.match(q, "^%s*(.-)%s*$") or ""
end

--- What ripgrep runs for the query.
function M.expr(q: string, literal: boolean): string
	local t = M.term(q)
	return if literal then M.phrase(t) else t
end

--- ripgrep's arguments: case ignored, ignored files searched (the file menu
--- lists them), and for a folder only the files joe-md reads, extensions in any
--- case. `paths` are searched relative to the process's working directory.
function M.rgArgs(q: string, literal: boolean, folder: boolean, paths: { string }): { string }
	local argv = { "rg", "-i", "--no-ignore", "--json" }
	if folder then
		local exts = table.clone(md.MARKDOWN_EXTS)
		table.insert(exts, "txt")
		table.insert(argv, "--glob-case-insensitive")
		table.insert(argv, "-g")
		table.insert(argv, "*.{" .. table.concat(exts, ",") .. "}")
		-- That glob also brings back the hidden files it matches.
		table.insert(argv, "-g")
		table.insert(argv, "!.*")
	end
	table.insert(argv, "--")
	table.insert(argv, M.expr(q, literal))
	for _, p in paths do
		table.insert(argv, p)
	end
	return argv
end

export type Hit = {
	--- As ripgrep printed it (relative to its working directory for a folder).
	path: string,
	line: number,
	--- The matched line, without its line ending.
	text: string,
	--- The text of each match on the line.
	texts: { string },
}

--- The matches in `rg --json` output; `decode` is a JSON decoder. Lines whose
--- path or text is not UTF-8 (ripgrep sends those as base64) are skipped.
function M.parseRg(out: string, decode: (string) -> any): { Hit }
	local hits: { Hit } = {}
	for line in string.gmatch(out, "[^\n]+") do
		if string.find(line, '"type":"match"', 1, true) then
			local ok, msg = pcall(decode, line)
			if ok and type(msg) == "table" and msg.type == "match" and type(msg.data) == "table" then
				local d = msg.data
				local path = type(d.path) == "table" and d.path.text
				local text = type(d.lines) == "table" and d.lines.text
				if type(path) == "string" and type(text) == "string" and type(d.line_number) == "number" then
					text = string.gsub(text, "[\r\n]+$", "")
					local texts: { string } = {}
					if type(d.submatches) == "table" then
						for _, s in d.submatches do
							if type(s) == "table" and type(s.start) == "number" and type(s["end"]) == "number" then
								local piece = string.sub(text, s.start + 1, math.min(s["end"], #text))
								if piece ~= "" then
									table.insert(texts, piece)
								end
							end
						end
					end
					table.insert(hits, { path = path, line = d.line_number, text = text, texts = texts })
				end
			end
		end
	end
	return hits
end

--- ripgrep's error, flattened to its first lines.
function M.rgError(stderr: string): string
	local parts: { string } = {}
	for l in string.gmatch(stderr, "[^\n]+") do
		l = string.match(l, "^%s*(.-)%s*$") or l
		if l ~= "" and string.sub(l, 1, 1) ~= "^" then
			table.insert(parts, l)
		end
		if #parts == 3 then
			break
		end
	end
	return table.concat(parts, " ")
end

--- Every space-separated word of `filter` appears in `name`, ignoring case.
function M.words(name: string, filter: string): boolean
	local lower = string.lower(name)
	for w in string.gmatch(string.lower(filter), "%S+") do
		if string.find(lower, w, 1, true) == nil then
			return false
		end
	end
	return true
end

return M
