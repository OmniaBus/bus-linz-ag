-- Test harness for the package scripts: a small stand-in for the game's script host
-- (script API 0, docs/formats/bus-package-v0.md in the omniabus repo).
-- SPDX-License-Identifier: MIT
--
-- It mirrors what the scripts can observe: each script in its own environment with only the
-- library functions the game's sandbox offers, declared outputs with type checks, timers,
-- events, an instruction budget per callback batch, and a simple model of the doors and the
-- kneeling suspension. It does not replace the game's own check (--check-package in CI).

local harness = {}

local BUDGET = 20000 -- instructions per callback batch, split evenly between the scripts
local LOAD_BUDGET = 200000 -- chunk + on_init, per script
local MAX_TIMERS = 32
local MAX_TEXT = 256
local KNEEL_MAX_SPEED = 1.4 -- m/s, the game ignores kneeling above this

-- --------------------------------------------------------------------------- definition

-- Reads the names the scripts depend on from vehicle.toml (no full TOML parser: one key
-- per line, as in this package).
function harness.read_definition(path)
	local def = { doors = {}, lights = {}, displays = {}, sounds = {}, switches = {}, scripts = {} }
	local section, item
	local in_files = false
	for line in io.lines(path) do
		line = line:gsub("%s*#.*$", "")
		local array = line:match("^%[%[([%w_.]+)%]%]$")
		local table_name = line:match("^%[([%w_.]+)%]$")
		if array then
			section, item = array, {}
			if def[array] then
				table.insert(def[array], item)
			end
		elseif table_name then
			section, item = table_name, nil
			if table_name == "suspension.kneeling" then
				def.kneeling = {}
				item = def.kneeling
			end
		elseif section == "scripts" and (line:match("^files%s*=") or in_files) then
			in_files = not line:match("%]%s*$")
			for file in line:gmatch('"([^"]+)"') do
				table.insert(def.scripts, file)
			end
		elseif item then
			local key, value = line:match("^([%w_]+)%s*=%s*(.-)%s*$")
			if key then
				local text = value:match('^"(.*)"$')
				item[key] = text or tonumber(value) or value
			end
		end
	end
	return def
end

-- --------------------------------------------------------------------------- sandbox

local function pick(source, names)
	local t = {}
	for name in names:gmatch("%S+") do
		t[name] = source[name]
	end
	return t
end

local safe_string = pick(string, "byte char format len lower pack packsize rep reverse sub unpack upper")
-- Only plain find: patterns are not available in the game.
safe_string.find = function(s, pattern, init, plain)
	if plain ~= true then
		error("string.find: only plain search (4th argument true) is available", 2)
	end
	return string.find(s, pattern, init, true)
end
local safe_table = pick(table, "concat insert move pack remove sort unpack")
local string_meta = getmetatable("")
local real_string_index = string_meta.__index

local function new_env(host)
	local env = pick(_G, "assert error getmetatable ipairs next pairs pcall rawequal rawget rawlen rawset select setmetatable tonumber tostring type xpcall _VERSION")
	env.math = pick(math, "abs ceil cos deg exp floor fmod huge log max maxinteger min mininteger modf pi rad random sin sqrt tan tointeger type ult")
	env.utf8 = pick(utf8, "char charpattern codepoint codes len offset")
	env.string = pick(safe_string, "byte char find format len lower pack packsize rep reverse sub unpack upper")
	env.table = pick(safe_table, "concat insert move pack remove sort unpack")
	env.print = function(...)
		local parts = {}
		for i = 1, select("#", ...) do
			parts[i] = tostring((select(i, ...)))
		end
		table.insert(host.log, table.concat(parts, "\t"))
	end
	env._G = env
	return env
end

-- --------------------------------------------------------------------------- host

local Host = {}
Host.__index = Host

function harness.new(package_dir)
	local def = harness.read_definition(package_dir .. "/vehicle.toml")
	local host = setmetatable({
		dir = package_dir,
		def = def,
		time = 0,
		log = {},
		outputs = {}, -- name -> value
		kinds = {}, -- output name -> "boolean" | "lamp" | "string"
		inputs = {
			speed = 0, engine_rpm = 600, gear = 0, selector = 0, throttle = 0, brake = 0,
			steering = 0, parking_brake = true, ["kneel.position"] = 0,
			["route.line"] = "", ["route.destination"] = "",
			["route.next_stop"] = "", ["route.next_stop_index"] = -1, ["route.at_stop"] = false,
		},
		scripts = {},
		history = {}, -- every vehicle.set: { time, name, value }
	}, Host)
	for _, door in ipairs(def.doors) do
		host.kinds["door." .. door.name] = "boolean"
		host.inputs["door." .. door.name .. ".position"] = 0
	end
	for _, light in ipairs(def.lights) do
		host.kinds["lamp." .. light.name] = "lamp"
	end
	for _, display in ipairs(def.displays) do
		host.kinds["display." .. display.name] = "string"
		host.outputs["display." .. display.name] = display.text or ""
	end
	for _, sound in ipairs(def.sounds) do
		host.kinds["sound." .. sound.name] = "boolean"
	end
	if def.kneeling then
		host.kinds.kneel = "boolean"
	end
	return host
end

function Host:check_output(name, value)
	local kind = self.kinds[name]
	if not kind then
		error("vehicle.set: undeclared output '" .. tostring(name) .. "'", 3)
	elseif kind == "boolean" and type(value) ~= "boolean" then
		error("vehicle.set: " .. name .. " needs a boolean", 3)
	elseif kind == "lamp" and (type(value) ~= "number" or value ~= value or value < 0 or value > 1) then
		error("vehicle.set: " .. name .. " needs a number 0..1", 3)
	elseif kind == "string" and (type(value) ~= "string" or #value > MAX_TEXT) then
		error("vehicle.set: " .. name .. " needs a string of at most " .. MAX_TEXT .. " bytes", 3)
	end
end

-- Starts a callback batch of a script (the tick with its timers, or one event): the script
-- gets its share of the vehicle's budget for everything it runs until the next batch.
function Host:begin_batch(script, budget)
	script.used = 0
	script.budget = budget or math.max(1000, math.floor(BUDGET / #self.def.scripts))
end

-- Runs fn under the script's batch budget with the sandboxed string metatable. Once the
-- budget is gone every further hook call fails again, so pcall cannot swallow it.
function Host:guarded(script, fn, ...)
	debug.sethook(function()
		script.used = script.used + 100
		if script.used > script.budget then
			error("instruction budget exceeded", 2)
		end
	end, "", 100)
	string_meta.__index = safe_string
	local ok, err = pcall(fn, ...)
	string_meta.__index = real_string_index
	debug.sethook()
	if not ok then
		error(script.path .. ": " .. tostring(err), 0)
	end
end

function Host:call(script, callback, ...)
	local fn = rawget(script.env, callback)
	if type(fn) == "function" then
		self:guarded(script, fn, ...)
	end
end

function Host:load_script(path)
	local file = assert(io.open(self.dir .. "/" .. path, "rb"))
	local source = file:read("a")
	file:close()
	local script = { path = path, timers = {}, timer_count = 0, timer_seq = 0 }
	local host = self
	script.env = new_env(self)
	script.env.vehicle = {
		get = function(name)
			if host.inputs[name] ~= nil then
				return host.inputs[name]
			end
			return host.outputs[name]
		end,
		set = function(name, value)
			host:check_output(name, value)
			host.outputs[name] = value
			table.insert(host.history, { time = host.time, name = name, value = value })
		end,
	}
	script.env.timer = {
		start = function(name, seconds, repeating)
			assert(type(name) == "string", "timer.start: name must be a string")
			assert(type(seconds) == "number" and seconds > 0 and seconds <= 86400, "timer.start: 0 < seconds <= 1 day")
			if not script.timers[name] then
				assert(script.timer_count < MAX_TIMERS, "timer.start: more than 32 timers")
				script.timer_count = script.timer_count + 1
			end
			script.timer_seq = script.timer_seq + 1
			script.timers[name] = {
				left = seconds, period = seconds, repeating = repeating == true, seq = script.timer_seq,
			}
		end,
		stop = function(name)
			if script.timers[name] then
				script.timers[name] = nil
				script.timer_count = script.timer_count - 1
			end
		end,
		active = function(name)
			return script.timers[name] ~= nil
		end,
	}
	script.env.omnia = { api = 0, time = function() return host.time end }
	local chunk, err = load(source, "@" .. path, "t", script.env)
	if not chunk then
		error(err, 0)
	end
	self:begin_batch(script, LOAD_BUDGET)
	self:guarded(script, function()
		chunk()
		local init = rawget(script.env, "on_init")
		if type(init) == "function" then
			init()
		end
	end)
	table.insert(self.scripts, script)
	return script
end

function Host:load_all()
	for _, path in ipairs(self.def.scripts) do
		self:load_script(path)
	end
	return self
end

function Host:event(name, value)
	for _, script in ipairs(self.scripts) do
		self:begin_batch(script)
		self:call(script, "on_event", name, value)
	end
end

-- A push switch: press and release.
function Host:press(switch)
	self:event("switch." .. switch, true)
	self:event("switch." .. switch, false)
end

-- Moves the doors and the kneeling suspension like the game does.
function Host:simulate(dt)
	for _, door in ipairs(self.def.doors) do
		local key = "door." .. door.name .. ".position"
		local target = self.outputs["door." .. door.name] and 1 or 0
		local p = self.inputs[key]
		if p < target then
			p = math.min(target, p + dt / door.open_time)
		elseif p > target then
			p = math.max(target, p - dt / door.close_time)
		end
		self.inputs[key] = p
	end
	if self.def.kneeling then
		local down = self.outputs.kneel == true and math.abs(self.inputs.speed) <= KNEEL_MAX_SPEED
		local p = self.inputs["kneel.position"]
		if down then
			p = math.min(1, p + dt / self.def.kneeling.lower_time)
		else
			p = math.max(0, p - dt / self.def.kneeling.raise_time)
		end
		self.inputs["kneel.position"] = p
	end
end

-- One physics tick: timers that expire, then on_tick.
function Host:tick(dt)
	self.time = self.time + dt
	self:simulate(dt)
	for _, script in ipairs(self.scripts) do
		self:begin_batch(script)
		local expired = {}
		for name, t in pairs(script.timers) do
			t.left = t.left - dt
			if t.left <= 1e-9 then
				table.insert(expired, name)
			end
		end
		-- Earliest expiry first, then in start order.
		table.sort(expired, function(a, b)
			local ta, tb = script.timers[a], script.timers[b]
			if ta.left ~= tb.left then
				return ta.left < tb.left
			end
			return ta.seq < tb.seq
		end)
		for _, name in ipairs(expired) do
			local t = script.timers[name]
			if not t then
				goto continue -- stopped by an earlier callback of this batch
			end
			if t.repeating then
				t.left = t.left + t.period
			else
				script.timers[name] = nil
				script.timer_count = script.timer_count - 1
			end
			self:call(script, "on_timer", name)
			::continue::
		end
		self:call(script, "on_tick", dt)
	end
end

function Host:run(seconds, dt)
	dt = dt or 1 / 120
	local steps = math.floor(seconds / dt + 0.5)
	for _ = 1, steps do
		self:tick(dt)
	end
end

function Host:get(name)
	if self.inputs[name] ~= nil then
		return self.inputs[name]
	end
	return self.outputs[name]
end

-- Values an output took since time t0 (in order, consecutive duplicates removed).
function Host:values_since(name, t0)
	local list = {}
	for _, h in ipairs(self.history) do
		if h.name == name and h.time >= t0 and list[#list] ~= h.value then
			table.insert(list, h.value)
		end
	end
	return list
end

return harness
