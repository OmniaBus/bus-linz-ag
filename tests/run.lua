-- Tests of the package scripts. Run from the repository root: lua5.4 tests/run.lua
-- SPDX-License-Identifier: MIT

package.path = "tests/?.lua;" .. package.path
local harness = require("harness")

local failures, count = 0, 0

local function test(name, fn)
	count = count + 1
	local ok, err = xpcall(fn, debug.traceback)
	if ok then
		print("ok   " .. name)
	else
		failures = failures + 1
		print("FAIL " .. name .. "\n     " .. tostring(err))
	end
end

local function eq(actual, expected, what)
	if actual ~= expected then
		error(string.format("%s: expected %s, got %s", what or "value", tostring(expected), tostring(actual)), 2)
	end
end

local function bus()
	return harness.new("."):load_all()
end

local DOORS = { "front", "middle", "rear" }

-- ------------------------------------------------------------------------- definition

test("definition declares what the scripts use", function()
	local def = harness.read_definition("vehicle.toml")
	eq(#def.doors, 3, "doors")
	eq(#def.displays, 3, "displays")
	eq(#def.scripts, 4, "scripts")
	for _, display in ipairs(def.displays) do
		if display.kind ~= "rear" then
			eq(display.text, "38  Jäger im Tal", display.name .. " initial text matches the script")
		end
	end
	assert(def.kneeling, "[suspension.kneeling] missing")
	eq(def.kneeling.side, "right", "kneeling side")
end)

test("scripts load and survive every switch and game event", function()
	local b = bus()
	b:run(1)
	for _, switch in ipairs(b.def.switches) do
		b:press(switch.name)
		b:run(0.5)
	end
	b:event("passenger.stop_request", true)
	b:event("route.changed", "")
	b:event("service.doors_open", true)
	b:event("service.doors_close", true)
	b:run(2)
end)

-- ------------------------------------------------------------------------- doors

test("doors open only at a standstill", function()
	local b = bus()
	b.inputs.speed = 3
	b:press("doors")
	b:run(1)
	for _, d in ipairs(DOORS) do
		eq(b:get("door." .. d), false, d)
	end
	b.inputs.speed = 0.1
	b:press("doors")
	b:run(3)
	for _, d in ipairs(DOORS) do
		eq(b:get("door." .. d), true, d)
		eq(b:get("door." .. d .. ".position"), 1, d .. " position")
	end
	eq(b:get("lamp.door_open"), 1, "door_open telltale")
end)

test("closing warns with lamp and buzzer before the doors close", function()
	local b = bus()
	b:press("doors")
	b:run(3)
	local t0 = b.time
	b:press("doors")
	b:run(0.01)
	eq(b:get("sound.door_buzzer"), true, "buzzer on")
	eq(b:get("door.front"), true, "still open during the warning")
	b:run(1.3)
	eq(b:get("door.middle"), true, "still open after 1.3 s")
	local blink = b:values_since("lamp.door_warning", t0)
	assert(#blink >= 4, "warning lamp blinks (" .. #blink .. " changes)")
	b:run(0.5)
	for _, d in ipairs(DOORS) do
		eq(b:get("door." .. d), false, d .. " closed after the warning")
	end
	eq(b:get("sound.door_buzzer"), false, "buzzer off")
	eq(b:get("lamp.door_warning"), 0, "warning lamp off")
	eq(b:get("lamp.door_open"), 1, "telltale while the leaves move")
	b:run(3.5)
	eq(b:get("lamp.door_open"), 0, "telltale off when closed")
end)

test("pressing again during the warning keeps the doors open", function()
	local b = bus()
	b:press("doors")
	b:run(3)
	b:press("doors")
	b:run(0.5)
	b:press("doors")
	b:run(3)
	for _, d in ipairs(DOORS) do
		eq(b:get("door." .. d), true, d)
	end
	eq(b:get("sound.door_buzzer"), false, "buzzer off")
	eq(b:get("lamp.door_warning"), 0, "warning lamp off")
end)

test("door_front works door 1 alone", function()
	local b = bus()
	b:press("door_front")
	b:run(3)
	eq(b:get("door.front"), true, "front")
	eq(b:get("door.middle"), false, "middle")
	eq(b:get("door.rear"), false, "rear")
	-- "doors" now opens the others instead of closing door 1.
	b:press("doors")
	b:run(3)
	eq(b:get("door.middle"), true, "middle")
	-- door_front closes door 1 only.
	b:press("door_front")
	b:run(2)
	eq(b:get("door.front"), false, "front closed")
	eq(b:get("door.rear"), true, "rear stays open")
end)

test("door_front during a full closing warning reopens only door 1", function()
	local b = bus()
	b:press("doors")
	b:run(3)
	b:press("doors")
	b:run(0.3)
	b:press("door_front")
	b:run(2)
	eq(b:get("door.front"), true, "front kept open")
	eq(b:get("door.middle"), false, "middle closed")
	eq(b:get("door.rear"), false, "rear closed")
end)

test("a later press never extends the other doors' warning", function()
	local b = bus()
	b:press("doors")
	b:run(3)
	b:press("doors") -- all doors warn, close 1.5 s later
	b:run(0.3)
	b:press("door_front") -- keep door 1 open
	b:run(0.3)
	b:press("door_front") -- door 1 warns now (its own 1.5 s)
	b:run(0.95) -- 1.55 s after the first warning started
	eq(b:get("door.middle"), false, "middle closed on time")
	eq(b:get("door.rear"), false, "rear closed on time")
	eq(b:get("door.front"), true, "front still warning")
	eq(b:get("sound.door_buzzer"), true, "buzzer for door 1")
	b:run(0.6)
	eq(b:get("door.front"), false, "front closed after its warning")
	eq(b:get("sound.door_buzzer"), false, "buzzer off")
end)

test("the game's door requests work all doors", function()
	local b = bus()
	b:event("service.doors_close", true)
	b:run(0.5)
	eq(b:get("sound.door_buzzer"), false, "closing closed doors does nothing")
	b:event("service.doors_open", true)
	b:run(1)
	b:event("service.doors_open", true)
	b:run(3)
	for _, d in ipairs(DOORS) do
		eq(b:get("door." .. d), true, d .. " stays open on a second request")
	end
	b:event("service.doors_close", true)
	b:run(0.8)
	eq(b:get("sound.door_buzzer"), true, "warning")
	b:event("service.doors_close", true)
	b:run(0.8)
	for _, d in ipairs(DOORS) do
		eq(b:get("door." .. d), false, d .. " closed 1.5 s after the first request")
	end
end)

test("a door request during the closing warning keeps the doors open", function()
	local b = bus()
	b:event("service.doors_open", true)
	b:run(3)
	b:event("service.doors_close", true)
	b:run(0.5)
	b:event("service.doors_open", true)
	b:run(3)
	for _, d in ipairs(DOORS) do
		eq(b:get("door." .. d), true, d)
	end
	eq(b:get("sound.door_buzzer"), false, "buzzer off")
end)

test("door requests with only door 1 open", function()
	local b = bus()
	b:press("door_front")
	b:run(3)
	b:event("service.doors_open", true)
	b:run(3)
	for _, d in ipairs(DOORS) do
		eq(b:get("door." .. d), true, d .. " opens")
	end

	b = bus()
	b:press("door_front")
	b:run(3)
	b:event("service.doors_close", true)
	b:run(1)
	eq(b:get("door.front"), true, "front still warns")
	b:run(1)
	for _, d in ipairs(DOORS) do
		eq(b:get("door." .. d), false, d .. " closed")
	end
	eq(b:get("sound.door_buzzer"), false, "buzzer off")
end)

test("a door request while moving does not open", function()
	local b = bus()
	b.inputs.speed = 3
	b:event("service.doors_open", true)
	b:run(0.5)
	eq(b:get("door.front"), false, "front")
end)

-- ------------------------------------------------------------------------- kneeling

test("kneeling lowers at a standstill and rises again", function()
	local b = bus()
	b:press("kneel")
	b:run(2.5)
	eq(b:get("kneel"), true, "kneel")
	eq(b:get("kneel.position"), 1, "lowered")
	eq(b:get("lamp.kneel"), 1, "telltale steady when down")
	b:press("kneel")
	b:run(0.5)
	eq(b:get("kneel"), false, "raised")
	b:run(3)
	eq(b:get("kneel.position"), 0, "up")
	eq(b:get("lamp.kneel"), 0, "telltale off")
end)

test("no kneeling while moving", function()
	local b = bus()
	b.inputs.speed = 2
	b:press("kneel")
	b:run(1)
	eq(b:get("kneel"), false, "kneel")
end)

test("moving off with closed doors raises the bus", function()
	local b = bus()
	b:press("kneel")
	b:run(2.5)
	b.inputs.throttle = 0.3
	b:run(0.1)
	eq(b:get("kneel"), false, "raised on throttle")
end)

test("throttle with an open door keeps the bus lowered", function()
	local b = bus()
	b:press("doors")
	b:press("kneel")
	b:run(2.5)
	b.inputs.throttle = 0.3
	b:run(0.1)
	eq(b:get("kneel"), true, "still lowered")
end)

-- ------------------------------------------------------------------------- stop request

test("stop request lights the signs and chimes once", function()
	local b = bus()
	b.inputs.speed = 10
	b:run(0.1)
	local t0 = b.time
	b:press("stop_request")
	b:run(0.1)
	eq(b:get("lamp.stop_request"), 1, "telltale")
	eq(b:get("lamp.stop_sign"), 1, "Wagen hält")
	b:event("passenger.stop_request", true)
	b:run(0.1)
	local chime = b:values_since("sound.stop_chime", t0)
	eq(#chime, 1, "one chime")
	eq(chime[1], true, "chime")
end)

test("stop request clears when a door opens", function()
	local b = bus()
	b:event("passenger.stop_request", true)
	b:run(0.1)
	b:press("doors")
	b:run(0.2)
	eq(b:get("lamp.stop_request"), 0, "telltale")
	eq(b:get("lamp.stop_sign"), 0, "Wagen hält")
	eq(b:get("sound.stop_chime"), false, "chime reset")
	b:press("stop_request")
	b:run(0.1)
	eq(b:get("lamp.stop_request"), 0, "ignored while a door is open")
end)

test("stop request while the doors are still closing is kept", function()
	local b = bus()
	b:press("doors")
	b:run(3)
	b:press("doors")
	b:run(1.7) -- doors commanded closed, leaves still moving
	assert(b:get("door.front.position") > 0, "leaves still moving")
	b:event("passenger.stop_request", true)
	b:run(0.1)
	eq(b:get("lamp.stop_request"), 1, "request kept")
	b:run(4)
	eq(b:get("lamp.stop_request"), 1, "still requested after the doors closed")
end)

-- ------------------------------------------------------------------------- destination

test("destination shows line 38 without a route and cycles manually", function()
	local b = bus()
	eq(b:get("display.front"), "38  Jäger im Tal", "front")
	eq(b:get("display.side"), "38  Jäger im Tal", "side")
	eq(b:get("display.rear"), "38", "rear")
	b:press("destination")
	eq(b:get("display.front"), "38  Rudolfstraße", "second entry")
	b:press("destination")
	eq(b:get("display.front"), "Sonderfahrt", "special trip")
	eq(b:get("display.rear"), "", "rear without line")
	b:press("destination")
	b:press("destination")
	eq(b:get("display.front"), "", "dark")
	b:press("destination")
	eq(b:get("display.front"), "38  Jäger im Tal", "wraps around")
end)

test("destination follows the game's route", function()
	local b = bus()
	b:press("destination")
	b.inputs["route.line"] = "33"
	b.inputs["route.destination"] = "Pleschinger See"
	b:event("route.changed", "33")
	eq(b:get("display.front"), "33  Pleschinger See", "front")
	eq(b:get("display.rear"), "33", "rear")
	b:press("destination")
	eq(b:get("display.front"), "33  Pleschinger See", "switch ignored with a route")
	b.inputs["route.line"] = ""
	b.inputs["route.destination"] = ""
	b:event("route.changed", "")
	eq(b:get("display.front"), "38  Jäger im Tal", "back to the manual list")
end)

test("destination catches up when the route inputs change after the event", function()
	local b = bus()
	b:event("route.changed", "33") -- inputs not updated yet
	b.inputs["route.line"] = "33"
	b.inputs["route.destination"] = "Pleschinger See"
	b:run(0.02)
	eq(b:get("display.front"), "33  Pleschinger See", "front")
	eq(b:get("display.rear"), "33", "rear")
end)

test("long destinations are cut at a UTF-8 boundary", function()
	local b = bus()
	b.inputs["route.line"] = "38"
	b.inputs["route.destination"] = string.rep("ß", 200) -- 400 bytes
	b:event("route.changed", "38")
	local text = b:get("display.front")
	assert(#text <= 256, "at most 256 bytes")
	assert(utf8.len(text), "valid UTF-8")
end)

print(string.format("%d tests, %d failed", count, failures))
os.exit(failures == 0 and 0 or 1)
