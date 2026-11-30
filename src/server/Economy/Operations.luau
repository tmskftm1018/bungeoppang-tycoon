local Operations = {}

local MAX_AMOUNT = 9000000000000

local function finite(value, fallback, minimum, maximum)
	if type(value) ~= "number" or value ~= value then
		return fallback
	end
	return math.clamp(value, minimum, maximum)
end

function Operations.spendMoney(draft, amount, purpose)
	if type(amount) ~= "number" or amount < 0 or amount > MAX_AMOUNT or amount % 1 ~= 0
		or (purpose ~= "standard" and purpose ~= "earnedOnly")
	then
		return false, "BAD_REQUEST"
	end
	local wallet = draft.wallet
	local paid = draft.commerce.paidLinkedMoney
	local balance = if purpose == "earnedOnly" then wallet.money - paid else wallet.money
	if balance < amount then
		return false, "NOT_ENOUGH"
	end
	wallet.money -= amount
	if purpose == "standard" then
		draft.commerce.paidLinkedMoney = math.max(0, paid - amount)
	end
	return true
end

function Operations.reservedIncoming(profile, materialId)
	local count = 0
	for _, marker in pairs(profile.internal.transferMarks) do
		if marker.state == "reserved" and marker.materialId == materialId then
			count += marker.quantity
		end
	end
	return count
end

function Operations.materialSpace(catalog, profile, materialId)
	local present = profile.inventory.materialsById[materialId] or 0
	return math.max(0, catalog.limits(profile).materialPerId - present - Operations.reservedIncoming(profile, materialId))
end

function Operations.recipeAccess(profile, recipeId, now)
	local permanent = profile.recipes.permanentById[recipeId]
	if permanent then
		return permanent.level
	end
	local record = profile.recipes.temporaryById[recipeId]
	if record and record.expiresAt > now then
		return 1
	end
	return nil
end

local function neededMaterial(catalog, profile, recipeId, materialMultiplier)
	local materials = profile.inventory.materialsById
	local cost = {}
	for id, base in pairs(catalog.recipes[recipeId].ingredientsById) do
		cost[id] = math.max(1, math.ceil(base * materialMultiplier))
	end
	for _, id in ipairs(catalog.materialIds) do
		if cost[id] and (materials[id] or 0) < cost[id] then
			return id, cost
		end
	end
	return nil, cost
end

local function addXp(profile, amount)
	local current = profile.progression
	local multiplier = if profile.commerce.entitlements.doubleXp then 2 else 1
	current.xp = math.min(MAX_AMOUNT, current.xp + amount * multiplier)
	current.level = math.max(current.level, math.min(1000, 1 + math.floor(math.sqrt(current.xp / 50))))
end

function Operations.describe(catalog, profile, now, serverTime, growth)
	local batch = profile.internal.batch
	if batch then
		return { status = "producing", activeRecipeId = batch.recipeId, batchEndsAt = serverTime + batch.remaining }
	end
	local recipeId = profile.recipes.selectedId
	if not recipeId or not catalog.recipes[recipeId] or not Operations.recipeAccess(profile, recipeId, now) then
		return { status = "idle" }
	end
	if (profile.inventory.stockByRecipeId[recipeId] or 0) >= catalog.limits(profile).stockPerRecipe then
		return { status = "stockFull", activeRecipeId = recipeId }
	end
	local materialId = neededMaterial(catalog, profile, recipeId, finite(growth.materialCostMultiplier, 1, 0.2, 4))
	if materialId then
		return { status = "materialsNeeded", activeRecipeId = recipeId, blockingMaterialId = materialId }
	end
	return { status = "idle", activeRecipeId = recipeId }
end

function Operations.advanceProduction(catalog, profile, elapsed, now, effects)
	local batch = profile.internal.batch
	local inventory = profile.inventory
	if batch then
		batch.remaining = math.max(0, batch.remaining - math.max(0, elapsed))
		if batch.remaining > 0 then
			return true, { step = "running" }
		end
		local recipeId = batch.recipeId
		profile.internal.batch = nil
		if not catalog.recipes[recipeId] then
			return true, { step = "reset" }
		end
		inventory.stockByRecipeId[recipeId] = (inventory.stockByRecipeId[recipeId] or 0) + 1
		profile.stats.produced = math.min(MAX_AMOUNT, profile.stats.produced + 1)
		addXp(profile, 3)
		return true, { step = "completed", recipeId = recipeId, quantity = 1 }
	end
	local recipeId = profile.recipes.selectedId
	local recipe = recipeId and catalog.recipes[recipeId]
	local recipeLevel = recipe and Operations.recipeAccess(profile, recipeId, now)
	if not recipeLevel or (inventory.stockByRecipeId[recipeId] or 0) >= catalog.limits(profile).stockPerRecipe then
		return false, "NOT_READY"
	end
	local blocking, ingredients = neededMaterial(catalog, profile, recipeId, finite(effects.materialCostMultiplier, 1, 0.2, 4))
	if blocking then
		return false, "NOT_ENOUGH"
	end
	for id, amount in pairs(ingredients) do
		inventory.materialsById[id] -= amount
	end
	local speed = finite(effects.productionMultiplier, 1, 0.25, 6)
	speed *= 1 + (profile.progression.houseLevel - 1) * 0.1 + (recipeLevel - 1) * 0.07
	profile.internal.batch = { recipeId = recipeId, remaining = math.max(0.75, recipe.seconds / speed) }
	return true, { step = "started", recipeId = recipeId }
end

function Operations.findStock(catalog, profile)
	local stock = profile.inventory.stockByRecipeId
	local selected = profile.recipes.selectedId
	if selected and catalog.recipes[selected] and (stock[selected] or 0) > 0 then
		return selected
	end
	for _, id in ipairs(catalog.recipeIds) do
		if (stock[id] or 0) > 0 then
			return id
		end
	end
	return nil
end

local function customer(catalog, profile, recipeId, weights, roll)
	local total, candidates = 0, {}
	local recipeIndex = table.find(catalog.recipeIds, recipeId) or 1
	for _, tier in ipairs(catalog.customerTiers) do
		if tier.house <= profile.progression.houseLevel and tier.recipe <= recipeIndex then
			local weight = tier.weight * finite(weights[tier.id], 1, 0, 10)
			total += weight
			table.insert(candidates, { tier = tier, threshold = total })
		end
	end
	for _, entry in ipairs(candidates) do
		if total * roll < entry.threshold then
			return entry.tier
		end
	end
	return catalog.customerTiers[1]
end

function Operations.sell(catalog, profile, recipeId, growth, balloon, rolls)
	local stock = profile.inventory.stockByRecipeId
	local count = stock[recipeId] or 0
	if count < 1 then
		return false, "NOT_READY"
	end
	local definition = catalog.recipes[recipeId]
	local tier = customer(catalog, profile, recipeId, growth.customerTierWeights or {}, rolls.customer)
	local quantity = math.min(count, tier.quantity)
	local owned = profile.recipes.permanentById[recipeId]
	local level = if owned then owned.level else 1
	local base = definition.price * quantity * (1 + (level - 1) * 0.12)
	local sale = base * tier.multiplier * finite(growth.saleMultiplier, 1, 0, 6) * finite(balloon.saleMultiplier, 1, 0, 4)
	if rolls.bonus < finite(growth.saleBonusChance, 0, 0, 1) then
		sale *= 1.25
	end
	local main = math.max(1, math.floor(sale))
	local franchise = math.floor(main * (profile.franchise.openedCount * 0.12))
	local gross = main + franchise
	local wallet = profile.wallet
	local earned = math.min(gross, MAX_AMOUNT - wallet.money)
	local paid = if profile.commerce.entitlements.doubleSales then math.min(gross, MAX_AMOUNT - wallet.money - earned) else 0
	stock[recipeId] = count - quantity
	wallet.money += earned + paid
	profile.commerce.paidLinkedMoney += paid
	profile.stats.totalSales = math.min(MAX_AMOUNT, profile.stats.totalSales + earned + paid)
	addXp(profile, quantity * 5)
	if rolls.rare < finite(growth.rareMaterialChance, 0, 0, 1) and Operations.materialSpace(catalog, profile, "rainbow_sugar") > 0 then
		local materials = profile.inventory.materialsById
		materials.rainbow_sugar = (materials.rainbow_sugar or 0) + 1
	end
	return true, { recipeId = recipeId, quantity = quantity, customerTierId = tier.id, mainRevenue = main, franchiseRevenue = franchise }
end

function Operations.arrivalSeconds(effects)
	return 4 / finite(effects.arrivalMultiplier, 1, 0.25, 5)
end

return Operations
