local Rankings = {}

local boards = { "wealth", "sales", "franchises", "produced", "workers", "raids" }

function Rankings.new(options)
	local live = {}
	local cached = {}
	local written = {}
	local refreshing = {}

	local function update(profile, workerScore, displayName)
		live[profile.userId] = {
			wealth = profile.wallet.money, sales = profile.stats.totalSales, franchises = profile.franchise.openedCount,
			produced = profile.stats.produced, workers = math.max(0, math.floor(workerScore)), raids = profile.stats.raids,
			name = displayName,
		}
	end

	local function flush(userId)
		local row = live[userId]
		if not row or not options.ordered then
			return true
		end
		local previous = written[userId] or {}
		written[userId] = previous
		for _, id in ipairs(boards) do
			local value = row[id]
			if previous[id] ~= value then
				if options.canWrite and not options.canWrite() then return false end
				local ok = options.ordered[id].set(tostring(userId), value)
				if not ok then return false end
				previous[id] = value
			end
		end
		return true
	end

	local function remove(userId)
		if options.ordered then
			live[userId], written[userId] = nil, nil
		end
	end

	local function get(id)
		if not table.find(boards, id) then
			return false, "BAD_REQUEST"
		end
		local now = options.clock()
		local existing = cached[id]
		if options.ordered and existing and now - existing.at < 30 then
			return true, existing.data
		end
		local entries = {}
		if options.ordered then
			if refreshing[id] then
				if existing then return true, existing.data end
				for _ = 1, 12 do
					task.wait(0.15)
					if cached[id] then return true, cached[id].data end
					if not refreshing[id] then break end
				end
				return false, "UNAVAILABLE"
			end
			refreshing[id] = true
			local ok, items = options.ordered[id].top(25)
			if not ok then
				refreshing[id] = nil
				if existing then
					return true, existing.data
				end
				return false, "UNAVAILABLE"
			end
			for _, item in ipairs(items) do
				local userId = tonumber(item.key)
				if userId then
					local localRow = live[userId]
					table.insert(entries, {
						userId = userId,
						displayName = if localRow then localRow.name else options.nameFor(userId),
						value = item.value,
					})
				end
			end
		else
			for userId, row in pairs(live) do
				table.insert(entries, { userId = userId, displayName = row.name, value = row[id] })
			end
			table.sort(entries, function(left, right)
				if left.value == right.value then
					return left.userId < right.userId
				end
				return left.value > right.value
			end)
			while #entries > 25 do
				table.remove(entries)
			end
		end
		for index, row in ipairs(entries) do
			row.rank = index
		end
		local data = { boardId = id, entries = entries }
		cached[id] = { at = options.clock(), data = data }
		refreshing[id] = nil
		return true, data
	end

	return { update = update, flush = flush, get = get, remove = remove }
end

return Rankings
