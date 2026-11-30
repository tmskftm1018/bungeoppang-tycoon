local H = require("./harness")

local tests = {}
local function test(name, fn)
	table.insert(tests, { name = "luck/quests: " .. name, fn = fn })
end

test("luck preview → upgrade success raises level, charges earnedOnly cost", function()
	local t = H.setup()
	local p = t.ctx.addPlayer(1)
	local preview = H.ok(H.call(t, p, "Luck.Preview", {}))
	H.eq(preview.nextLevel, 1)
	H.eq(preview.cost, 1000)
	H.near(preview.chance, t.G.cfg.luck.chanceStart)
	H.eq(preview.canAttempt, true)
	H.truthy(preview.effectsAfter and preview.effectsAfter.saleBonusChance > 0, "effectsAfter")
	t.env.randoms = { 0.1 }
	local r = H.ok(H.call(t, p, "Luck.Upgrade", { quoteId = preview.quoteId }))
	H.eq(r.outcome, "succeeded")
	H.eq(r.newLevel, 1)
	H.eq(r.paidAmount, 1000)
	H.eq(H.profile(t, 1).wallet.money, 99000)
	H.eq(H.profile(t, 1).growth.luckLevel, 1)
	-- 레벨이 바뀌었으니 이전 견적은 차감 전에 CONFLICT
	H.err(H.call(t, p, "Luck.Upgrade", { quoteId = preview.quoteId }), "CONFLICT")
	H.eq(H.profile(t, 1).wallet.money, 99000, "no charge on stale quote")
end)

test("luck failure: cost consumed, level kept, same quote reusable for a new attempt", function()
	local t = H.setup()
	local p = t.ctx.addPlayer(1)
	local preview = H.ok(H.call(t, p, "Luck.Preview", {}))
	t.env.randoms = { 0.95 }
	local r = H.ok(H.call(t, p, "Luck.Upgrade", { quoteId = preview.quoteId }))
	H.eq(r.outcome, "failed")
	H.eq(r.newLevel, 0)
	H.eq(r.paidAmount, 1000)
	H.eq(H.profile(t, 1).wallet.money, 99000)
	H.eq(H.profile(t, 1).growth.luckLevel, 0)
	t.env.randoms = { 0.0 }
	H.eq(H.ok(H.call(t, p, "Luck.Upgrade", { quoteId = preview.quoteId })).newLevel, 1)
end)

test("luck uses earned money only; max level", function()
	local t = H.setup()
	local p = t.ctx.addPlayer(1)
	local prof = H.profile(t, 1)
	prof.wallet.money = 1500
	prof.commerce.paidLinkedMoney = 1000
	local preview = H.ok(H.call(t, p, "Luck.Preview", {}))
	H.eq(preview.canAttempt, false)
	H.eq(preview.reasonCode, "NOT_ENOUGH_EARNED")
	H.err(H.call(t, p, "Luck.Upgrade", { quoteId = preview.quoteId }), "NOT_ENOUGH")
	H.eq(H.profile(t, 1).wallet.money, 1500)
	H.profile(t, 1).growth = { luckLevel = 20 }
	local maxed = H.ok(H.call(t, p, "Luck.Preview", {}))
	H.eq(maxed.canAttempt, false)
	H.eq(maxed.reasonCode, "MAX_LEVEL")
	H.err(H.call(t, p, "Luck.Upgrade", { quoteId = maxed.quoteId }), "UNAVAILABLE")
end)

test("luck effects feed getEffects; never franchise chance", function()
	local t = H.setup()
	t.ctx.addPlayer(1)
	H.profile(t, 1).growth = { luckLevel = 10 }
	local e = t.ctx.growth.getEffects(t.ctx.data.read(1), nil)
	H.near(e.customerTierWeights.good, 1.5)
	H.near(e.customerTierWeights.vip, 1.3)
	H.near(e.customerTierWeights.legendary, 1.2)
	H.near(e.customerTierWeights.hidden, 1.1)
	H.eq(e.customerTierWeights.normal, nil, "missing tier = 1")
	H.near(e.saleBonusChance, 0.05)
	H.near(e.rareMaterialChance, 0.03)
	H.eq(e.franchiseChanceBonus, 0)
	H.eq(e.productionMultiplier, 1)
end)

test("quest progress from shared events; duplicate eventId ignored; claim once", function()
	local t = H.setup()
	local p = t.ctx.addPlayer(1)
	for i = 1, 4 do
		t.ctx.publish("SalesCommitted", { eventId = "sale-" .. i, userId = 1, recipeId = "red_bean", quantity = 30, mainRevenue = 300, franchiseRevenue = 0 })
	end
	t.ctx.publish("SalesCommitted", { eventId = "sale-1", userId = 1, recipeId = "red_bean", quantity = 30, mainRevenue = 300, franchiseRevenue = 0 })
	t.ctx.flush()
	local quest
	for _, q in t.ctx.catalog(1).quests do
		if q.id == "daily_sell_100" then
			quest = q
		end
	end
	H.eq(quest.progress, 100, "capped at target; duplicate not counted")
	H.eq(H.profile(t, 1).growth.questProgress._daily.sold, 120)
	local entry = H.profile(t, 1).growth.questProgress.daily_sell_100
	H.eq(entry.completed, true, "public entry for Snapshot/C UI")
	H.eq(entry.claimed, false)
	H.eq(entry.progress, 100)
	H.eq(entry.target, 100)
	H.err(H.call(t, p, "Quest.Claim", { questId = "daily_produce_50" }), "NOT_ENOUGH")
	local r = H.ok(H.call(t, p, "Quest.Claim", { questId = "daily_sell_100" }))
	H.eq(r.reward.kind, "money")
	H.eq(r.reward.amount, 500)
	H.eq(H.profile(t, 1).wallet.money, 100500)
	H.eq(H.profile(t, 1).growth.questProgress.daily_sell_100.claimed, true)
	H.eq(H.profile(t, 1).growth.questProgress.daily_sell_100.lastClaimAt, t.env.unix)
	H.err(H.call(t, p, "Quest.Claim", { questId = "daily_sell_100" }), "CONFLICT", "second claim")
	H.eq(H.profile(t, 1).wallet.money, 100500, "paid once")
	H.err(H.call(t, p, "Quest.Claim", { questId = "nope" }), "BAD_REQUEST")
end)

test("daily quests reset at the configured boundary; growth quests do not", function()
	local t = H.setup()
	local p = t.ctx.addPlayer(1)
	t.ctx.publish("RaidSucceeded", { eventId = "r1", userId = 1, kind = "recipe", targetId = "custard", quantity = 1 })
	t.ctx.flush()
	H.ok(H.call(t, p, "Quest.Claim", { questId = "daily_raid_1" }))
	t.env.advance(86400)
	H.err(H.call(t, p, "Quest.Claim", { questId = "daily_raid_1" }), "NOT_ENOUGH", "new day, progress reset")
	t.ctx.publish("RaidSucceeded", { eventId = "r2", userId = 1, kind = "recipe", targetId = "custard", quantity = 1 })
	t.ctx.flush()
	H.ok(H.call(t, p, "Quest.Claim", { questId = "daily_raid_1" }), "claimable again on new day")
	H.eq(H.profile(t, 1).growth.questProgress._total.raided, 2, "lifetime keeps counting")
end)

test("worker reward quest uses awardWorker; protection ticket and diamonds rewards", function()
	local t = H.setup()
	local p = t.ctx.addPlayer(1)
	for i = 1, 10 do
		t.ctx.publish("WorkerRecruited", { eventId = "w" .. i, userId = 1, workerUid = "x" .. i, workerId = "cook_common", rarityId = "common" })
	end
	t.ctx.publish("FranchiseOpened", { eventId = "f1", userId = 1, newLevel = 1 })
	t.ctx.publish("BalloonPlaced", { eventId = "b1", userId = 1, balloonId = "red", slotId = "s1" })
	t.ctx.flush()
	local r = H.ok(H.call(t, p, "Quest.Claim", { questId = "growth_recruit_10" }))
	H.eq(r.reward.workerId, "manager_epic")
	H.eq(H.profile(t, 1).growth.workersByUid[r.reward.workerUid].workerId, "manager_epic")
	H.eq(H.profile(t, 1).growth.discoveredWorkerIds.manager_epic, true)
	H.ok(H.call(t, p, "Quest.Claim", { questId = "growth_franchise_1" }))
	H.eq(H.profile(t, 1).franchise.protectionTickets, 1)
	H.ok(H.call(t, p, "Quest.Claim", { questId = "growth_balloon_1" }))
	H.eq(H.profile(t, 1).wallet.diamonds, 1005)
	-- 가방이 가득 차면 수령 자체가 적용되지 않음(수령 표시와 지급이 같은 변경)
	local t2 = H.setup()
	local p2 = t2.ctx.addPlayer(1)
	t2.ctx.limits.workerBagCapacity = 0
	for i = 1, 10 do
		t2.ctx.publish("RaidSucceeded", { eventId = "r" .. i, userId = 1, kind = "material", targetId = "flour", quantity = 3 })
	end
	t2.ctx.flush()
	H.err(H.call(t2, p2, "Quest.Claim", { questId = "growth_raid_10" }), "NO_SPACE")
	H.eq(H.profile(t2, 1).growth.questProgress.growth_raid_10.claimed, false, "not marked claimed")
end)

test("B's own upgrades count toward upgrade quests in the same commit", function()
	local t = H.setup()
	local p = t.ctx.addPlayer(1)
	H.ok(H.call(t, p, "Security.Upgrade", {}))
	H.ok(H.call(t, p, "Raid.Upgrade", { upgradeId = "dexterity" }))
	H.eq(H.profile(t, 1).growth.questProgress._total.upgraded, 2)
	H.ok(H.call(t, p, "Quest.Claim", { questId = "daily_upgrade_1" }))
end)

test("events for offline / unknown users are ignored", function()
	local t = H.setup()
	t.ctx.publish("SalesCommitted", { eventId = "s", userId = 99, recipeId = "red_bean", quantity = 5 })
	t.ctx.publish("SalesCommitted", { userId = 99, quantity = 5 })
	t.ctx.flush()
	H.eq(t.ctx._profiles[99], nil)
end)

test("weekly events reset and player level milestones are one-time", function()
	local t = H.setup()
	local p = t.ctx.addPlayer(1)
	local milestone = H.ok(H.call(t, p, "Quest.Claim", { questId = "milestone_level_2" }))
	H.eq(milestone.reward.workerId, "cook_common")
	t.ctx.publish("SalesCommitted", { eventId = "weekly_first", userId = 1, quantity = 150 })
	t.ctx.flush()
	H.ok(H.call(t, p, "Quest.Claim", { questId = "event_weekly_market" }))
	t.env.advance(604800)
	H.err(H.call(t, p, "Quest.Claim", { questId = "event_weekly_market" }), "NOT_ENOUGH")
	H.err(H.call(t, p, "Quest.Claim", { questId = "milestone_level_2" }), "CONFLICT")
end)

return tests
