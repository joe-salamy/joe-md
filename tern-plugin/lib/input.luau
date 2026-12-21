--!strict
-- A one-line text field edited with joe-md's search-bar keys. The caret is a
-- byte offset that always sits on a character boundary. No Tern calls.

local M = {}

export type Field = { text: string, caret: number }

function M.new(text: string?): Field
	local t = text or ""
	return { text = t, caret = #t }
end

-- The offset of the character boundary before / after `at`.
local function prev(t: string, at: number): number
	if at <= 0 then
		return 0
	end
	local p = at
	repeat
		p -= 1
	until p <= 0 or bit32.band(string.byte(t, p + 1), 0xC0) ~= 0x80
	return p
end

local function nextB(t: string, at: number): number
	if at >= #t then
		return #t
	end
	local p = at + 1
	while p < #t and bit32.band(string.byte(t, p + 1), 0xC0) == 0x80 do
		p += 1
	end
	return p
end

local function isWord(t: string, at: number): boolean
	return string.find(string.sub(t, at + 1, at + 1), "[%w_\128-\255]") ~= nil
end

-- Word starts and ends as readline's alt+b / alt+f find them.
local function wordLeft(t: string, at: number): number
	local p = at
	while p > 0 and not isWord(t, prev(t, p)) do
		p = prev(t, p)
	end
	while p > 0 and isWord(t, prev(t, p)) do
		p = prev(t, p)
	end
	return p
end

local function wordRight(t: string, at: number): number
	local p = at
	while p < #t and not isWord(t, p) do
		p = nextB(t, p)
	end
	while p < #t and isWord(t, p) do
		p = nextB(t, p)
	end
	return p
end

local function insert(f: Field, s: string)
	s = string.gsub(s, "[\r\n\t]+", " ")
	f.text = string.sub(f.text, 1, f.caret) .. s .. string.sub(f.text, f.caret + 1)
	f.caret += #s
end

local function cut(f: Field, from: number, to: number)
	if from >= to then
		return
	end
	f.text = string.sub(f.text, 1, from) .. string.sub(f.text, to + 1)
	f.caret = from
end

--- Applies key `k` (named as keys.name does; `text` is what it types, a
--- paste's text for `paste`). Returns whether the key edits or moves in a field.
function M.edit(f: Field, k: string, text: string?): boolean
	local t, c = f.text, f.caret
	if k == "paste" then
		insert(f, text or "")
	elseif k == "backspace" or k == "ctrl+h" then
		cut(f, prev(t, c), c)
	elseif k == "delete" or k == "ctrl+d" then
		cut(f, c, nextB(t, c))
	elseif k == "left" then
		f.caret = prev(t, c)
	elseif k == "right" then
		f.caret = nextB(t, c)
	elseif k == "home" or k == "ctrl+a" then
		f.caret = 0
	elseif k == "end" or k == "ctrl+e" then
		f.caret = #t
	elseif k == "alt+b" then
		f.caret = wordLeft(t, c)
	elseif k == "alt+f" then
		f.caret = wordRight(t, c)
	elseif k == "ctrl+w" or k == "alt+backspace" then
		cut(f, wordLeft(t, c), c)
	elseif k == "ctrl+u" then
		cut(f, 0, c)
	elseif k == "ctrl+k" then
		cut(f, c, #t)
	elseif k == "space" then
		insert(f, " ")
	elseif text and utf8.len(k) == 1 and k == text then
		insert(f, text)
	else
		return false
	end
	return true
end

--- The text before and after the caret, for drawing it.
function M.split(f: Field): (string, string)
	return string.sub(f.text, 1, f.caret), string.sub(f.text, f.caret + 1)
end

return M
