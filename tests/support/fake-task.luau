--!strict
-- Deterministic in-memory stand-in for src/OpenUI/lang/task.luau.
--
-- `spawn` runs immediately in a new thread (like @lune/task), `defer` queues until
-- `flush()`, and `delay` queues until `advance()` reaches its due time.

local FakeTask = {}
FakeTask.__index = FakeTask

local function pack(...: any): any
	return { n = select("#", ...), ... }
end

function FakeTask.new()
	local self: any = setmetatable({
		now = 0,
		seq = 0,
		deferred = {},
		delayed = {},
	}, FakeTask)
	-- The task API is called dot-style (task.spawn(fn)), matching @lune/task.
	self.spawn = function(fn: () -> (), ...: any)
		return self:_spawn(fn, ...)
	end
	self.defer = function(fn: () -> (), ...: any)
		return self:_defer(fn, ...)
	end
	self.delay = function(seconds: number, fn: () -> (), ...: any)
		return self:_delay(seconds, fn, ...)
	end
	self.cancel = function(handle: any)
		return self:_cancel(handle)
	end
	self.wait = function(seconds: number?)
		return self:_wait(seconds)
	end
	return self
end

function FakeTask:_spawn(fn: () -> (), ...: any)
	local co = coroutine.create(fn)
	local ok, err = coroutine.resume(co, ...)
	if not ok then
		error(err, 0)
	end
	return co
end

function FakeTask:_defer(fn: () -> (), ...: any)
	self.seq += 1
	table.insert(self.deferred, { callback = fn, args = pack(...), seq = self.seq })
end

function FakeTask:_delay(seconds: number, fn: () -> (), ...: any)
	self.seq += 1
	local handle = {
		cancelled = false,
		due = self.now + math.max(0, seconds),
		seq = self.seq,
		callback = fn,
		args = pack(...),
	}
	table.insert(self.delayed, handle)
	return handle
end

function FakeTask:_cancel(handle: any)
	if type(handle) == "table" then
		handle.cancelled = true
	end
end

function FakeTask:_wait(_seconds: number?)
	self:flush()
end

function FakeTask:flush()
	while #self.deferred > 0 do
		local queue = self.deferred
		self.deferred = {}
		for _, item in queue do
			item.callback(table.unpack(item.args, 1, item.args.n))
		end
	end
end

function FakeTask:advance(seconds: number)
	local target = self.now + seconds
	while true do
		local bestIndex: number? = nil
		local best: any = nil
		for i, handle in self.delayed do
			if not handle.cancelled and handle.due <= target then
				if
					best == nil
					or handle.due < best.due
					or (handle.due == best.due and handle.seq < best.seq)
				then
					best = handle
					bestIndex = i
				end
			end
		end
		if best == nil or bestIndex == nil then
			break
		end
		table.remove(self.delayed, bestIndex)
		self.now = best.due
		best.callback(table.unpack(best.args, 1, best.args.n))
		self:flush()
	end
	self.now = target
	self:flush()
end

return FakeTask
