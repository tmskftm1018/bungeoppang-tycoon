local Stores = {}

local function memoryRecords(copy)
	local records = {}
	return {
		update = function(key, fn)
			local nextValue = fn(copy(records[key]))
			if nextValue ~= nil then
				records[key] = copy(nextValue)
			end
			return true, copy(nextValue)
		end,
	}
end

local function memoryOrdered()
	local rows = {}
	return {
		set = function(key, value)
			rows[key] = value
			return true
		end,
		remove = function(key)
			rows[key] = nil
			return true
		end,
		top = function(limit, ascending)
			local items = {}
			for key, value in pairs(rows) do
				table.insert(items, { key = key, value = value })
			end
			table.sort(items, function(a, b)
				if a.value == b.value then
					return a.key < b.key
				end
				if ascending then
					return a.value < b.value
				end
				return a.value > b.value
			end)
			while #items > limit do
				table.remove(items)
			end
			return true, items
		end,
	}
end

function Stores.memory(copy)
	return { profiles = memoryRecords(copy), journal = memoryRecords(copy), queue = memoryOrdered() }
end

function Stores.roblox(dataStore, prefix, wait, log)
	local function retry(label, fn)
		local ok, value
		for attempt = 1, 3 do
			ok, value = pcall(fn)
			if ok then
				return true, value
			end
			if attempt < 3 then
				wait(attempt)
			end
		end
		log(label .. ": " .. tostring(value))
		return false, nil
	end

	local function records(suffix)
		local store = dataStore:GetDataStore(prefix .. "_" .. suffix)
		return {
			update = function(key, fn)
				return retry(suffix .. " update", function()
					return store:UpdateAsync(key, fn)
				end)
			end,
		}
	end

	local function ordered(suffix)
		local store = dataStore:GetOrderedDataStore(prefix .. "_" .. suffix)
		return {
			set = function(key, value)
				return retry(suffix .. " set", function()
					store:SetAsync(key, value)
				end)
			end,
			remove = function(key)
				return retry(suffix .. " remove", function()
					store:RemoveAsync(key)
				end)
			end,
			top = function(limit, ascending)
				return retry(suffix .. " read", function()
					return store:GetSortedAsync(ascending == true, limit):GetCurrentPage()
				end)
			end,
		}
	end

	local leaderboards = {}
	for _, name in ipairs({ "wealth", "sales", "franchises", "produced", "workers", "raids" }) do
		leaderboards[name] = ordered("rank_" .. name)
	end
	return { profiles = records("profile"), journal = records("journal"), queue = ordered("pending"), leaderboards = leaderboards }
end

return Stores
