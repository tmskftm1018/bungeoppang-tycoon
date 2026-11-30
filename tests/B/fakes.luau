-- A·C 의존성의 테스트 전용 모의 구현. 공용 계약 v2 시그니처를 따른다.
local Fakes = {}

local function deepCopy(value)
	if type(value) ~= "table" then
		return value
	end
	local out = {}
	for k, v in value do
		out[deepCopy(k)] = deepCopy(v)
	end
	return out
end
Fakes.deepCopy = deepCopy

function Fakes.vec(x, y, z)
	return { x = x, y = y or 0, z = z or 0 }
end

function Fakes.newEnv()
	local env = {
		unix = 1700000000,
		server = 1000,
		randoms = {},
		idCounter = 0,
		players = {},
		positions = {},
		alive = {},
		policy = {},
		ticks = {},
		warnings = {},
	}
	function env.unixNow()
		return env.unix
	end
	function env.serverNow()
		return env.server
	end
	-- 대기 큐가 비면 0.5
	function env.random()
		local v = table.remove(env.randoms, 1)
		if v == nil then
			return 0.5
		end
		return v
	end
	function env.newId()
		env.idCounter += 1
		return "id-" .. env.idCounter
	end
	function env.getPlayer(userId)
		return env.players[userId]
	end
	function env.getPosition(player)
		return env.positions[player.UserId]
	end
	function env.isAlive(player)
		return env.alive[player.UserId] ~= false
	end
	function env.distance(a, b)
		local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
		return math.sqrt(dx * dx + dy * dy + dz * dz)
	end
	function env.fetchPaidRandomRestricted(player)
		local r = env.policy[player.UserId]
		if r == nil then
			return true, false
		end
		return r.ok, r.restricted
	end
	function env.every(_interval, fn)
		table.insert(env.ticks, fn)
	end
	function env.spawn(fn, ...)
		fn(...)
	end
	function env.wait(seconds)
		env.server += seconds
		env.unix += math.floor(seconds)
	end
	function env.warn(...)
		table.insert(env.warnings, { ... })
	end
	function env.advance(seconds)
		env.server += seconds
		env.unix += math.floor(seconds)
	end
	function env.tick()
		for _, fn in env.ticks do
			fn()
		end
	end
	return env
end

function Fakes.profile(userId)
	return {
		schemaVersion = 1,
		userId = userId,
		wallet = { money = 100000, diamonds = 1000 },
		progression = { level = 5, xp = 0, houseLevel = 1 },
		recipes = { selectedId = "red_bean", permanentById = { red_bean = { level = 1 } }, temporaryById = {} },
		inventory = { materialsById = { flour = 50, red_bean_paste = 50 }, stockByRecipeId = {} },
		franchise = { openedCount = 0, protectionTickets = 0 },
		commerce = { entitlements = {}, paidLinkedMoney = 0 },
		stats = {},
		world = { balloonOwnedById = {}, balloonEquippedBySlot = {}, cosmetics = { ownedById = {}, appliedByTargetId = {} } },
	}
end

function Fakes.newCtx(env)
	local ctx = { data = {}, economy = {}, world = {}, growth = {} }
	local profiles, actions, catalogs, subs = {}, {}, {}, {}
	ctx._profiles = profiles
	ctx._actions = actions
	ctx._catalogs = catalogs
	ctx.pushes = {}
	ctx.published = {}
	ctx.queue = {}
	ctx.plots = {}
	ctx.transfers = {}
	ctx.transferCalls = {}
	ctx.transferScript = nil
	ctx.requestCounter = 0

	ctx.recipes = {
		red_bean = { id = "red_bean", tierId = "normal", labelKey = "recipe.red_bean", ingredientsById = { flour = 1, red_bean_paste = 1 } },
		custard = { id = "custard", tierId = "normal", labelKey = "recipe.custard", ingredientsById = { flour = 1, custard = 1 } },
		golden = { id = "golden", tierId = "mythic", labelKey = "recipe.golden", ingredientsById = { flour = 2 } },
	}
	ctx.materials = {
		flour = { id = "flour", labelKey = "material.flour", minRaidRemaining = 5 },
		red_bean_paste = { id = "red_bean_paste", labelKey = "material.red_bean_paste", minRaidRemaining = 5 },
		custard = { id = "custard", labelKey = "material.custard", minRaidRemaining = 5 },
	}
	ctx.limits = {
		materialPerId = 100,
		stockPerRecipe = 50,
		workerSlotIds = { "worker_1", "worker_2", "worker_3" },
		workerBagCapacity = 10,
		balloonSlotIds = {},
	}

	-- A: data
	function ctx.data.read(userId)
		local p = profiles[userId]
		return p and deepCopy(p) or nil
	end
	function ctx.data.mutate(userId, fn)
		local current = profiles[userId]
		if current == nil then
			return false, "NOT_READY"
		end
		local draft = deepCopy(current)
		local ok, result = fn(draft)
		if ok then
			profiles[userId] = draft
		end
		return ok, result
	end
	function ctx.data.transferMaterials(transferId, fromUserId, toUserId, materialId, amount, minRemaining)
		table.insert(ctx.transferCalls, {
			transferId = transferId,
			fromUserId = fromUserId,
			toUserId = toUserId,
			materialId = materialId,
			amount = amount,
			minRemaining = minRemaining,
		})
		if ctx.transferScript then
			local scripted = ctx.transferScript(transferId)
			if scripted then
				return scripted, nil
			end
		end
		local done = ctx.transfers[transferId]
		if done then
			return done.state, done.result
		end
		local from, to = profiles[fromUserId], profiles[toUserId]
		local record
		if from == nil or to == nil then
			record = { state = "rejected", result = "UNAVAILABLE" }
		else
			local have = from.inventory.materialsById[materialId] or 0
			local toHave = to.inventory.materialsById[materialId] or 0
			local quantity = math.min(amount, have - minRemaining, ctx.limits.materialPerId - toHave)
			if quantity <= 0 then
				record = { state = "rejected", result = "NOT_ENOUGH" }
			else
				from.inventory.materialsById[materialId] = have - quantity
				to.inventory.materialsById[materialId] = toHave + quantity
				record = { state = "applied", result = { materialId = materialId, quantity = quantity } }
			end
		end
		ctx.transfers[transferId] = record
		return record.state, record.result
	end

	-- A: economy
	function ctx.economy.getRecipe(id)
		return ctx.recipes[id]
	end
	function ctx.economy.getMaterial(id)
		return ctx.materials[id]
	end
	function ctx.economy.getLimits(_profile)
		return deepCopy(ctx.limits)
	end
	function ctx.economy.spendMoney(draft, amount, purpose)
		local money = draft.wallet.money
		local linked = draft.commerce.paidLinkedMoney or 0
		local available = purpose == "earnedOnly" and (money - linked) or money
		if available < amount then
			return false, "NOT_ENOUGH"
		end
		draft.wallet.money = money - amount
		draft.commerce.paidLinkedMoney = math.min(linked, draft.wallet.money)
		return true, nil
	end

	-- C: world
	function ctx.world.getPlotById(plotId)
		local plot = ctx.plots[plotId]
		return plot and deepCopy(plot) or nil
	end
	function ctx.world.getPlotForUser(userId)
		for _, plot in ctx.plots do
			if plot.ownerUserId == userId then
				return deepCopy(plot)
			end
		end
		return nil
	end
	function ctx.world.getBalloonEffects(_profile)
		return { arrivalMultiplier = 1, saleMultiplier = 1 }
	end

	-- A: 라우터·이벤트·전송
	function ctx.registerAction(name, handler)
		assert(actions[name] == nil, "duplicate action " .. name)
		actions[name] = handler
	end
	function ctx.registerCatalog(section, provider)
		assert(catalogs[section] == nil, "duplicate catalog " .. section)
		catalogs[section] = provider
	end
	function ctx.publish(name, data)
		table.insert(ctx.published, { name = name, data = data })
		table.insert(ctx.queue, { name = name, data = data })
	end
	function ctx.subscribe(name, handler)
		subs[name] = subs[name] or {}
		table.insert(subs[name], handler)
	end
	function ctx.flush()
		while #ctx.queue > 0 do
			local event = table.remove(ctx.queue, 1)
			for _, handler in subs[event.name] or {} do
				handler(event.data)
			end
		end
	end
	function ctx.push(player, topic, data)
		table.insert(ctx.pushes, { userId = player.UserId, topic = topic, data = deepCopy(data) })
	end
	function ctx.broadcast(topic, data)
		table.insert(ctx.pushes, { userId = "all", topic = topic, data = deepCopy(data) })
	end

	-- 테스트 도우미
	function ctx.call(player, action, payload)
		ctx.requestCounter += 1
		local handler = actions[action]
		assert(handler, "no handler " .. action)
		return handler(player, payload, "req-" .. ctx.requestCounter)
	end
	function ctx.addPlayer(userId)
		profiles[userId] = Fakes.profile(userId)
		local player = { UserId = userId, Name = "P" .. userId }
		env.players[userId] = player
		env.positions[userId] = Fakes.vec(0, 0, 0)
		return player
	end
	function ctx.removePlayer(userId)
		ctx.publish("ProfileClosing", { eventId = "close-" .. userId, userId = userId })
		ctx.flush()
		env.players[userId] = nil
		profiles[userId] = nil
	end
	function ctx.addPlot(plotId, ownerUserId, assignmentId)
		ctx.plots[plotId] = {
			plotId = plotId,
			ownerUserId = ownerUserId,
			assignmentId = assignmentId or ("assign-" .. plotId),
			recipeAnchor = Fakes.vec(0, 0, 0),
			materialAnchor = Fakes.vec(0, 0, 0),
			balloonSlotIds = {},
		}
	end
	function ctx.catalog(userId)
		return catalogs.growth(ctx.data.read(userId))
	end
	function ctx.pushesFor(userId, topic)
		local out = {}
		for _, p in ctx.pushes do
			if p.userId == userId and (topic == nil or p.topic == topic) then
				table.insert(out, p.data)
			end
		end
		return out
	end
	function ctx.publishedNamed(name)
		local out = {}
		for _, e in ctx.published do
			if e.name == name then
				table.insert(out, e.data)
			end
		end
		return out
	end

	return ctx
end

return Fakes
