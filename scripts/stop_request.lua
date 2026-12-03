-- Stop request of the Linz AG city bus (script API 0, docs/formats/bus-package-v0.md).
-- SPDX-License-Identifier: MIT
--
-- A passenger presses a stop button (game event "passenger.stop_request"; until passengers
-- exist the switch "stop_request", B, stands in): the chime sounds once, the dashboard
-- telltale and the "Wagen hält" signs (lamp stop_sign) light up. The request is cleared
-- when the driver opens a door. Requests while a door is commanded open are ignored (the
-- bus is at the stop); while doors are still closing they count (a one-shot passenger event
-- must not get lost).

local DOOR_OUTPUTS = { "door.front", "door.middle", "door.rear" } -- set by doors.lua

local requested = false

local function set_request(on)
	requested = on
	local lamp = on and 1 or 0
	vehicle.set("lamp.stop_request", lamp)
	vehicle.set("lamp.stop_sign", lamp)
	vehicle.set("sound.stop_chime", on)
end

local function any_door_open()
	for _, signal in ipairs(DOOR_OUTPUTS) do
		if vehicle.get(signal) == true then
			return true
		end
	end
	return false
end

function on_init()
	set_request(false)
end

function on_event(name, value)
	if value ~= true then
		return
	end
	if (name == "passenger.stop_request" or name == "switch.stop_request")
		and not requested and not any_door_open() then
		set_request(true)
	end
end

function on_tick(dt)
	if requested and any_door_open() then
		set_request(false)
	end
end
