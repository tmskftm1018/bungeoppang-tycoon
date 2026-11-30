local Maintenance = {}

function Maintenance.new(interval, spread, maxRunning)
	local entries = {}
	local running = 0
	local scheduler = {}

	function scheduler.add(key, slot, capacity, now)
		entries[key] = {
			key = key,
			due = now + 3 + (slot - 1) * spread / capacity,
			running = false,
		}
	end

	function scheduler.remove(key)
		entries[key] = nil
	end

	function scheduler.take(now)
		if running >= maxRunning then return nil end
		local nextEntry
		for _, entry in pairs(entries) do
			if not entry.running and entry.due <= now and (not nextEntry or entry.due < nextEntry.due) then
				nextEntry = entry
			end
		end
		if nextEntry then
			nextEntry.running = true
			nextEntry.due = now + interval
			running += 1
		end
		return nextEntry
	end

	function scheduler.finish(entry, ok, now)
		if not entry.running then return end
		entry.running = false
		running -= 1
		if entries[entry.key] == entry and not ok then
			entry.due = math.min(entry.due, now + 6)
		end
	end

	return scheduler
end

return Maintenance
