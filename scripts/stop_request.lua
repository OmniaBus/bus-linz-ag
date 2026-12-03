-- Stop request of the Linz AG city bus (script API 0, docs/formats/bus-package-v0.md).
-- SPDX-License-Identifier: MIT
--
-- A passenger presses a stop button (game event "passenger.stop_request"; until passengers
-- exist the switch "stop_request", B, stands in): the chime sounds once, the "Wagen hält"
-- signs in the passenger area and the dashboard telltale light up. The request is cleared
-- when a door opens. Requests while a door is open are ignored (the bus is at a stop).

local DOORS = { "front", "middle", "rear" }

local requested = false

local function set_request(on)
	requested = on
	local lamp = on and 1 or 0
	vehicle.set("lamp.stop_request", lamp)
	vehicle.set("lamp.stop_sign", lamp)
	vehicle.set("sound.stop_chime", on)
end

local function any_door_open()
	for _, name in ipairs(DOORS) do
		if (vehicle.get("door." .. name .. ".position") or 0) > 0 then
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
