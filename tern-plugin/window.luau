--!strict
-- The window half. Markdown files opened from the Files pane, the palette, a
-- link or the system open in the joe-md block, unless the command "Toggle
-- joe-md for markdown opens" turned that off. It also follows the joe-md://
-- links the block opens for what only a window can do: open another joe-md
-- block, start micro in a split, and run Tern's tab and pane actions.

local md = require("./lib/md")

local KIND = "joe-md.view"
-- The kv key of the switch; absent means on.
local ROUTE_KEY = "route_markdown"

local function enabled(): boolean
	return tern.kv.get(ROUTE_KEY) ~= false
end

tern.command({
	id = "toggle_route",
	title = "Toggle joe-md for markdown opens",
	icon = "markdown",
	run = function(cx: WindowCx)
		local on = not enabled()
		tern.kv.set(ROUTE_KEY, on)
		if on then
			cx:toast("success", "Markdown files open in joe-md", "From the Files pane, the palette and links")
		else
			cx:toast("info", "Markdown files open in the editor", "Open with › joe-md still works")
		end
	end,
})

-- Opens a person made; `tern open` (EDITOR) and drops keep Tern's editor.
local ORIGINS: { [string]: boolean } = { files = true, palette = true, link = true, system = true }
-- Placements the block can take; a preview or in-place open stays Tern's.
local PLACES: { [string]: boolean } = { default = true, beside = true, below = true, tab = true }

tern.route.open(function(req: OpenRequest, _cx: WindowCx): RouteDecision?
	if not enabled() or not ORIGINS[req.origin] or not PLACES[req.how] or not md.isMarkdown(req.path) then
		return nil
	end
	local args = { req.path }
	if req.line then
		table.insert(args, tostring(req.line))
	end
	return { block = KIND, args = args }
end)

local function unpct(s: string): string
	return (string.gsub(s, "%%(%x%x)", function(h: string): string
		return string.char(tonumber(h, 16) :: number)
	end))
end

-- A joe-md:// link's verb and parameters.
local function parse(url: string): (string?, { [string]: string })
	local verb, qs = string.match(url, "^joe%-md://([%a_]+)%??(.*)$")
	local params: { [string]: string } = {}
	if verb == nil then
		return nil, params
	end
	for k, v in string.gmatch(if qs then qs else "", "([^&=]+)=([^&]*)") do
		if k and v then
			params[k] = unpct(v)
		end
	end
	return verb, params
end

-- A word for a POSIX or fish command line: single quotes, with each quote
-- closed, escaped and reopened.
local function quote(s: string): string
	return "'" .. string.gsub(s, "'", "'\\''") .. "'"
end

-- The actions the block asks for. A link in a document could name any
-- action, so only these run.
local ACTIONS: { [string]: boolean } = {
	next_tab = true,
	previous_tab = true,
	move_tab_left = true,
	move_tab_right = true,
	close_tab = true,
	reopen_closed_tab = true,
	close_pane = true,
	next_pane = true,
	previous_pane = true,
	equalize = true,
	grow_pane = true,
	shrink_pane = true,
	["focus_pane:left"] = true,
	["focus_pane:right"] = true,
	["focus_pane:up"] = true,
	["focus_pane:down"] = true,
}

local HOWS: { [string]: How } = { tab = "tab", beside = "beside", below = "below" }

tern.route.link(function(l: LinkRequest, cx: WindowCx): RouteDecision?
	local verb, p = parse(l.url)
	if verb == nil then
		return nil
	end
	if verb == "open" and p.path and string.sub(p.path, 1, 1) == "/" then
		local line = tonumber(p.line)
		local args = { p.path, if line then tostring(math.floor(line)) else "", p.q or "", p.lit or "" }
		cx:new_block(KIND, args, HOWS[p.how or ""] or "tab")
	elseif verb == "edit" and p.path and string.sub(p.path, 1, 1) == "/" then
		local line = math.max(1, math.floor(tonumber(p.line) or 1))
		local pane = tonumber(p.pane) or l.pane
		local dir = string.match(p.path, "^(.*)/[^/]*$")
		local command = "micro +" .. line .. " " .. quote(p.path) .. "; exit"
		if pane then
			cx.layout:split(pane, "down", { cwd = if dir == "" then "/" else dir, command = command })
		else
			cx.hosts:terminal(nil, { cwd = dir, command = command })
		end
	elseif verb == "action" and p.name then
		local name = p.name :: string
		if ACTIONS[name] or string.match(name, "^goto_tab:%d+$") then
			for _ = 1, math.clamp(math.floor(tonumber(p.n) or 1), 1, 50) do
				cx:action(name)
			end
		else
			cx:toast("warning", "joe-md: unknown action", name)
		end
	else
		cx:toast("warning", "joe-md: link not understood", l.url)
	end
	return { handled = true }
end)
