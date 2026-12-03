-- Kneeling of the Linz AG city bus (script API 0, docs/formats/bus-package-v0.md).
-- SPDX-License-Identifier: MIT
--
-- Switch "kneel" (K) lowers the door side at a standstill; pressing it again raises the bus.
-- The bus also rises by itself when the driver moves off (throttle pressed with all doors
-- closed) — the game raises it anyway above 1.4 m/s. The "kneel" telltale is lit while the
-- bus is not fully up and blinks while it is moving up or down.

local MAX_SPEED = 0.5 -- m/s, kneeling is requested only below this
local MOVE_OFF_THROTTLE = 0.05 -- pedal travel that counts as moving off
local BLINK = 0.4 -- s, half period of the telltale while the body moves
local DOOR_POSITIONS = { "door.front.position", "door.middle.position", "door.rear.position" }

local kneel = false
local blink_on = false

local function request(down)
	kneel = down
	vehicle.set("kneel", down)
end

local function doors_closed()
	for _, signal in ipairs(DOOR_POSITIONS) do
		if (vehicle.get(signal) or 0) > 0 then
			return false
		end
	end
	return true
end

function on_init()
	request(false)
	timer.start("blink", BLINK, true)
end

function on_event(name, pressed)
	if name ~= "switch.kneel" or pressed ~= true then
		return
	end
	if kneel then
		request(false)
	elseif math.abs(vehicle.get("speed") or 0) < MAX_SPEED then
		request(true)
	end
end

function on_timer(name)
	if name == "blink" then
		blink_on = not blink_on
	end
end

function on_tick(dt)
	if kneel then
		local speed = math.abs(vehicle.get("speed") or 0)
		local throttle = vehicle.get("throttle") or 0
		if speed >= MAX_SPEED or (throttle > MOVE_OFF_THROTTLE and doors_closed()) then
			request(false)
		end
	end

	local position = vehicle.get("kneel.position") or 0
	local lamp = 0
	if kneel and position >= 1 then
		lamp = 1 -- fully lowered
	elseif kneel or position > 0 then
		lamp = blink_on and 1 or 0 -- lowering or rising
	end
	vehicle.set("lamp.kneel", lamp)
end
