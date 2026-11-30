local Catalog = {}

Catalog.materials = {
	flour = { price = 2, minRaidRemaining = 4 },
	red_bean_paste = { price = 3, minRaidRemaining = 4 },
	custard = { price = 5, minRaidRemaining = 3 },
	sweet_potato = { price = 10, minRaidRemaining = 2 },
	chocolate = { price = 20, minRaidRemaining = 2 },
	pizza_filling = { price = 45, minRaidRemaining = 2 },
	rainbow_sugar = { price = 80, minRaidRemaining = 1 },
	gold_flakes = { price = 160, minRaidRemaining = 1 },
	star_dust = { price = 650, minRaidRemaining = 1 },
}
Catalog.materialIds = {
	"flour", "red_bean_paste", "custard", "sweet_potato", "chocolate", "pizza_filling", "rainbow_sugar",
	"gold_flakes", "star_dust",
}
Catalog.recipeIds = { "red_bean", "custard", "sweet_potato", "chocolate", "pizza", "rainbow", "golden", "space" }
Catalog.recipes = {
	red_bean = { tierId = "normal", price = 10, seconds = 3, unlockCost = 0, house = 1, ingredientsById = { flour = 1, red_bean_paste = 1 } },
	custard = { tierId = "normal", price = 20, seconds = 4, unlockCost = 90, house = 1, ingredientsById = { flour = 1, custard = 1 } },
	sweet_potato = { tierId = "rare", price = 50, seconds = 5, unlockCost = 350, house = 2, ingredientsById = { flour = 1, sweet_potato = 1 } },
	chocolate = { tierId = "rare", price = 100, seconds = 6, unlockCost = 850, house = 3, ingredientsById = { flour = 1, chocolate = 1 } },
	pizza = { tierId = "epic", price = 250, seconds = 7, unlockCost = 2500, house = 4, ingredientsById = { flour = 2, pizza_filling = 1 } },
	rainbow = { tierId = "legendary", price = 500, seconds = 8, unlockCost = 7000, house = 5, ingredientsById = { flour = 2, rainbow_sugar = 1 } },
	golden = { tierId = "mythic", price = 1000, seconds = 9, unlockCost = 22000, house = 6, ingredientsById = { flour = 2, gold_flakes = 1 } },
	space = { tierId = "hidden", price = 5000, seconds = 12, unlockCost = 90000, house = 8, ingredientsById = { flour = 3, star_dust = 1 } },
}
Catalog.houseCosts = { 0, 200, 900, 2600, 7500, 21000, 60000, 145000 }
Catalog.houseNames = { "길거리 노점", "작은 포장마차", "붕어빵 전문점", "대형 붕어빵 매장", "복합 음식점", "붕어빵 공장", "프랜차이즈 본사", "글로벌 기업" }
Catalog.productionLines = { 1, 1, 2, 2, 3, 3, 4, 4 }
Catalog.customerTiers = {
	{ id = "normal", house = 1, recipe = 1, weight = 100, quantity = 1, multiplier = 1 },
	{ id = "good", house = 2, recipe = 2, weight = 25, quantity = 2, multiplier = 1.1 },
	{ id = "vip", house = 3, recipe = 3, weight = 9, quantity = 3, multiplier = 1.4 },
	{ id = "legendary", house = 5, recipe = 5, weight = 3, quantity = 4, multiplier = 1.7 },
	{ id = "hidden", house = 7, recipe = 7, weight = 0.4, quantity = 5, multiplier = 2.1 },
}
Catalog.franchises = {
	{ cost = 550, chance = 0.85, house = 2, level = 2, recipeId = "custard", workers = 1 },
	{ cost = 1700, chance = 0.82, house = 3, level = 3, recipeId = "sweet_potato", workers = 1 },
	{ cost = 4900, chance = 0.79, house = 4, level = 4, recipeId = "chocolate", workers = 2 },
	{ cost = 14000, chance = 0.76, house = 5, level = 6, recipeId = "pizza", workers = 2 },
	{ cost = 37000, chance = 0.73, house = 6, level = 8, recipeId = "rainbow", workers = 3 },
	{ cost = 95000, chance = 0.70, house = 7, level = 10, recipeId = "golden", workers = 3 },
	{ cost = 230000, chance = 0.68, house = 8, level = 12, recipeId = "space", workers = 4 },
}

Catalog.passItems = {
	{ id = "double_sales", entitlement = "doubleSales" }, { id = "double_xp", entitlement = "doubleXp" },
	{ id = "extra_worker_slot", entitlement = "extraWorkerSlot" }, { id = "extra_storage", entitlement = "extraStorage" },
	{ id = "vip", entitlement = "vip" },
}
Catalog.productItems = {
	{ id = "diamonds_small", diamonds = 50 },
	{ id = "protection_ticket_pack", protectionTickets = 3, needsProtectionApproval = true },
	{ id = "shop_skin_winter", cosmeticId = "shop_skin_winter" },
	{ id = "worker_skin_winter", cosmeticId = "worker_skin_winter" },
	{ id = "machine_skin_winter", cosmeticId = "machine_skin_winter" },
	{ id = "balloon_skin_winter", cosmeticId = "balloon_skin_winter" },
}
Catalog.protectionMoneyPrice = 200
Catalog.protectionDiamondPrice = 10
Catalog.franchiseTitles = { [4] = "지역 대표 점주", [6] = "가맹사업 본부장", [7] = "붕어빵 프랜차이즈 CEO" }
Catalog.extraWorkerSlotCosts = { 700, 2800, 9000 }

local function indexedSlots(prefix, count)
	local slots = {}
	for index = 1, count do
		slots[index] = prefix .. tostring(index)
	end
	return slots
end

function Catalog.limits(profile)
	local level = profile.progression.houseLevel
	local perks = profile.commerce.entitlements
	local extra = (if perks.extraStorage then 1.5 else 1) * (if perks.vip then 1.15 else 1)
	local extraSlots = math.clamp(math.floor(tonumber(profile.growth.extraWorkerSlots) or 0), 0, #Catalog.extraWorkerSlotCosts)
	return {
		materialPerId = math.floor((20 + (level - 1) * 16) * extra),
		stockPerRecipe = math.floor((8 + (level - 1) * 6) * extra),
		workerBagCapacity = math.floor((10 + level * 5) * extra),
		workerSlotIds = indexedSlots("worker_", 1 + math.floor((level - 1) / 2) + extraSlots + (if perks.extraWorkerSlot then 1 else 0)),
		balloonSlotIds = indexedSlots("balloon_", 1 + math.floor((level - 1) / 2)),
		productionLines = Catalog.productionLines[level] or 1,
	}
end

function Catalog.recipeUpgradePrice(recipe, level)
	return math.max(30, recipe.price * 4) * level
end

function Catalog.public(profile)
	local materials, recipes, houses = {}, {}, {}
	for _, id in ipairs(Catalog.materialIds) do
		table.insert(materials, {
			id = id, labelKey = "material." .. id, available = true,
			price = { currency = "money", amount = Catalog.materials[id].price },
		})
	end
	for _, id in ipairs(Catalog.recipeIds) do
		local item = Catalog.recipes[id]
		local permanent = profile.recipes.permanentById[id]
		local amount = if permanent then Catalog.recipeUpgradePrice(item, permanent.level) else item.unlockCost
		table.insert(recipes, {
			id = id, labelKey = "recipe." .. id, available = profile.progression.houseLevel >= item.house,
			price = { currency = "money", amount = amount }, tierId = item.tierId, ingredientsById = item.ingredientsById,
			houseLevel = item.house, baseSale = item.price, seconds = item.seconds, maxLevel = 10,
		})
	end
	for level, cost in ipairs(Catalog.houseCosts) do
		table.insert(houses, {
			id = tostring(level), labelKey = "house." .. tostring(level), name = Catalog.houseNames[level],
			available = level == profile.progression.houseLevel + 1, price = { currency = "money", amount = cost },
			productionLines = Catalog.productionLines[level],
		})
	end
	return { materials = materials, recipes = recipes, houseLevels = houses,
		protectionPrices = { money = Catalog.protectionMoneyPrice, diamonds = Catalog.protectionDiamondPrice } }
end

for _, recipe in pairs(Catalog.recipes) do
	table.freeze(recipe.ingredientsById)
	table.freeze(recipe)
end
for _, material in pairs(Catalog.materials) do
	table.freeze(material)
end
table.freeze(Catalog.recipes)
table.freeze(Catalog.materials)

return Catalog
