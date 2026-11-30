local Profile = {}

local function copy(value)
	if type(value) ~= "table" then
		return value
	end
	local result = {}
	for key, item in pairs(value) do
		result[key] = copy(item)
	end
	return result
end

Profile.copy = copy

local function defaultData(userId)
	return {
		schemaVersion = 1,
		userId = userId,
		wallet = { money = 100, diamonds = 0 },
		progression = { level = 1, xp = 0, houseLevel = 1 },
		recipes = { selectedId = "red_bean", permanentById = { red_bean = { level = 1 } }, temporaryById = {} },
		inventory = { materialsById = { flour = 6, red_bean_paste = 6 }, stockByRecipeId = {} },
		franchise = { openedCount = 0, protectionTickets = 0, paidProtectionTickets = 0 },
		commerce = { entitlements = {}, paidLinkedMoney = 0, paidLinkedDiamonds = 0 },
		stats = { totalSales = 0, totalSold = 0, produced = 0, raids = 0 },
		growth = {
			securityLevel = 1, workersByUid = {}, equippedBySlot = {}, discoveredWorkerIds = {},
			luckLevel = 0, raidUpgrades = {}, raidEquippedBySlot = {}, questProgress = {},
		},
		world = { balloonOwnedById = {}, balloonEquippedBySlot = {}, cosmetics = { ownedById = {}, appliedByTargetId = {} } },
		internal = { receipts = {}, franchiseAttempts = {}, transferMarks = {}, raidEvents = {}, materialCreditById = {} },
	}
end

local function number(value, fallback, minimum, maximum)
	if type(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then
		return fallback
	end
	return math.clamp(math.floor(value), minimum, maximum)
end

Profile.MAX_AMOUNT = 9000000000000

local function fill(target, template)
	for key, value in pairs(template) do
		if type(target[key]) ~= type(value) then
			target[key] = copy(value)
		elseif type(value) == "table" then
			fill(target[key], value)
		end
	end
end

local function countMap(source)
	local result = {}
	for key, value in pairs(source) do
		if type(key) == "string" then
			local quantity = number(value, 0, 0, Profile.MAX_AMOUNT)
			if quantity > 0 then
				result[key] = quantity
			end
		end
	end
	return result
end

function Profile.migrate(data, userId)
	if data == nil then
		return defaultData(userId)
	end
	if type(data) ~= "table" or (data.userId ~= nil and data.userId ~= userId)
		or (data.schemaVersion ~= nil and (type(data.schemaVersion) ~= "number" or data.schemaVersion > 1))
	then
		return nil
	end

	local result = copy(data)
	local defaults = defaultData(userId)
	-- Seed inventory and ownership only for new profiles. Missing legacy maps start empty.
	defaults.inventory.materialsById = {}
	defaults.recipes.permanentById = {}
	defaults.recipes.selectedId = nil
	defaults.wallet.money = 0
	fill(result, defaults)
	result.schemaVersion = 1
	result.userId = userId
	result.wallet.money = number(result.wallet.money, 0, 0, Profile.MAX_AMOUNT)
	result.wallet.diamonds = number(result.wallet.diamonds, 0, 0, Profile.MAX_AMOUNT)
	result.commerce.paidLinkedMoney = number(result.commerce.paidLinkedMoney, 0, 0, result.wallet.money)
	result.commerce.paidLinkedDiamonds = number(result.commerce.paidLinkedDiamonds, 0, 0, result.wallet.diamonds)
	result.progression.level = number(result.progression.level, 1, 1, 1000)
	result.progression.xp = number(result.progression.xp, 0, 0, Profile.MAX_AMOUNT)
	result.progression.houseLevel = number(result.progression.houseLevel, 1, 1, 8)
	result.franchise.openedCount = number(result.franchise.openedCount, 0, 0, 7)
	result.franchise.protectionTickets = number(result.franchise.protectionTickets, 0, 0, Profile.MAX_AMOUNT)
	result.franchise.paidProtectionTickets = number(result.franchise.paidProtectionTickets, 0, 0, result.franchise.protectionTickets)
	for id, credit in pairs(result.internal.materialCreditById) do
		if type(id) ~= "string" or type(credit) ~= "number" or credit ~= credit or credit < 0 or credit > 1 then
			result.internal.materialCreditById[id] = nil
		end
	end
	for key in pairs(defaults.stats) do
		result.stats[key] = number(result.stats[key], 0, 0, Profile.MAX_AMOUNT)
	end
	result.inventory.materialsById = countMap(result.inventory.materialsById)
	result.inventory.stockByRecipeId = countMap(result.inventory.stockByRecipeId)
	for recipeId, record in pairs(result.recipes.permanentById) do
		if type(recipeId) ~= "string" or type(record) ~= "table" then
			result.recipes.permanentById[recipeId] = nil
		else
			record.level = number(record.level, 1, 1, 10)
		end
	end
	for recipeId, record in pairs(result.recipes.temporaryById) do
		if type(recipeId) ~= "string" or type(record) ~= "table" or number(record.expiresAt, 0, 0, Profile.MAX_AMOUNT) == 0 then
			result.recipes.temporaryById[recipeId] = nil
		else
			record.expiresAt = math.floor(record.expiresAt)
		end
	end
	if type(result.recipes.selectedId) ~= "string" then
		result.recipes.selectedId = nil
	end
	local batch = result.internal.batch
	if type(batch) ~= "table" or type(batch.recipeId) ~= "string"
		or type(batch.remaining) ~= "number" or batch.remaining ~= batch.remaining or batch.remaining > 3600
	then
		result.internal.batch = nil
	elseif batch then
		batch.remaining = math.max(0, batch.remaining)
		batch.quantity = number(batch.quantity, 1, 1, 4)
	end
	return result
end

function Profile.evaluate(draft, fn)
	local thread = coroutine.create(fn)
	local called, ok, result = coroutine.resume(thread, draft)
	if coroutine.status(thread) ~= "dead" then
		coroutine.close(thread)
		return false, "INTERNAL"
	end
	if not called or type(ok) ~= "boolean" then
		return false, "INTERNAL"
	end
	return ok, result
end

return Profile
