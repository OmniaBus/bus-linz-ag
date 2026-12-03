-- Door control of the Linz AG city bus (script API 0, docs/formats/bus-package-v0.md).
-- SPDX-License-Identifier: MIT
--
-- Switch "doors" (O) opens all doors, switch "door_front" (P) only door 1 (quiet stops).
-- Doors open only at a standstill. Pressing a switch again while its doors are open starts
-- the closing warning: the door warning lamp blinks and the buzzer sounds for WARNING_TIME,
-- then the doors close. Pressing it during the warning stops the warning and keeps the doors
-- open (somebody is still boarding). "doors" while only door 1 is open opens the others.
-- The "door_open" telltale is lit while any door is not fully closed.

local GROUPS = {
	["switch.doors"] = { "front", "middle", "rear" },
	["switch.door_front"] = { "front" },
}
local ALL_DOORS = GROUPS["switch.doors"]
local MAX_OPEN_SPEED = 0.5 -- m/s
local WARNING_TIME = 1.5 -- s of warning before the doors start to close
local BLINK = 0.25 -- s, half period of the warning lamp

local POSITION = {} -- door name -> input signal name (built once, no garbage per tick)
for _, name in ipairs(ALL_DOORS) do
	POSITION[name] = "door." .. name .. ".position"
end

local is_open = {} -- door name -> commanded open
local closing = {} -- door name -> script time when it closes, while its warning runs
local blink_on = false

local function any(set)
	for _, name in ipairs(ALL_DOORS) do
		if set[name] then
			return true
		end
	end
	return false
end

local function set_door(name, open)
	is_open[name] = open
	vehicle.set("door." .. name, open)
end

local function update_warning()
	if any(closing) then
		if not timer.active("blink") then
			blink_on = true
			timer.start("blink", BLINK, true)
			vehicle.set("lamp.door_warning", 1)
			vehicle.set("sound.door_buzzer", true)
		end
	else
		timer.stop("blink")
		blink_on = false
		vehicle.set("lamp.door_warning", 0)
		vehicle.set("sound.door_buzzer", false)
	end
end

-- All doors of the group that are open (or warning) — closing or cancelling acts on these.
local function open_doors(group)
	local list = {}
	for _, name in ipairs(group) do
		if is_open[name] then
			list[#list + 1] = name
		end
	end
	return list
end

local function press(event)
	local group = GROUPS[event]
	local open_list = open_doors(group)
	local all_open = #open_list == #group

	if not all_open and math.abs(vehicle.get("speed") or 0) < MAX_OPEN_SPEED then
		-- Open the closed doors of the group; doors already warning stay open.
		for _, name in ipairs(group) do
			closing[name] = nil
			if not is_open[name] then
				set_door(name, true)
			end
		end
	elseif #open_list > 0 then
		local warning = false
		for _, name in ipairs(open_list) do
			warning = warning or closing[name] ~= nil
		end
		if warning then
			-- Second press during the warning: keep the doors open.
			for _, name in ipairs(open_list) do
				closing[name] = nil
			end
		else
			-- Each door keeps its own deadline: a later press never extends a running warning.
			local deadline = omnia.time() + WARNING_TIME
			for _, name in ipairs(open_list) do
				closing[name] = deadline
			end
		end
	end
	update_warning()
end

function on_init()
	for _, name in ipairs(ALL_DOORS) do
		set_door(name, false)
	end
	update_warning()
end

function on_event(name, pressed)
	if pressed == true and GROUPS[name] then
		press(name)
	end
end

function on_timer(name)
	if name == "blink" then
		blink_on = not blink_on
		vehicle.set("lamp.door_warning", blink_on and 1 or 0)
	end
end

function on_tick(dt)
	local now = omnia.time()
	local closed_any = false
	for _, name in ipairs(ALL_DOORS) do
		if closing[name] and now >= closing[name] then
			closing[name] = nil
			set_door(name, false)
			closed_any = true
		end
	end
	if closed_any then
		update_warning()
	end

	local any_open = false
	for _, name in ipairs(ALL_DOORS) do
		if (vehicle.get(POSITION[name]) or 0) > 0 then
			any_open = true
		end
	end
	vehicle.set("lamp.door_open", any_open and 1 or 0)
end
