--!strict
-- Key names as joe-md spells them (`j`, `G`, `ctrl+d`, `alt+1`, `shift+tab`,
-- `space`, `f1`), and vim-style counts and prefixes. No Tern calls.

local M = {}

export type Key = { name: string, text: string?, ctrl: boolean, alt: boolean, shift: boolean, meta: boolean }

--- The name of a key press: the character it types when it types one and no
--- modifier other than shift is held, else the key's name after its modifiers.
function M.name(key: Key): string
	if key.name == "paste" then
		return "paste"
	end
	if key.ctrl or key.alt or key.meta then
		local mods = ""
		if key.ctrl then
			mods ..= "ctrl+"
		end
		if key.alt then
			mods ..= "alt+"
		end
		if key.meta then
			mods ..= "meta+"
		end
		return mods .. string.lower(key.name)
	end
	local text = key.text
	if text and text ~= "" and text ~= " " and utf8.len(text) == 1 and string.byte(text) >= 32 then
		return text
	end
	if key.name == " " then
		return "space"
	end
	if key.shift and #key.name > 1 then
		return "shift+" .. key.name
	end
	return key.name
end

export type Chord = {
	--- The digits typed so far.
	count: string,
	--- The prefix key waiting for its second key.
	pending: string?,
}

function M.chord(): Chord
	return { count = "", pending = nil }
end

--- Feeds key `k`. Returns nil while a count or prefix is still being typed;
--- else the command (`"j"`, or `"g g"` for a prefix and its key) and the count
--- typed before it (nil without one), and the chord starts over.
function M.feed(c: Chord, k: string, prefixes: { [string]: boolean }): (string?, number?)
	if c.pending == nil and string.match(k, "^%d$") and (k ~= "0" or c.count ~= "") then
		c.count ..= k
		return nil, nil
	end
	if c.pending == nil and prefixes[k] then
		c.pending = k
		return nil, nil
	end
	local cmd = if c.pending then c.pending .. " " .. k else k
	local n = tonumber(c.count)
	c.count = ""
	c.pending = nil
	return cmd, n
end

--- Whether a count or prefix is waiting.
function M.busy(c: Chord): boolean
	return c.count ~= "" or c.pending ~= nil
end

function M.reset(c: Chord)
	c.count = ""
	c.pending = nil
end

return M
