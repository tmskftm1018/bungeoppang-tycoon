local Contract = require("../../src/shared/Contract")
local Profile = require("../../src/server/Economy/Profile")
local Profiles = require("../../src/server/Economy/Profiles")
local Stores = require("../../src/server/Economy/Stores")
local Catalog = require("../../src/server/Economy/Catalog")
local Operations = require("../../src/server/Economy/Operations")
local Transfers = require("../../src/server/Economy/Transfers")
local Actions = require("../../src/server/Economy/Actions")
local Router = require("../../src/server/Economy/Router")
local Commerce = require("../../src/server/Economy/Commerce")
local Rankings = require("../../src/server/Economy/Rankings")

local count = 0
local function test(name, fn)
	fn()
	count += 1
	print("PASS " .. name)
end

local function equal(actual, expected)
	assert(actual == expected, string.format("expected %s, got %s", tostring(expected), tostring(actual)))
end

local function setup()
	local now = 1700000000
	local serial = 0
	local memory = Stores.memory(Profile.copy)
	local rig = { memory = memory }
	function rig.now() return now end
	function rig.advance(seconds) now += seconds end
	function rig.guid() serial += 1 return "test_" .. serial end
	function rig.profiles(store)
		return Profiles.new(Profile, {
			now = rig.now, guid = rig.guid, store = store or memory.profiles, onChanged = function() end,
		})
	end
	return rig
end

local growth = {
	productionMultiplier = 1, materialCostMultiplier = 1, saleMultiplier = 1,
	customerTierWeights = {}, saleBonusChance = 0, rareMaterialChance = 0, franchiseChanceBonus = 0,
}
local balloons = { arrivalMultiplier = 1, saleMultiplier = 1 }
local highRolls = { customer = 0.5, bonus = 0.99, rare = 0.99 }

test("protocol owners and persistence version", function()
	local counts = { A = 0, B = 0, C = 0 }
	for _, spec in pairs(Contract.Actions) do
		counts[spec.owner] += 1
	end
	equal(Contract.contractVersion, 2)
	equal(Contract.schemaVersion, 1)
	equal(counts.A, 11)
	equal(counts.B, 18)
	equal(counts.C, 6)
end)

test("router validates, deduplicates, and leaves retryable errors retryable", function()
	local rig, replies = setup(), {}
	local executions = 0
	local router = Router.new(Contract, {
		clock = rig.now, isReady = function() return true end,
		send = function(_, topic, value) equal(topic, "Result") table.insert(replies, value) end,
		log = function(message) error(message) end,
	})
	router.register("A", "Shop.BuyMaterial", function(_, payload)
		executions += 1
		if executions == 1 then
			return false, nil, "UNAVAILABLE"
		end
		return true, { quantity = payload.quantity }
	end)
	local player = { UserId = 1 }
	router.dispatch(player, "State.Get", "bad_version", { contractVersion = 1 })
	equal(replies[#replies].errorCode, "PROTOCOL_MISMATCH")
	router.dispatch(player, "Shop.BuyMaterial", "bad", { materialId = "flour", quantity = math.huge })
	equal(replies[#replies].errorCode, "BAD_REQUEST")
	router.dispatch(player, "Shop.BuyMaterial", "bad", { materialId = "flour", quantity = 2, price = 0 })
	equal(replies[#replies].errorCode, "BAD_REQUEST")
	for _ = 1, 3 do
		router.dispatch(player, "Shop.BuyMaterial", "same", { materialId = "flour", quantity = 2 })
	end
	equal(executions, 2)
	equal(replies[#replies].data.quantity, 2)
	router.dispatch(player, "Shop.BuyMaterial", "same", { materialId = "flour", quantity = 3 })
	equal(replies[#replies].errorCode, "CONFLICT")
end)

test("profile load failure preserves data, mutation rolls back, and second server is locked out", function()
	local rig = setup()
	local first, second = rig.profiles(), rig.profiles()
	assert(first.load(1))
	local loaded, errorCode = second.load(1)
	equal(loaded, false)
	equal(errorCode, "CONFLICT")
	equal(first.mutate(1, function(draft)
		draft.wallet.money = 0
		return false, "BAD_REQUEST"
	end), false)
	equal(first.mutate(1, function(draft)
		draft.wallet.money = 0
		coroutine.yield()
		return true
	end), false)
	equal(first.read(1).wallet.money, 100)
	assert(first.mutate(1, function(draft) draft.wallet.money = 240 return true end))
	first.beginClose(1)
	assert(first.save(1, true))
	assert(second.load(1))
	equal(second.read(1).wallet.money, 240)
	local broken = rig.profiles({ update = function() return false end })
	equal(broken.load(1), false)
	equal(broken.read(1), nil)
end)

test("legacy profile preserves owner fields and does not seed over inventory", function()
	local loaded = Profile.migrate({
		schemaVersion = 0, wallet = { money = 170 },
		growth = { externalCounter = 8 }, inventory = { materialsById = { flour = 0, bad = -1 } },
	}, 9)
	equal(loaded.wallet.money, 170)
	equal(loaded.userId, 9)
	equal(loaded.growth.externalCounter, 8)
	equal(loaded.inventory.materialsById.red_bean_paste, nil)
	equal(loaded.inventory.materialsById.bad, nil)
	equal(Profile.migrate({ schemaVersion = 2 }, 9), nil)
end)

test("production reserves ingredients once and completed expired recipe can sell", function()
	local profile = Profile.migrate(nil, 1)
	profile.inventory.materialsById.custard = 2
	profile.recipes.selectedId = "custard"
	profile.recipes.temporaryById.custard = { expiresAt = 50 }
	local ok, step = Operations.advanceProduction(Catalog, profile, 0, 49, growth)
	assert(ok)
	equal(step.step, "started")
	equal(profile.inventory.materialsById.custard, 1)
	equal(Operations.describe(Catalog, profile, 49, 49, growth).batchEndsAt, 53)
	ok, step = Operations.advanceProduction(Catalog, profile, 4, 53, growth)
	assert(ok)
	equal(step.step, "completed")
	equal(Operations.advanceProduction(Catalog, profile, 0, 53, growth), false)
	equal(Operations.findStock(Catalog, profile), "custard")
	local sold, details = Operations.sell(Catalog, profile, "custard", growth, balloons, highRolls)
	assert(sold)
	equal(details.mainRevenue, 20)
	equal(profile.wallet.money, 120)
	equal(profile.inventory.stockByRecipeId.custard, 0)
end)

test("rejoining preserves an unfinished batch without offline production", function()
	local rig = setup()
	local first = rig.profiles()
	assert(first.load(1))
	assert(first.mutate(1, function(draft) return Operations.advanceProduction(Catalog, draft, 0, rig.now(), growth) end))
	assert(first.mutate(1, function(draft) return Operations.advanceProduction(Catalog, draft, 1, rig.now(), growth) end))
	first.beginClose(1)
	assert(first.save(1, true))
	rig.advance(3600)
	local second = rig.profiles()
	assert(second.load(1))
	local saved = second.read(1)
	equal(saved.internal.batch.remaining, 2)
	equal(saved.wallet.money, 100)
	equal(saved.inventory.materialsById.flour, 5)
end)

test("sale applies franchise revenue once and segregates paid boost", function()
	local draft = Profile.migrate(nil, 1)
	draft.franchise.openedCount = 2
	draft.commerce.entitlements.doubleSales = true
	draft.inventory.stockByRecipeId.red_bean = 1
	local ok, sale = Operations.sell(Catalog, draft, "red_bean", growth, { saleMultiplier = 1.5 }, highRolls)
	assert(ok)
	equal(sale.mainRevenue, 15)
	equal(sale.franchiseRevenue, 3)
	equal(draft.wallet.money, 136)
	equal(draft.commerce.paidLinkedMoney, 18)
	equal(Operations.spendMoney(draft, 119, "earnedOnly"), false)
	assert(Operations.spendMoney(draft, 10, "standard"))
	equal(draft.commerce.paidLinkedMoney, 8)
end)

local function setupActions(rig, profiles, roll)
	local handlers = {}
	Actions.register({
		registerAction = function(name, fn) handlers[name] = fn end,
		publish = function() end,
		growth = { getEffects = function() return growth end },
		world = { sendPublicWorld = function() end },
	}, {
		catalog = Catalog, operations = Operations, profiles = profiles, now = rig.now, guid = rig.guid,
		random = function() return roll end,
		sendSnapshot = function() end,
		rankings = Rankings.new({ clock = rig.now }),
		commerce = Commerce.new(Catalog, { gamePassIds = {}, developerProductIds = {} }, false),
	})
	return handlers
end

test("shop, recipe, and house upgrades validate costs and limits", function()
	local rig, player = setup(), { UserId = 1 }
	local profiles = rig.profiles()
	assert(profiles.load(1))
	local handlers = setupActions(rig, profiles, 0)
	assert(handlers["Shop.BuyMaterial"](player, { materialId = "flour", quantity = 4 }))
	equal(profiles.read(1).inventory.materialsById.flour, 10)
	equal(profiles.read(1).wallet.money, 92)
	equal(handlers["Shop.BuyMaterial"](player, { materialId = "flour", quantity = 11 }), false)
	assert(handlers["Recipe.Upgrade"](player, { recipeId = "red_bean" }))
	equal(profiles.read(1).recipes.permanentById.red_bean.level, 2)
	equal(handlers["House.Upgrade"](player), false)
	assert(profiles.mutate(1, function(draft) draft.wallet.money = 410 return true end))
	assert(handlers["House.Upgrade"](player))
	equal(profiles.read(1).progression.houseLevel, 2)
	assert(handlers["Recipe.Unlock"](player, { recipeId = "custard" }))
end)

local function franchiseAttempt(roll, protection, outcome, balance, tickets, level)
	local rig, player = setup(), { UserId = 1 }
	local profiles = rig.profiles()
	assert(profiles.load(1))
	assert(profiles.mutate(1, function(draft)
		draft.wallet.money = 900
		draft.progression.level, draft.progression.houseLevel = 2, 2
		draft.recipes.permanentById.custard = { level = 1 }
		draft.growth.equippedBySlot.worker_1 = "starter"
		draft.growth.workersByUid.starter = { workerId = "seller", rarityId = "common", level = 1 }
		draft.franchise.protectionTickets = 1
		return true
	end))
	local handlers = setupActions(rig, profiles, roll)
	local _, old = handlers["Franchise.Preview"](player)
	local _, fresh = handlers["Franchise.Preview"](player)
	local ok, _, code = handlers["Franchise.Attempt"](player, { quoteId = old.quoteId, useProtection = protection }, "old")
	equal(ok, false)
	equal(code, "CONFLICT")
	local payload = { quoteId = fresh.quoteId, useProtection = protection }
	local attempted, response = handlers["Franchise.Attempt"](player, payload, "stable")
	assert(attempted)
	equal(response.outcome, outcome)
	equal(profiles.read(1).wallet.money, balance)
	equal(profiles.read(1).franchise.protectionTickets, tickets)
	equal(profiles.read(1).franchise.openedCount, level)
	assert(handlers["Franchise.Attempt"](player, payload, "stable"))
	equal(profiles.read(1).wallet.money, balance)
end

test("franchise quotes and three protected/unprotected outcomes", function()
	franchiseAttempt(0.1, true, "succeeded", 350, 1, 1)
	franchiseAttempt(0.99, true, "failed", 900, 0, 0)
	franchiseAttempt(0.99, false, "failed", 350, 1, 0)
end)

test("receipt survives a post-write failure and pays only once", function()
	local rig = setup()
	local cut = false
	local original = rig.memory.profiles
	local modified = {
		update = function(key, fn)
			local ok, data = original.update(key, fn)
			if cut and data then
				cut = false
				return false
			end
			return ok, data
		end,
	}
	local profiles = rig.profiles(modified)
	assert(profiles.load(1))
	local commerce = Commerce.new(Catalog, { gamePassIds = {}, developerProductIds = { diamonds_small = 123 } }, true)
	local function grant(draft) return commerce.applyReceipt(draft, "receipt_1", 123) end
	cut = true
	equal(profiles.durable(1, grant, false), false)
	equal(profiles.read(1), nil)
	assert(profiles.save(1, false))
	assert(profiles.durable(1, grant, false))
	equal(profiles.read(1).wallet.diamonds, 50)
	profiles.beginClose(1)
	assert(profiles.save(1, true))
	local second = rig.profiles()
	assert(second.load(1))
	assert(second.durable(1, grant, false))
	equal(second.read(1).wallet.diamonds, 50)
end)

test("journal recovers between victim debit and recipient credit", function()
	local rig = setup()
	local profiles = rig.profiles()
	assert(profiles.load(1))
	assert(profiles.load(2))
	local stopped = true
	local journal = {
		update = function(key, transform)
			local blocked = false
			local ok, record = rig.memory.journal.update(key, function(previous)
				local nextValue = transform(previous)
				if stopped and nextValue and nextValue.stage == "debited" then
					blocked = true
					return nil
				end
				return nextValue
			end)
			return ok and not blocked, record
		end,
	}
	local function handler(repository)
		return Transfers.new({
			enabled = true, profiles = repository, journal = journal, queue = rig.memory.queue, now = rig.now,
			log = function(message) error(message) end,
			getMaterial = function(id) return Catalog.materials[id] end,
			materialSpace = function(profile, id) return Operations.materialSpace(Catalog, profile, id) end,
		})
	end
	local service = handler(profiles)
	equal(service.transfer("raid_1", 1, 2, "flour", 2, 4), "pending")
	equal(profiles.read(1).inventory.materialsById.flour, 4)
	equal(profiles.read(2).inventory.materialsById.flour, 6)
	equal(Operations.materialSpace(Catalog, profiles.read(2), "flour"), 12)
	for id = 1, 2 do
		profiles.beginClose(id)
		assert(profiles.save(id, true))
	end
	stopped = false
	local restarted = rig.profiles()
	local recovery = handler(restarted)
	recovery.recover()
	assert(restarted.load(1))
	assert(restarted.load(2))
	equal(recovery.transfer("raid_1", 1, 2, "flour", 2, 4), "applied")
	equal(recovery.transfer("raid_1", 1, 2, "flour", 1, 4), "rejected")
	equal(recovery.transfer("raid_2", 1, 2, "flour", 1, 4), "rejected")
	equal(restarted.read(1).inventory.materialsById.flour, 4)
	equal(restarted.read(2).inventory.materialsById.flour, 8)
	equal(Operations.reservedIncoming(restarted.read(2), "flour"), 0)
end)

test("house production lines reserve batch materials and preserve sale totals", function()
	local profile = Profile.migrate(nil, 1)
	profile.progression.houseLevel = 3
	local ok, step = Operations.advanceProduction(Catalog, profile, 0, 1, growth)
	assert(ok)
	equal(step.step, "started")
	equal(profile.internal.batch.quantity, 2)
	equal(profile.inventory.materialsById.flour, 4)
	ok, step = Operations.advanceProduction(Catalog, profile, 10, 11, growth)
	assert(ok)
	equal(step.quantity, 2)
	equal(profile.inventory.stockByRecipeId.red_bean, 2)
	equal(profile.stats.produced, 2)
	assert(Operations.sell(Catalog, profile, "red_bean", growth, balloons, highRolls))
	equal(profile.stats.totalSold, 1)
end)

test("recipe material efficiencies accumulate between one-item batches", function()
	local profile = Profile.migrate(nil, 1)
	profile.recipes.permanentById.red_bean.level = 6
	profile.inventory.materialsById.flour = 10
	profile.inventory.materialsById.red_bean_paste = 10
	for index = 1, 8 do
		assert(Operations.advanceProduction(Catalog, profile, 0, index, growth))
		assert(Operations.advanceProduction(Catalog, profile, 10, index, growth))
	end
	equal(profile.inventory.materialsById.flour, 3)
	equal(profile.inventory.materialsById.red_bean_paste, 3)
	equal(profile.stats.produced, 8)
end)

test("protection bought with gameplay diamonds excludes paid diamonds", function()
	local rig = setup()
	local profiles = rig.profiles()
	assert(profiles.load(1))
	assert(profiles.mutate(1, function(draft)
		draft.wallet.diamonds, draft.commerce.paidLinkedDiamonds = 15, 10
		return true
	end))
	local handlers = setupActions(rig, profiles, 0)
	equal(handlers["Franchise.BuyProtection"]({ UserId = 1 }, { currency = "diamonds", quantity = 1 }), false)
	assert(profiles.mutate(1, function(draft) draft.wallet.diamonds += 5 return true end))
	assert(handlers["Franchise.BuyProtection"]({ UserId = 1 }, { currency = "diamonds", quantity = 1 }))
	local saved = profiles.read(1)
	equal(saved.wallet.diamonds, 10)
	equal(saved.commerce.paidLinkedDiamonds, 10)
	equal(saved.franchise.protectionTickets, 1)
end)

test("paid protection catalog and receipt use the configured approval and separate bucket", function()
	local deployment = { gamePassIds = {}, developerProductIds = { protection_ticket_pack = 17 } }
	local draft = Profile.migrate(nil, 1)
	local blocked = Commerce.new(Catalog, deployment, true, false)
	equal(blocked.applyReceipt(draft, "r", 17), false)
	local commerce = Commerce.new(Catalog, deployment, true, true)
	local function available(canUse)
		for _, row in ipairs(commerce.catalog(canUse).products) do
			if row.id == "protection_ticket_pack" then return row.available end
		end
	end
	equal(available(false), false)
	equal(available(true), true)
	assert(commerce.applyReceipt(draft, "r", 17))
	assert(commerce.applyReceipt(draft, "r", 17))
	equal(draft.franchise.protectionTickets, 3)
	equal(draft.franchise.paidProtectionTickets, 3)
end)

test("leaderboards order all six local boards", function()
	local rig = setup()
	local ranks = Rankings.new({ clock = rig.now })
	local first, second = Profile.migrate(nil, 1), Profile.migrate(nil, 2)
	second.wallet.money = 300
	ranks.update(first, 10, "First")
	ranks.update(second, 20, "Second")
	for _, id in ipairs({ "wealth", "sales", "franchises", "produced", "workers", "raids" }) do
		local ok, board = ranks.get(id)
		assert(ok)
		equal(board.boardId, id)
		equal(#board.entries, 2)
	end
	local _, wealth = ranks.get("wealth")
	equal(wealth.entries[1].userId, 2)
	equal(wealth.entries[1].rank, 1)
end)

print("PASS " .. count .. " A contract and economy cases")
