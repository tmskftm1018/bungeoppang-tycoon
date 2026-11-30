-- B 소유 서버 카탈로그 (알바생·보안·약탈·운·퀘스트)
-- 모든 수치는 테스트용 임시 밸런스다 (PR 노트 "임시 밸런스" 참고).
local Config = {}

-- 견적 지문에 포함된다. 수치를 바꾸면 올려서 예전 quoteId를 무효화한다.
Config.version = "growth-cfg-2"

Config.topics = {
	raidProgress = "RaidProgress",
	raidAlert = "RaidAlert",
}

-- 공용 계약 v2 공통 오류 코드
Config.errors = {
	BAD_REQUEST = "BAD_REQUEST",
	NOT_READY = "NOT_READY",
	FORBIDDEN = "FORBIDDEN",
	NOT_ENOUGH = "NOT_ENOUGH",
	COOLDOWN = "COOLDOWN",
	EXPIRED = "EXPIRED",
	NO_SPACE = "NO_SPACE",
	CONFLICT = "CONFLICT",
	UNAVAILABLE = "UNAVAILABLE",
	RESTRICTED = "RESTRICTED",
	INTERNAL = "INTERNAL",
}

---------------------------------------------------------------------------
-- 알바생
---------------------------------------------------------------------------
Config.roles = { "cook", "seller", "materials", "guard", "manager", "business", "collector" }

-- power: 효과 배율, maxLevel: 낮은 등급이 더 오래 육성 가능, score: 랭킹 점수 가중치
Config.rarities = {
	{ id = "common", power = 1.0, maxLevel = 30, score = 1, upgradeBase = 50 },
	{ id = "rare", power = 1.6, maxLevel = 25, score = 3, upgradeBase = 120 },
	{ id = "epic", power = 2.5, maxLevel = 20, score = 8, upgradeBase = 300 },
	{ id = "legendary", power = 4.0, maxLevel = 15, score = 20, upgradeBase = 800 },
	{ id = "mythic", power = 6.0, maxLevel = 12, score = 50, upgradeBase = 2000 },
	{ id = "hidden", power = 8.0, maxLevel = 10, score = 120, upgradeBase = 5000 },
}
Config.raritiesById = {}
for index, rarity in Config.rarities do
	rarity.order = index
	Config.raritiesById[rarity.id] = rarity
end

-- 레벨당 효과 증가율: power * (1 + levelBonus * (level - 1))
Config.levelBonusPerLevel = 0.1
Config.ability = { maxLevel = 5, minimumWorkerLevel = 3, bonusPerLevel = 0.15 }

-- 역할별 "power 1"당 효과
Config.roleEffects = {
	cook = { production = 0.05 },
	seller = { sale = 0.05 },
	materials = { materialCost = 0.03 },
	guard = { raidAddSeconds = 1.5, raidSuccessPenalty = 0.02, raidQuantityReduction = 0.03 },
	manager = { production = 0.02, sale = 0.02 },
	business = { franchise = 0.005 },
	collector = { raidTimeReduction = 0.03 },
}
Config.minMaterialCostMultiplier = 0.5
Config.maxCollectorReduction = 0.25
Config.maxGuardSuccessPenalty = 0.3

-- workerId = role_rarity (예: "cook_common"). 42종 자동 생성.
Config.workers = {}
Config.workerOrder = {}
for _, roleId in Config.roles do
	for _, rarity in Config.rarities do
		local id = roleId .. "_" .. rarity.id
		Config.workers[id] = {
			id = id,
			roleId = roleId,
			rarityId = rarity.id,
			labelKey = "worker." .. id,
		}
		table.insert(Config.workerOrder, id)
	end
end

-- getLimits가 값을 주지 않을 때의 안전한 기본값
Config.fallbackWorkerSlotIds = { "worker_1", "worker_2" }
Config.fallbackBagCapacity = 30

-- 모집 풀. rarityChances는 역할 7종에 균등 분배된다.
Config.recruitPools = {
	normal = {
		id = "normal",
		labelKey = "recruit.normal",
		price = { currency = "money", amount = 500 },
		spendPurpose = "earnedOnly",
		paidRandom = false,
		minLevel = 1,
		rarityChances = { common = 0.70, rare = 0.25, epic = 0.05 },
	},
	special = {
		id = "special",
		labelKey = "recruit.special",
		price = { currency = "diamonds", amount = 50 },
		spendPurpose = "standard",
		-- 다이아는 유료 구매 가능 → 유료 확률형 아이템. PolicyService 확인 필수.
		paidRandom = true,
		minLevel = 1,
		rarityChances = { rare = 0.50, epic = 0.35, legendary = 0.12, mythic = 0.028, hidden = 0.002 },
	},
}
Config.recruitPoolOrder = { "normal", "special" }

-- 합성: 같은 등급 3마리(배치 해제 상태) → 다음 등급 1마리
Config.fuse = {
	count = 3,
	nextRarity = { common = "rare", rare = "epic", epic = "legendary", legendary = "mythic" },
	costByRarity = { common = 150, rare = 400, epic = 1200, legendary = 3500 },
}

---------------------------------------------------------------------------
-- 보안 (6단계, 레벨 1이 기본 잠금)
---------------------------------------------------------------------------
-- V4 기획안 3-2: 기본 잠금장치 → 강화 잠금장치 → CCTV → 경보 시스템 → 자동 보안 게이트 → 첨단 보안 시스템
-- 최대 강화 후에도 약탈은 가능(minSuccess)
Config.securityLevels = {
	{ id = "lock_basic", price = 0, addSeconds = 0, successPenalty = 0.00, quantityReduction = 0.00, alertChance = 0.25 },
	{ id = "lock_reinforced", price = 2000, addSeconds = 2, successPenalty = 0.05, quantityReduction = 0.10, alertChance = 0.40 },
	{ id = "cctv", price = 6000, addSeconds = 3, successPenalty = 0.08, quantityReduction = 0.15, alertChance = 0.70 },
	{ id = "alarm", price = 15000, addSeconds = 5, successPenalty = 0.12, quantityReduction = 0.20, alertChance = 1.00 },
	{ id = "auto_gate", price = 40000, addSeconds = 7, successPenalty = 0.16, quantityReduction = 0.25, alertChance = 1.00 },
	{ id = "advanced", price = 100000, addSeconds = 10, successPenalty = 0.20, quantityReduction = 0.30, alertChance = 1.00 },
}
---------------------------------------------------------------------------
-- 약탈
---------------------------------------------------------------------------
Config.raid = {
	maxStartDistance = 14, -- 시작 시 anchor와의 최대 거리(스터드)
	leashDistance = 20, -- 진행 중 이탈 판정 거리
	protectedBelowLevel = 2, -- 레벨 1 가게는 약탈 대상에서 보호
	attackerCooldown = 30, -- 약탈 종료 후 공격자 대기(초, Unix 저장)
	victimCooldown = 45, -- 같은 피해자 재피격 대기(초, 세션 메모리)
	victimHitCap = 5, -- 창 안에서 한 가게가 맞을 수 있는 최대 성공 횟수
	victimHitWindow = 600,
	minSuccess = 0.10,
	maxSuccess = 0.95,
	maxQuantityReduction = 0.6,
	maxTimeReduction = 0.60, -- 6종 단축 합산 상한
	minSeconds = 3, -- 단축 후 최소 소요시간
	tickInterval = 0.25,
	pendingRetrySeconds = 2,
	pendingMaxInlineRetries = 3,
	recipe = {
		baseSeconds = 10,
		baseSuccess = 0.75,
		-- V4 기획안 7: 등급별 훔친 레시피 사용 시간(A의 recipe.tierId)
		temporarySecondsByTier = { normal = 1800, rare = 1200, epic = 900, legendary = 600, mythic = 300, hidden = 180 },
		temporarySecondsDefault = 1800,
	},
	material = { baseSeconds = 8, baseSuccess = 0.85, baseQuantity = 10 },
}

-- 시간 단축 6종 중 업그레이드/장비형 (dexterity, tool, gloves)
-- 가격: priceBase * priceGrowth^(현재 레벨)
Config.raidUpgrades = {
	dexterity = {
		id = "dexterity",
		kind = "dexterity",
		labelKey = "raid.dexterity",
		maxLevel = 10,
		base = 0,
		perLevel = 0.02,
		priceBase = 800,
		priceGrowth = 1.5,
	},
	tool_basic = {
		id = "tool_basic",
		kind = "item",
		slot = "tool",
		labelKey = "raid.tool_basic",
		maxLevel = 5,
		base = 0.05,
		perLevel = 0.01,
		priceBase = 1500,
		priceGrowth = 1.6,
	},
	tool_pro = {
		id = "tool_pro",
		kind = "item",
		slot = "tool",
		labelKey = "raid.tool_pro",
		maxLevel = 5,
		base = 0.10,
		perLevel = 0.015,
		priceBase = 8000,
		priceGrowth = 1.6,
	},
	gloves_basic = {
		id = "gloves_basic",
		kind = "item",
		slot = "gloves",
		labelKey = "raid.gloves_basic",
		maxLevel = 5,
		base = 0.04,
		perLevel = 0.01,
		priceBase = 1200,
		priceGrowth = 1.6,
	},
	gloves_pro = {
		id = "gloves_pro",
		kind = "item",
		slot = "gloves",
		labelKey = "raid.gloves_pro",
		maxLevel = 5,
		base = 0.08,
		perLevel = 0.015,
		priceBase = 7000,
		priceGrowth = 1.6,
	},
	-- V4 기획안 9-05: 집중 수집 스킬은 돈으로 해금·강화(레벨 1 = 해금)
	focus_collect = {
		id = "focus_collect",
		kind = "skill",
		labelKey = "raid.skill.focus_collect",
		maxLevel = 5,
		base = 0.10,
		perLevel = 0.02,
		priceBase = 2500,
		priceGrowth = 1.7,
	},
}
Config.raidUpgradeOrder = { "dexterity", "tool_basic", "tool_pro", "gloves_basic", "gloves_pro", "focus_collect" }
Config.raidSlots = { tool = true, gloves = true }
-- Raid.Equip itemId 해제 값(라우터의 id 규칙상 빈 문자열 불가)
Config.raidUnequipItemId = "none"

-- 재료별 숙련도: 성공 횟수 임계값을 넘을 때마다 perLevel 단축
Config.mastery = {
	thresholds = { 3, 10, 25, 50, 100 }, perLevel = 0.03,
	upgradeBase = 450, upgradePerLevel = 0.01,
}

-- 집중 수집 스킬 지속/재사용(단축률은 raidUpgrades.focus_collect 레벨)
Config.skill = { id = "focus_collect", labelKey = "raid.skill.focus_collect", duration = 60, cooldown = 300 }

---------------------------------------------------------------------------
-- 운
---------------------------------------------------------------------------
Config.luck = {
	maxLevel = 20,
	costBase = 1000,
	costGrowth = 1.6,
	chanceStart = 0.72,
	chanceStep = 0.04,
	chanceMin = 0.10,
	perLevel = {
		customerTierWeights = { good = 0.05, vip = 0.03, legendary = 0.02, hidden = 0.01 },
		saleBonusChance = 0.005,
		rareMaterialChance = 0.003,
	},
	maxSaleBonusChance = 0.5,
	maxRareMaterialChance = 0.3,
}

---------------------------------------------------------------------------
-- 퀘스트
---------------------------------------------------------------------------
-- 일일 초기화 기준: UTC 0시 + resetUtcHour
Config.questResetUtcHour = 0
Config.questSeenEventCap = 256

-- 공용 이벤트 → 퀘스트 지표
Config.questEventMetrics = {
	SalesCommitted = { metric = "sold", field = "quantity" },
	ProductionCommitted = { metric = "produced", field = "quantity" },
	UpgradeCommitted = { metric = "upgraded" },
	FranchiseOpened = { metric = "franchiseOpened" },
	RaidSucceeded = { metric = "raided" },
	WorkerRecruited = { metric = "recruited" },
	BalloonPlaced = { metric = "balloonPlaced" },
}

Config.quests = {
	{ id = "growth_first_sale", kind = "growth", metric = "sold", target = 1, reward = { kind = "xp", amount = 12 } },
	{ id = "milestone_level_2", kind = "milestone", metric = "playerLevel", target = 2, reward = { kind = "worker", workerId = "cook_common" } },
	{ id = "milestone_level_5", kind = "milestone", metric = "playerLevel", target = 5, reward = { kind = "protectionTicket", amount = 1 } },
	{ id = "milestone_franchise_4", kind = "milestone", metric = "franchises", target = 4, reward = { kind = "worker", workerId = "business_legendary" } },
	{ id = "milestone_franchise_7", kind = "milestone", metric = "franchises", target = 7, reward = { kind = "worker", workerId = "business_hidden" } },
	{ id = "event_weekly_market", kind = "event", metric = "sold", target = 150, reward = { kind = "worker", workerId = "seller_rare" } },
	{ id = "event_weekly_collect", kind = "event", metric = "raided", target = 8, reward = { kind = "diamonds", amount = 15 } },
	{ id = "daily_sell_100", kind = "daily", metric = "sold", target = 100, reward = { kind = "money", amount = 500 } },
	{ id = "daily_produce_50", kind = "daily", metric = "produced", target = 50, reward = { kind = "money", amount = 300 } },
	{ id = "daily_raid_1", kind = "daily", metric = "raided", target = 1, reward = { kind = "protectionTicket", amount = 1 } },
	{ id = "daily_recruit_1", kind = "daily", metric = "recruited", target = 1, reward = { kind = "money", amount = 300 } },
	{ id = "daily_upgrade_1", kind = "daily", metric = "upgraded", target = 1, reward = { kind = "money", amount = 300 } },
	{ id = "growth_upgrade_5", kind = "growth", metric = "upgraded", target = 5, reward = { kind = "diamonds", amount = 10 } },
	{ id = "growth_balloon_1", kind = "growth", metric = "balloonPlaced", target = 1, reward = { kind = "diamonds", amount = 5 } },
	{ id = "growth_franchise_1", kind = "growth", metric = "franchiseOpened", target = 1, reward = { kind = "protectionTicket", amount = 1 } },
	{ id = "growth_raid_10", kind = "growth", metric = "raided", target = 10, reward = { kind = "worker", workerId = "collector_rare" } },
	{ id = "growth_recruit_10", kind = "growth", metric = "recruited", target = 10, reward = { kind = "worker", workerId = "manager_epic" } },
}
Config.questsById = {}
for _, quest in Config.quests do
	quest.labelKey = "quest." .. quest.id
	Config.questsById[quest.id] = quest
end

---------------------------------------------------------------------------
-- 견적(quoteId)
---------------------------------------------------------------------------
Config.quoteTtl = 300
Config.quoteMaxPerUser = 16

return Config
