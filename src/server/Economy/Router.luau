local Router = {}

local REQUEST_LIMIT = 8
local REQUEST_BURST = 20
local MAX_IN_FLIGHT = 6
local MAX_REQUESTS_PER_SESSION = 10000

local function isId(value)
	return type(value) == "string" and #value > 0 and #value <= 64 and value:match("^[%w_.:%-]+$") ~= nil
end

local function encode(kind, value)
	if kind == "id" then
		return if isId(value) then value else nil
	elseif kind == "version" or kind == "quantity" then
		local maximum = if kind == "version" then 65535 else 1000
		return if type(value) == "number" and value >= 1 and value <= maximum and value % 1 == 0
			then tostring(value)
			else nil
	elseif kind == "boolean" then
		return if type(value) == "boolean" then tostring(value) else nil
	elseif kind == "currency" then
		return if value == "money" or value == "diamonds" then value else nil
	elseif kind == "raidKind" then
		return if value == "recipe" or value == "material" then value else nil
	elseif kind == "gearSlot" then
		return if value == "tool" or value == "gloves" then value else nil
	elseif kind == "idList" and type(value) == "table" then
		local length = #value
		if length < 1 or length > 12 then
			return nil
		end
		local count = 0
		for index, item in pairs(value) do
			if type(index) ~= "number" or index < 1 or index > length or index % 1 ~= 0 or not isId(item) then
				return nil
			end
			count += 1
		end
		return if count == length then table.concat(value, ",") else nil
	end
	return nil
end

local function result(action, requestId, ok, data, errorCode)
	return { action = action, requestId = requestId, ok = ok, data = data, errorCode = errorCode }
end

function Router.new(contract, options)
	local routing = {}
	local sessions = {}
	local compiledFields = {}

	for name, spec in pairs(contract.Actions) do
		local fields = {}
		for field in pairs(spec.fields) do
			table.insert(fields, field)
		end
		table.sort(fields)
		compiledFields[name] = fields
	end

	local function fingerprint(name, payload)
		if type(payload) ~= "table" then
			return nil
		end
		local spec = contract.Actions[name].fields
		for field in pairs(payload) do
			if spec[field] == nil then
				return nil
			end
		end
		local parts = {name}
		for _, field in ipairs(compiledFields[name]) do
			local encoded = encode(spec[field], payload[field])
			if encoded == nil then
				return nil
			end
			table.insert(parts, encoded)
		end
		return table.concat(parts, "|")
	end

	local function register(owner, name, handler)
		assert(contract.Actions[name] and contract.Actions[name].owner == owner, "Cannot register action: " .. tostring(name))
		assert(routing[name] == nil and type(handler) == "function", "Invalid action registration: " .. name)
		routing[name] = handler
	end

	local function dispatch(player, name, requestId, payload)
		if not isId(name) or not isId(requestId) then
			return
		end
		local now = options.clock()
		local userId = player.UserId
		local session = sessions[userId]
		if not session then
			session = { tokens = REQUEST_BURST, updatedAt = now, entries = {}, count = 0, inFlight = 0 }
			sessions[userId] = session
		end
		local tokens = math.min(REQUEST_BURST, session.tokens + math.max(0, now - session.updatedAt) * REQUEST_LIMIT)
		session.updatedAt = now
		if tokens < 1 then
			session.tokens = tokens
			return
		end
		session.tokens = tokens - 1

		local function send(reply)
			if sessions[userId] == session then
				options.send(player, contract.Topics.Result, reply)
			end
		end
		local function fail(code)
			send(result(name, requestId, false, nil, code))
		end
		if not contract.Actions[name] then
			fail("BAD_REQUEST")
			return
		end
		local key = fingerprint(name, payload)
		if not key then
			fail("BAD_REQUEST")
			return
		end
		local previous = session.entries[requestId]
		if previous then
			if previous.key ~= key then
				fail("CONFLICT")
				return
			elseif previous.reply then
				send(previous.reply)
				return
			elseif previous.running then
				fail("NOT_READY")
				return
			end
		end
		if name == "State.Get" and payload.contractVersion ~= contract.contractVersion then
			fail("PROTOCOL_MISMATCH")
			return
		end
		if not options.isReady(player) or not routing[name] or session.inFlight >= MAX_IN_FLIGHT then
			fail("NOT_READY")
			return
		end
		if not previous and session.count >= MAX_REQUESTS_PER_SESSION then
			fail("UNAVAILABLE")
			return
		end

		local entry = previous or { key = key }
		if not previous then
			session.entries[requestId] = entry
			session.count += 1
		end
		entry.running = true
		session.inFlight += 1
		local called, ok, data, errorCode = pcall(routing[name], player, payload, requestId)
		session.inFlight -= 1
		if not called then
			options.log("Action " .. name .. " failed: " .. tostring(ok))
			ok, data, errorCode = false, nil, "INTERNAL"
		elseif ok ~= true then
			ok, errorCode = false, if contract.Errors[errorCode] then errorCode else "INTERNAL"
		else
			errorCode = nil
		end
		entry.running = false
		local reply = result(name, requestId, ok, data, errorCode)
		if errorCode ~= "NOT_READY" and errorCode ~= "UNAVAILABLE" then
			entry.reply = reply
		end
		send(reply)
	end

	return {
		register = register,
		dispatch = dispatch,
		remove = function(userId)
			sessions[userId] = nil
		end,
	}
end

return Router
