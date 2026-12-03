-- Destination displays of the Linz AG city bus (script API 0, docs/formats/bus-package-v0.md).
-- SPDX-License-Identifier: MIT
--
-- While the game sets a route (inputs "route.line", "route.destination"; event
-- "route.changed"), the displays show it: front and side "<line>  <destination>", rear the
-- line number. Without a route the driver picks an entry from MANUAL with the switch
-- "destination" (N), like on the on-board computer; a new route from the game replaces the
-- manual choice.

local MANUAL = {
	{ line = "38", destination = "Jäger im Tal" },
	{ line = "38", destination = "Rudolfstraße" },
	{ line = "", destination = "Sonderfahrt" },
	{ line = "", destination = "Betriebsfahrt" },
	{ line = "", destination = "" }, -- displays dark
}
local MAX_BYTES = 256 -- longest text a display output takes

local manual_index = 1
local shown_line, shown_destination -- route the displays were last updated for

-- Cuts s to at most MAX_BYTES bytes without splitting a UTF-8 sequence.
local function clip(s)
	if #s <= MAX_BYTES then
		return s
	end
	local cut = MAX_BYTES
	-- Step back while the first byte after the cut continues a sequence (10xxxxxx).
	while cut > 0 do
		local b = string.byte(s, cut + 1)
		if b < 0x80 or b >= 0xC0 then
			break
		end
		cut = cut - 1
	end
	return string.sub(s, 1, cut)
end

local function show(line, destination)
	local text = destination
	if line ~= "" and destination ~= "" then
		text = line .. "  " .. destination
	elseif line ~= "" then
		text = line
	end
	vehicle.set("display.front", clip(text))
	vehicle.set("display.side", clip(text))
	vehicle.set("display.rear", clip(line))
end

local function route()
	local line = vehicle.get("route.line")
	local destination = vehicle.get("route.destination")
	if type(line) ~= "string" then
		line = ""
	end
	if type(destination) ~= "string" then
		destination = ""
	end
	return line, destination
end

local function update()
	local line, destination = route()
	shown_line, shown_destination = line, destination
	if line == "" and destination == "" then
		local entry = MANUAL[manual_index]
		show(entry.line, entry.destination)
	else
		show(line, destination)
	end
end

function on_init()
	update()
end

-- The route inputs may change in the same tick as the "route.changed" event or after it;
-- catch up here so the displays never keep an old route.
function on_tick(dt)
	local line, destination = route()
	if line ~= shown_line or destination ~= shown_destination then
		manual_index = 1
		update()
	end
end

function on_event(name, value)
	if name == "route.changed" then
		manual_index = 1
		update()
	elseif name == "switch.destination" and value == true then
		local line, destination = route()
		if line == "" and destination == "" then
			manual_index = manual_index % #MANUAL + 1
			update()
		end
	end
end
