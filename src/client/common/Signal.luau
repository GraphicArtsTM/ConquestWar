--!nonstrict
-- Minimal synchronous signal for client modules.

local Signal = {}
Signal.__index = Signal

function Signal.new()
	return setmetatable({ handlers = {} }, Signal)
end

function Signal:connect(fn)
	table.insert(self.handlers, fn)
	local handlers = self.handlers
	return {
		disconnect = function()
			local index = table.find(handlers, fn)
			if index then
				table.remove(handlers, index)
			end
		end,
	}
end

function Signal:fire(...)
	for _, fn in table.clone(self.handlers) do
		local ok, err = pcall(fn, ...)
		if not ok then
			warn("[GeneralsConquest] signal handler failed: " .. tostring(err))
		end
	end
end

return Signal
