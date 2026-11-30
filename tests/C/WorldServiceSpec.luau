--!strict
-- tests/C/WorldService.spec.luau
-- Command Bar에서 실행: require(game.ServerStorage.TycoonTestsC.WorldServiceSpec)()

local WorldService = require(game.ServerScriptService.TycoonServer.World.Service)

local function deepCopy(t: any): any
	if typeof(t) ~= "table" then return t end
	local copy = {}
	for k, v in pairs(t) do copy[k] = deepCopy(v) end
	return copy
end

local function createFakeCtx()
	local profiles: { [number]: any } = {}
	local actions: { [string]: any } = {}
	local subscribers: { [string]: { (any) -> () } } = {}
	local eventsLog: { any } = {}
	local broadcasts: { any } = {}

	local ctx: any = {
		world = {},
		data = {
			read = function(userId: number) return deepCopy(profiles[userId]) end,
			mutate = function(userId: number, fn: (any) -> (boolean, any))
				local draft = deepCopy(profiles[userId])
				local ok, res = fn(draft)
				if ok then profiles[userId] = draft end
				return ok, res
			end,
		},
		economy = {
			getLimits = function(profile: any)
				local hl = profile.progression.houseLevel
				local slots = { "balloon_1" }
				if hl >= 3 then table.insert(slots, "balloon_2") end
				if hl >= 5 then table.insert(slots, "balloon_3") end
				if hl >= 7 then table.insert(slots, "balloon_4") end
				return { balloonSlotIds = slots }
			end,
			spendMoney = function(draft: any, amount: number, _purpose: string)
				if draft.wallet.money < amount then return false, "NOT_ENOUGH" end
				draft.wallet.money -= amount
				return true, nil
			end,
		},
		registerCatalog = function() end,
		registerAction = function(name: string, handler: any) actions[name] = handler end,
		publish = function(name: string, data: any)
			table.insert(eventsLog, { name = name, data = data })
			for _, fn in ipairs(subscribers[name] or {}) do fn(data) end
		end,
		subscribe = function(name: string, handler: (any) -> ())
			subscribers[name] = subscribers[name] or {}
			table.insert(subscribers[name], handler)
		end,
		push = function() end,
		broadcast = function(topic: string, data: any)
			table.insert(broadcasts, { topic = topic, data = data })
		end,
	}
	return ctx, profiles, actions, eventsLog, broadcasts
end

local function makeProfile(userId: number, money: number, houseLevel: number)
	return {
		userId = userId,
		wallet = { money = money, diamonds = 0 },
		progression = { level = 1, xp = 0, houseLevel = houseLevel },
		world = {
			balloonOwnedById = {},
			balloonEquippedBySlot = {},
			cosmetics = { ownedById = {}, appliedByTargetId = {} },
		},
	}
end

return function()
	local ctx, profiles, actions, eventsLog, broadcasts = createFakeCtx()
	WorldService._configureForTest({ headless = true, plotCount = 3 })
	WorldService.register(ctx)
	WorldService.start(ctx)

	profiles[101] = makeProfile(101, 500000, 7)
	profiles[102] = makeProfile(102, 50000, 3)
	profiles[103] = makeProfile(103, 50000, 1)
	ctx.publish("ProfileReady", { userId = 101 })
	ctx.publish("ProfileReady", { userId = 102 })
	ctx.publish("ProfileReady", { userId = 103 })

	local p1 = ctx.world.getPlotForUser(101)
	local p2 = ctx.world.getPlotForUser(102)
	local p3 = ctx.world.getPlotForUser(103)
	assert(p1 and p2 and p3, "3명 모두 배정")
	assert(p1.plotId ~= p2.plotId and p2.plotId ~= p3.plotId, "중복 배정 금지")

	local oldAsgn = p1.assignmentId
	ctx.publish("ProfileClosing", { userId = 101 })
	assert(ctx.world.getPlotForUser(101) == nil, "퇴장 시 해제")

	profiles[104] = makeProfile(104, 1000, 1)
	ctx.publish("ProfileReady", { userId = 104 })
	local p4 = ctx.world.getPlotForUser(104)
	assert(p4 and p4.plotId == p1.plotId and p4.assignmentId ~= oldAsgn, "재배정 시 새 assignmentId")

	local fakeP2 = { UserId = 102 }
	assert(actions["Balloon.Buy"](fakeP2, { balloonId = "basic_bungeoppang" }, "r1") == true)
	assert(actions["Balloon.Equip"](fakeP2, { balloonId = "basic_bungeoppang", slotId = "balloon_1" }, "r2") == true)
	local okDup, _, dupErr = actions["Balloon.Equip"](fakeP2, { balloonId = "basic_bungeoppang", slotId = "balloon_1" }, "r3")
	assert(okDup == false and dupErr == "CONFLICT", "중복 설치 거절")
	local okOther, _, otherErr = actions["Balloon.Equip"](fakeP2, { balloonId = "basic_bungeoppang", slotId = "balloon_2", plotId = p3.plotId }, "r4")
	assert(okOther == false and otherErr == "FORBIDDEN", "타인 가게 설치 거절")

	local eff = ctx.world.getBalloonEffects(profiles[102])
	assert(eff.arrivalMultiplier > 1 and eff.saleMultiplier > 1, "효과 계산 확인")
	assert(actions["Balloon.Equip"](fakeP2, { balloonId = "basic_bungeoppang", slotId = "balloon_2" }, "r5") == true)
	assert(profiles[102].world.balloonEquippedBySlot.balloon_1 == nil, "슬롯 이동은 앞 슬롯을 해제")
	assert(profiles[102].world.balloonEquippedBySlot.balloon_2 == "basic_bungeoppang", "슬롯 2에 배치")
	assert(actions["Cosmetic.Buy"](fakeP2, { cosmeticId = "machine_copper" }, "r6") == true)
	assert(actions["Cosmetic.Apply"](fakeP2, { cosmeticId = "machine_copper", targetId = "machine" }, "r7") == true)
	profiles[102].growth = {
		workersByUid = { cook = { workerId = "cook_common", rarityId = "common", level = 1 } },
		equippedBySlot = { worker_1 = "cook" },
	}
	assert(actions["Cosmetic.Buy"](fakeP2, { cosmeticId = "worker_apron" }, "r8") == true)
	assert(actions["Cosmetic.Apply"](fakeP2, { cosmeticId = "worker_apron", targetId = "cook" }, "r9") == true)
	local update = broadcasts[#broadcasts]
	assert(update.topic == "WorldDelta", "변경이 있는 가게만 전송")
	local publicPlot = update.data.plot
	assert(publicPlot and publicPlot.ownerUserId == 102, "두 번째 플레이어 가게가 갱신됨")
	assert(publicPlot and publicPlot.machineSkinId == "machine_copper", "기계 스킨이 공개 세계에 반영")
	assert(publicPlot.workers[1].skinId == "worker_apron", "알바생 스킨이 공개 세계에 반영")
	assert(#eventsLog > 0 and #broadcasts > 0, "이벤트/브로드캐스트 확인")
	print("[PASS] WorldService.spec.luau 모든 검증 통과!")
end
