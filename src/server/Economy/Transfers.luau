local Transfers = {}

local function validId(value)
	return type(value) == "string" and #value > 0 and #value <= 48 and value:match("^[%w_.:%-]+$") ~= nil
end

local function integer(value, minimum, maximum)
	return type(value) == "number" and value >= minimum and value <= maximum and value % 1 == 0
end

function Transfers.new(options)
	local service, active = {}, {}
	local profiles = options.profiles

	local function readOrUpdate(id, fn)
		return options.journal.update(id, fn)
	end

	local function transition(id, oldStage, nextStage, reason)
		return readOrUpdate(id, function(record)
			if record and record.stage == oldStage then
				record.stage = nextStage
				record.reason = reason
			end
			return record
		end)
	end

	local function reserve(draft, id, entry)
		local marks = draft.internal.transferMarks
		if marks[id] then
			return true, marks[id].state
		end
		if options.materialSpace(draft, entry.materialId) < entry.quantity then
			marks[id] = { state = "noSpace" }
			return true, "noSpace"
		end
		marks[id] = { state = "reserved", materialId = entry.materialId, quantity = entry.quantity }
		return true, "reserved"
	end

	local function debit(draft, id, entry)
		local marks = draft.internal.transferMarks
		if marks[id] then
			return true, marks[id].state
		end
		local materials = draft.inventory.materialsById
		local old = materials[entry.materialId] or 0
		if old - entry.quantity < entry.minRemaining then
			marks[id] = { state = "short" }
			return true, "short"
		end
		materials[entry.materialId] = old - entry.quantity
		marks[id] = { state = "debited" }
		return true, "debited"
	end

	local function credit(draft, id, entry)
		local marks = draft.internal.transferMarks
		local mark = marks[id]
		if mark and mark.state == "credited" then
			return true
		end
		if not mark or mark.state ~= "reserved" then
			return false, "INTERNAL"
		end
		local materials = draft.inventory.materialsById
		materials[entry.materialId] = (materials[entry.materialId] or 0) + entry.quantity
		marks[id] = { state = "credited" }
		return true
	end

	local function cancelReservation(draft, id)
		local mark = draft.internal.transferMarks[id]
		if mark and (mark.state == "reserved" or mark.state == "cancelled") then
			draft.internal.transferMarks[id] = { state = "cancelled" }
			return true
		end
		return false, "INTERNAL"
	end

	local function advance(id, entry)
		for _ = 1, 6 do
			local stage = entry.stage
			if stage == "applied" or stage == "rejected" then
				options.queue.remove(id)
				if stage == "applied" then
					return "applied", { materialId = entry.materialId, quantity = entry.quantity }
				end
				return "rejected", entry.reason
			end

			local userId, change
			if stage == "intent" then
				userId, change = entry.toUserId, reserve
			elseif stage == "reserved" then
				userId, change = entry.fromUserId, debit
			elseif stage == "debited" then
				userId, change = entry.toUserId, credit
			elseif stage == "short" then
				userId, change = entry.toUserId, cancelReservation
			else
				return "pending", "UNAVAILABLE"
			end

			local ok, decision = profiles.durable(userId, function(draft)
				return change(draft, id, entry)
			end, true)
			if not ok then
				return "pending", decision
			end

			local nextStage, reason
			if stage == "intent" then
				nextStage = if decision == "noSpace" then "rejected" else "reserved"
				reason = if decision == "noSpace" then "NO_SPACE" else nil
			elseif stage == "reserved" then
				nextStage = if decision == "short" then "short" else "debited"
			elseif stage == "debited" then
				nextStage = "applied"
			else
				nextStage, reason = "rejected", "NOT_ENOUGH"
			end
			ok, entry = transition(id, stage, nextStage, reason)
			if not ok or not entry then
				return "pending", "UNAVAILABLE"
			end
		end
		return "pending", "UNAVAILABLE"
	end

	local function run(id, fn)
		if active[id] then
			return "pending", "NOT_READY"
		end
		active[id] = true
		local ok, state, value = pcall(fn)
		active[id] = nil
		if not ok then
			options.log("Transfer processing failed: " .. tostring(state))
			return "pending", "UNAVAILABLE"
		end
		return state, value
	end

	function service.transfer(id, fromUserId, toUserId, materialId, amount, minRemaining)
		if not options.enabled then
			return "rejected", "UNAVAILABLE"
		end
		local definition = type(materialId) == "string" and options.getMaterial(materialId)
		if not validId(id) or not definition
			or not integer(fromUserId, -9000000000000, 9000000000000)
			or not integer(toUserId, -9000000000000, 9000000000000)
			or fromUserId == toUserId or not integer(amount, 1, 1000) or not integer(minRemaining, 0, 1000000)
		then
			return "rejected", "BAD_REQUEST"
		end
		local minimum = math.max(minRemaining, definition.minRaidRemaining)
		return run(id, function()
			local bothPresent = profiles.isReady(fromUserId) and profiles.isReady(toUserId)
			local now = options.now()
			local ok, entry = readOrUpdate(id, function(existing)
				if existing or not bothPresent then
					return existing
				end
				return {
					fromUserId = fromUserId, toUserId = toUserId, materialId = materialId,
					quantity = amount, minRemaining = minimum, stage = "intent", at = now,
				}
			end)
			if not ok then
				return "pending", "UNAVAILABLE"
			end
			if not entry then
				return "rejected", "NOT_READY"
			end
			if entry.fromUserId ~= fromUserId or entry.toUserId ~= toUserId or entry.materialId ~= materialId
				or entry.quantity ~= amount or entry.minRemaining ~= minimum
			then
				return "rejected", "CONFLICT"
			end
			if entry.stage ~= "applied" and entry.stage ~= "rejected" and not options.queue.set(id, entry.at) then
				return "pending", "UNAVAILABLE"
			end
			return advance(id, entry)
		end)
	end

	function service.recover()
		if not options.enabled then
			return
		end
		local ok, rows = options.queue.top(12, true)
		if not ok then
			return
		end
		for _, row in ipairs(rows) do
			local id = row.key
			run(id, function()
				local found, entry = readOrUpdate(id, function(record)
					return record
				end)
				if found and entry then
					return advance(id, entry)
				end
				if found then
					options.queue.remove(id)
				end
				return "pending", "UNAVAILABLE"
			end)
		end
	end

	return service
end

return Transfers
