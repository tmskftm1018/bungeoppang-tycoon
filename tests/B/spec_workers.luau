local H = require("./harness")

local tests = {}
local function test(name, fn)
	table.insert(tests, { name = "workers: " .. name, fn = fn })
end

local function poolQuote(t, userId, poolId)
	for _, pool in t.ctx.catalog(userId).recruitPools do
		if pool.id == poolId then
			return pool
		end
	end
	error("pool not found " .. poolId)
end

local function giveWorker(t, userId, uid, workerId, level)
	local p = H.profile(t, userId)
	p.growth = p.growth or {}
	p.growth.workersByUid = p.growth.workersByUid or {}
	local def = t.G.cfg.workers[workerId]
	p.growth.workersByUid[uid] = { workerId = workerId, rarityId = def.rarityId, level = level or 1 }
end

test("register exposes all B actions and ctx.growth functions", function()
	local t = H.setup()
	for _, name in {
		"Worker.Recruit", "Worker.Equip", "Worker.Unequip", "Worker.Upgrade", "Worker.Fuse",
		"Security.Upgrade", "Raid.Inspect", "Raid.Start", "Raid.Cancel", "Raid.Upgrade",
		"Raid.Equip", "Raid.ActivateSkill", "Luck.Preview", "Luck.Upgrade", "Quest.Claim",
	} do
		H.truthy(t.ctx._actions[name], "action " .. name)
	end
	H.eq(H.countKeys(t.ctx._actions), 18, "action count")
	H.truthy(t.ctx.growth.getWorkerScore and t.ctx.growth.awardWorker and t.ctx.growth.getEffects, "ctx.growth")
	H.truthy(t.ctx._catalogs.growth, "catalog provider")
end)

test("getEffects defaults with no profile / empty growth", function()
	local t = H.setup()
	for _, e in { t.ctx.growth.getEffects(nil, nil), t.ctx.growth.getEffects({ userId = 1 }, "red_bean") } do
		H.eq(e.productionMultiplier, 1)
		H.eq(e.saleMultiplier, 1)
		H.eq(e.materialCostMultiplier, 1)
		H.eq(H.countKeys(e.customerTierWeights), 0)
		H.eq(e.saleBonusChance, 0)
		H.eq(e.rareMaterialChance, 0)
		H.eq(e.franchiseChanceBonus, 0)
	end
end)

test("pool outcomes chances sum to 1 and catalog fields", function()
	local t = H.setup()
	local p = t.ctx.addPlayer(1)
	local catalog = t.ctx.catalog(1)
	for _, pool in catalog.recruitPools do
		local sum = 0
		for _, o in pool.outcomes do
			sum += o.chance
			H.truthy(t.G.cfg.workers[o.workerId], "outcome worker exists")
		end
		H.near(sum, 1, "chance sum " .. pool.id)
		H.truthy(type(pool.quoteId) == "string", "quoteId")
		H.truthy(pool.price.currency and pool.price.amount, "price")
	end
	H.eq(#catalog.workers, 42, "7 roles x 6 rarities")
	H.eq(#catalog.workerSlots, 3, "slots from getLimits")
	H.eq(#catalog.securityLevels, 6, "6 security levels")
	local _ = p
end)

test("normal recruit: earnedOnly charge + award + discovered + event", function()
	local t = H.setup()
	local p = t.ctx.addPlayer(1)
	local pool = poolQuote(t, 1, "normal")
	t.env.randoms = { 0.0 } -- 첫 결과(cook_common)
	local data = H.ok(H.call(t, p, "Worker.Recruit", { poolId = "normal", quoteId = pool.quoteId }))
	H.eq(data.workerId, "cook_common")
	H.eq(data.rarityId, "common")
	local prof = H.profile(t, 1)
	H.eq(prof.wallet.money, 100000 - 500, "money charged once")
	H.eq(prof.growth.workersByUid[data.workerUid].level, 1)
	H.eq(prof.growth.discoveredWorkerIds.cook_common, true)
	local events = t.ctx.publishedNamed("WorkerRecruited")
	H.eq(#events, 1)
	H.eq(events[1].workerUid, data.workerUid)
	H.eq(events[1].userId, 1)
end)

test("recruit with stale/foreign quote → CONFLICT, nothing charged", function()
	local t = H.setup()
	local p = t.ctx.addPlayer(1)
	t.ctx.addPlayer(2)
	H.err(H.call(t, p, "Worker.Recruit", { poolId = "normal", quoteId = "bogus" }), "CONFLICT")
	local other = poolQuote(t, 2, "normal")
	H.err(H.call(t, p, "Worker.Recruit", { poolId = "normal", quoteId = other.quoteId }), "CONFLICT", "other player's quote")
	local mine = poolQuote(t, 1, "normal")
	H.err(H.call(t, p, "Worker.Recruit", { poolId = "special", quoteId = mine.quoteId }), "CONFLICT", "quote for other pool")
	t.env.advance(t.G.cfg.quoteTtl + 1)
	H.err(H.call(t, p, "Worker.Recruit", { poolId = "normal", quoteId = mine.quoteId }), "CONFLICT", "expired")
	H.eq(H.profile(t, 1).wallet.money, 100000)
end)

test("normal recruit uses earnedOnly (paid-linked money not spendable)", function()
	local t = H.setup()
	local p = t.ctx.addPlayer(1)
	local prof = H.profile(t, 1)
	prof.wallet.money = 600
	prof.commerce.paidLinkedMoney = 200
	local pool = poolQuote(t, 1, "normal")
	H.err(H.call(t, p, "Worker.Recruit", { poolId = "normal", quoteId = pool.quoteId }), "NOT_ENOUGH")
	H.eq(H.profile(t, 1).wallet.money, 600)
	H.eq(H.countKeys(H.profile(t, 1).growth and H.profile(t, 1).growth.workersByUid), 0, "no worker")
end)

test("special recruit restricted by PolicyService → RESTRICTED, catalog shows reason", function()
	local t = H.setup()
	local p = t.ctx.addPlayer(1)
	t.env.policy[1] = { ok = true, restricted = true }
	t.ctx.publish("ProfileReady", { eventId = "r1", userId = 1 })
	t.ctx.flush()
	local pool = poolQuote(t, 1, "special")
	H.eq(pool.available, false)
	H.eq(pool.reasonCode, "PAID_RANDOM_RESTRICTED")
	H.truthy(#pool.outcomes > 0, "odds still displayed")
	H.err(H.call(t, p, "Worker.Recruit", { poolId = "special", quoteId = pool.quoteId }), "RESTRICTED")
	H.eq(H.profile(t, 1).wallet.diamonds, 1000)
	-- 일반 모집(대체 경로)은 계속 가능
	local normal = poolQuote(t, 1, "normal")
	H.eq(normal.available, true)
end)

test("special recruit policy lookup failure → UNAVAILABLE, no charge", function()
	local t = H.setup()
	local p = t.ctx.addPlayer(1)
	t.env.policy[1] = { ok = false, restricted = true }
	local pool = poolQuote(t, 1, "special")
	H.eq(pool.reasonCode, "POLICY_PENDING")
	H.err(H.call(t, p, "Worker.Recruit", { poolId = "special", quoteId = pool.quoteId }), "UNAVAILABLE")
	H.eq(H.profile(t, 1).wallet.diamonds, 1000)
end)

test("special recruit allowed → diamonds charged, rare+ result", function()
	local t = H.setup()
	local p = t.ctx.addPlayer(1)
	t.ctx.publish("ProfileReady", { eventId = "r1", userId = 1 })
	t.ctx.flush()
	local pool = poolQuote(t, 1, "special")
	H.eq(pool.available, true)
	t.env.randoms = { 0.999 }
	local data = H.ok(H.call(t, p, "Worker.Recruit", { poolId = "special", quoteId = pool.quoteId }))
	H.eq(data.rarityId, "hidden")
	H.eq(H.profile(t, 1).wallet.diamonds, 950)
end)

test("bag full → NO_SPACE before any charge", function()
	local t = H.setup()
	local p = t.ctx.addPlayer(1)
	t.ctx.limits.workerBagCapacity = 1
	giveWorker(t, 1, "w1", "cook_common")
	local pool = poolQuote(t, 1, "normal")
	H.err(H.call(t, p, "Worker.Recruit", { poolId = "normal", quoteId = pool.quoteId }), "NO_SPACE")
	H.eq(H.profile(t, 1).wallet.money, 100000)
end)

test("equip/unequip + only slotted workers give effects", function()
	local t = H.setup()
	local p = t.ctx.addPlayer(1)
	giveWorker(t, 1, "w1", "cook_common")
	giveWorker(t, 1, "w2", "seller_rare")
	H.near(t.ctx.growth.getEffects(t.ctx.data.read(1)).productionMultiplier, 1, "bag only → no effect")
	H.err(H.call(t, p, "Worker.Equip", { workerUid = "w1", slotId = "worker_9" }), "FORBIDDEN", "slot outside limits")
	H.err(H.call(t, p, "Worker.Equip", { workerUid = "nope", slotId = "worker_1" }), "FORBIDDEN", "not owned")
	H.ok(H.call(t, p, "Worker.Equip", { workerUid = "w1", slotId = "worker_1" }))
	H.ok(H.call(t, p, "Worker.Equip", { workerUid = "w2", slotId = "worker_2" }))
	local e = t.ctx.growth.getEffects(t.ctx.data.read(1))
	H.near(e.productionMultiplier, 1.05, "cook common")
	H.near(e.saleMultiplier, 1 + 0.05 * 1.6, "seller rare")
	-- 같은 알바를 다른 슬롯으로 옮기면 이전 슬롯은 비워진다
	H.ok(H.call(t, p, "Worker.Equip", { workerUid = "w1", slotId = "worker_3" }))
	H.eq(H.profile(t, 1).growth.equippedBySlot.worker_1, nil)
	H.near(t.ctx.growth.getEffects(t.ctx.data.read(1)).productionMultiplier, 1.05, "not double counted")
	H.ok(H.call(t, p, "Worker.Unequip", { slotId = "worker_3" }))
	H.near(t.ctx.growth.getEffects(t.ctx.data.read(1)).productionMultiplier, 1, "unequipped")
	H.err(H.call(t, p, "Worker.Unequip", { slotId = "worker_3" }), "BAD_REQUEST", "empty slot")
	-- 한도 축소 시 범위 밖 슬롯은 효과 없음
	t.ctx.limits.workerSlotIds = { "worker_1" }
	H.near(t.ctx.growth.getEffects(t.ctx.data.read(1)).saleMultiplier, 1, "slot no longer in limits")
end)

test("upgrade: level up, cost, max level", function()
	local t = H.setup()
	local p = t.ctx.addPlayer(1)
	giveWorker(t, 1, "w1", "cook_hidden", 9)
	local data = H.ok(H.call(t, p, "Worker.Upgrade", { workerUid = "w1" }))
	H.eq(data.level, 10)
	H.eq(H.profile(t, 1).wallet.money, 100000 - 5000 * 9)
	H.err(H.call(t, p, "Worker.Upgrade", { workerUid = "w1" }), "UNAVAILABLE", "max level 10 for hidden")
end)

test("fuse: rejects duplicates / equipped / mixed rarity; consumes 3 → next rarity", function()
	local t = H.setup()
	local p = t.ctx.addPlayer(1)
	giveWorker(t, 1, "a", "guard_common")
	giveWorker(t, 1, "b", "guard_common")
	giveWorker(t, 1, "c", "guard_common")
	giveWorker(t, 1, "d", "cook_rare")
	H.err(H.call(t, p, "Worker.Fuse", { workerUids = { "a", "a", "b" } }), "BAD_REQUEST", "duplicate uid")
	H.err(H.call(t, p, "Worker.Fuse", { workerUids = { "a", "b" } }), "BAD_REQUEST", "wrong count")
	H.err(H.call(t, p, "Worker.Fuse", { workerUids = { "a", "b", "d" } }), "BAD_REQUEST", "mixed rarity")
	H.ok(H.call(t, p, "Worker.Equip", { workerUid = "c", slotId = "worker_1" }))
	H.err(H.call(t, p, "Worker.Fuse", { workerUids = { "a", "b", "c" } }), "FORBIDDEN", "equipped")
	H.ok(H.call(t, p, "Worker.Unequip", { slotId = "worker_1" }))
	local data = H.ok(H.call(t, p, "Worker.Fuse", { workerUids = { "a", "b", "c" } }))
	H.eq(data.workerId, "guard_rare", "same role kept")
	local g = H.profile(t, 1).growth
	H.eq(g.workersByUid.a, nil)
	H.eq(g.workersByUid.b, nil)
	H.eq(g.workersByUid.c, nil)
	H.truthy(g.workersByUid[data.workerUid], "new worker")
	H.eq(g.discoveredWorkerIds.guard_rare, true)
	H.err(H.call(t, p, "Worker.Fuse", { workerUids = { "a", "b", "c" } }), "FORBIDDEN", "already consumed")
end)

test("awardWorker: idempotent per uid, bag limit, discovery kept after loss", function()
	local t = H.setup()
	t.ctx.addPlayer(1)
	local ok, res = t.ctx.data.mutate(1, function(draft)
		return t.ctx.growth.awardWorker(draft, "business_legendary", "legendary", "u1")
	end)
	H.truthy(ok, "award ok " .. tostring(res))
	ok = t.ctx.data.mutate(1, function(draft)
		return t.ctx.growth.awardWorker(draft, "business_legendary", "legendary", "u1")
	end)
	H.truthy(ok, "same uid again is idempotent")
	H.eq(H.countKeys(H.profile(t, 1).growth.workersByUid), 1)
	local ok2, err2 = t.ctx.data.mutate(1, function(draft)
		return t.ctx.growth.awardWorker(draft, "cook_common", "legendary", "u2")
	end)
	H.falsy(ok2)
	H.eq(err2, "BAD_REQUEST", "rarity mismatch")
	H.profile(t, 1).growth.workersByUid.u1 = nil
	H.eq(H.profile(t, 1).growth.discoveredWorkerIds.business_legendary, true, "codex keeps first acquisition")
end)

test("getWorkerScore and franchise bonus from business worker", function()
	local t = H.setup()
	local p = t.ctx.addPlayer(1)
	giveWorker(t, 1, "w1", "business_epic", 2)
	giveWorker(t, 1, "w2", "cook_common", 1)
	H.eq(t.ctx.growth.getWorkerScore(t.ctx.data.read(1)), 8 * 2 + 1)
	H.ok(H.call(t, p, "Worker.Equip", { workerUid = "w1", slotId = "worker_1" }))
	local e = t.ctx.growth.getEffects(t.ctx.data.read(1))
	H.near(e.franchiseChanceBonus, 0.005 * 2.5 * 1.1, "business epic lv2")
end)

test("bad payloads rejected", function()
	local t = H.setup()
	local p = t.ctx.addPlayer(1)
	H.err(H.call(t, p, "Worker.Recruit", { poolId = "nope", quoteId = "x" }), "BAD_REQUEST")
	H.err(H.call(t, p, "Worker.Equip", { workerUid = 5, slotId = "worker_1" }), "BAD_REQUEST")
	H.err(table.pack(t.ctx._actions["Worker.Fuse"](p, "notatable", "r")), "BAD_REQUEST")
end)

test("special training enhances only equipped workers and extra slots charge the contract price", function()
	local t = H.setup()
	local p = t.ctx.addPlayer(1)
	local draft = H.profile(t, 1)
	giveWorker(t, 1, "cook", "cook_common", 3)
	local before = t.ctx.growth.getEffects(draft, nil).productionMultiplier
	H.eq(before, 1)
	H.ok(H.call(t, p, "Worker.UpgradeAbility", { workerUid = "cook" }))
	draft = H.profile(t, 1)
	H.eq(draft.growth.workersByUid.cook.abilityLevel, 1)
	H.eq(draft.wallet.money, 99850)
	H.ok(H.call(t, p, "Worker.Equip", { workerUid = "cook", slotId = t.ctx.limits.workerSlotIds[1] }))
	H.truthy(t.ctx.growth.getEffects(H.profile(t, 1), nil).productionMultiplier > 1.06)
	t.ctx.economy.getWorkerSlotPrice = function(profile)
		return if (profile.growth.extraWorkerSlots or 0) < 1 then 700 else nil
	end
	H.ok(H.call(t, p, "Worker.BuySlot", {}))
	H.eq(H.profile(t, 1).growth.extraWorkerSlots, 1)
	H.eq(H.profile(t, 1).wallet.money, 99150)
	H.err(H.call(t, p, "Worker.BuySlot", {}), "MAX_LEVEL")
end)

return tests
