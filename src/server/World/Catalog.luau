--!strict
-- src/server/World/Catalog.luau
-- C 소유: 설치형 풍선, 풍선 슬롯, 외형 스킨 카탈로그 및 임시 테스트 밸런스

export type Price = {
	currency: "money" | "diamonds",
	amount: number,
}

export type BalloonDef = {
	id: string,
	labelKey: string,
	price: Price,
	minHouseLevel: number,
	maxLevel: number,
	baseArrivalBonus: number,
	baseSaleBonus: number,
	levelStepArrival: number,
	levelStepSale: number,
	upgradeBaseCost: number,
	upgradeCostMultiplier: number,
	assetKey: string,
}

export type BalloonSlotDef = {
	id: string,
	labelKey: string,
	minHouseLevel: number,
}

export type CosmeticDef = {
	id: string,
	labelKey: string,
	targetType: "shop" | "balloon" | "machine" | "worker",
	price: Price,
	minHouseLevel: number,
	assetKey: string,
	entitlement: string?,
	franchiseCount: number?,
	premium: boolean?,
}

local Catalog = {}

-- [임시 테스트 밸런스] 최종 출시 전 팀 합의 필요
Catalog.MAX_ARRIVAL_MULTIPLIER = 3.0
Catalog.MAX_SALE_MULTIPLIER = 2.5

Catalog.BALLOON_SLOTS = {
	{ id = "balloon_1", labelKey = "풍선 슬롯 1", minHouseLevel = 1 },
	{ id = "balloon_2", labelKey = "풍선 슬롯 2", minHouseLevel = 3 },
	{ id = "balloon_3", labelKey = "풍선 슬롯 3", minHouseLevel = 5 },
	{ id = "balloon_4", labelKey = "풍선 슬롯 4", minHouseLevel = 7 },
} :: { BalloonSlotDef }

Catalog.BALLOONS = {
	{
		id = "basic_bungeoppang",
		labelKey = "기본 붕어빵 풍선",
		price = { currency = "money", amount = 500 },
		minHouseLevel = 1,
		maxLevel = 5,
		baseArrivalBonus = 0.12,
		baseSaleBonus = 0.05,
		levelStepArrival = 0.03,
		levelStepSale = 0.02,
		upgradeBaseCost = 400,
		upgradeCostMultiplier = 1.6,
		assetKey = "Balloon_Basic",
	},
	{
		id = "giant_bungeoppang",
		labelKey = "대형 붕어빵 풍선",
		price = { currency = "money", amount = 3500 },
		minHouseLevel = 2,
		maxLevel = 5,
		baseArrivalBonus = 0.25,
		baseSaleBonus = 0.12,
		levelStepArrival = 0.05,
		levelStepSale = 0.03,
		upgradeBaseCost = 1800,
		upgradeCostMultiplier = 1.65,
		assetKey = "Balloon_Giant",
	},
	{
		id = "dancing_air_sign",
		labelKey = "춤추는 에어간판",
		price = { currency = "money", amount = 12000 },
		minHouseLevel = 4,
		maxLevel = 5,
		baseArrivalBonus = 0.40,
		baseSaleBonus = 0.20,
		levelStepArrival = 0.07,
		levelStepSale = 0.04,
		upgradeBaseCost = 6000,
		upgradeCostMultiplier = 1.7,
		assetKey = "Balloon_AirSign",
	},
	{
		id = "golden_bungeoppang",
		labelKey = "황금 붕어빵 풍선",
		price = { currency = "money", amount = 45000 },
		minHouseLevel = 6,
		maxLevel = 5,
		baseArrivalBonus = 0.55,
		baseSaleBonus = 0.35,
		levelStepArrival = 0.09,
		levelStepSale = 0.06,
		upgradeBaseCost = 20000,
		upgradeCostMultiplier = 1.75,
		assetKey = "Balloon_Golden",
	},
	{
		id = "rainbow_bungeoppang",
		labelKey = "무지개 붕어빵 풍선",
		price = { currency = "money", amount = 150000 },
		minHouseLevel = 7,
		maxLevel = 5,
		baseArrivalBonus = 0.75,
		baseSaleBonus = 0.50,
		levelStepArrival = 0.12,
		levelStepSale = 0.08,
		upgradeBaseCost = 60000,
		upgradeCostMultiplier = 1.8,
		assetKey = "Balloon_Rainbow",
	},
} :: { BalloonDef }

-- 외형 스킨은 광고 수치와 완전히 독립적으로 적용됨
Catalog.COSMETICS = {
	{ id = "machine_copper", labelKey = "구리 붕어빵 틀", targetType = "machine", price = { currency = "money", amount = 850 }, minHouseLevel = 1, assetKey = "Skin_Machine_Copper" },
	{ id = "worker_apron", labelKey = "시장 앞치마", targetType = "worker", price = { currency = "money", amount = 600 }, minHouseLevel = 1, assetKey = "Skin_Worker_Apron" },
	{ id = "vip_market", labelKey = "VIP 황금 가게", targetType = "shop", price = { currency = "money", amount = 0 }, minHouseLevel = 1, assetKey = "Skin_Shop_Vip", entitlement = "vip" },
	{ id = "franchise_headquarters", labelKey = "가맹점 본사 외관", targetType = "shop", price = { currency = "money", amount = 0 }, minHouseLevel = 1, assetKey = "Skin_Shop_HQ", franchiseCount = 4 },
	{ id = "shop_skin_winter", labelKey = "눈꽃 가게", targetType = "shop", price = { currency = "money", amount = 0 }, minHouseLevel = 1, assetKey = "Skin_Shop_Winter", premium = true },
	{ id = "machine_skin_winter", labelKey = "눈꽃 생산 기계", targetType = "machine", price = { currency = "money", amount = 0 }, minHouseLevel = 1, assetKey = "Skin_Machine_Winter", premium = true },
	{ id = "worker_skin_winter", labelKey = "눈꽃 유니폼", targetType = "worker", price = { currency = "money", amount = 0 }, minHouseLevel = 1, assetKey = "Skin_Worker_Winter", premium = true },
	{ id = "balloon_skin_winter", labelKey = "눈꽃 풍선", targetType = "balloon", price = { currency = "money", amount = 0 }, minHouseLevel = 1, assetKey = "Skin_Balloon_Winter", premium = true },
	{
		id = "shop_classic",
		labelKey = "클래식 붕어빵 가게",
		targetType = "shop",
		price = { currency = "money", amount = 1000 },
		minHouseLevel = 1,
		assetKey = "Skin_Shop_Classic",
	},
	{
		id = "shop_neon",
		labelKey = "네온 야시장 스킨",
		targetType = "shop",
		price = { currency = "money", amount = 15000 },
		minHouseLevel = 3,
		assetKey = "Skin_Shop_Neon",
	},
	{
		id = "shop_hanok",
		labelKey = "전통 한옥 스킨",
		targetType = "shop",
		price = { currency = "money", amount = 60000 },
		minHouseLevel = 5,
		assetKey = "Skin_Shop_Hanok",
	},
	{
		id = "balloon_skin_pastel",
		labelKey = "파스텔 풍선 스킨",
		targetType = "balloon",
		price = { currency = "money", amount = 2500 },
		minHouseLevel = 1,
		assetKey = "Skin_Balloon_Pastel",
	},
	{
		id = "balloon_skin_gold_foil",
		labelKey = "골드 호일 풍선 스킨",
		targetType = "balloon",
		price = { currency = "money", amount = 25000 },
		minHouseLevel = 4,
		assetKey = "Skin_Balloon_GoldFoil",
	},
} :: { CosmeticDef }

local balloonsById: { [string]: BalloonDef } = {}
for _, def in ipairs(Catalog.BALLOONS) do
	balloonsById[def.id] = def
end

local slotsById: { [string]: BalloonSlotDef } = {}
for _, def in ipairs(Catalog.BALLOON_SLOTS) do
	slotsById[def.id] = def
end

local cosmeticsById: { [string]: CosmeticDef } = {}
for _, def in ipairs(Catalog.COSMETICS) do
	cosmeticsById[def.id] = def
end

function Catalog.getBalloon(balloonId: string): BalloonDef?
	return balloonsById[balloonId]
end

function Catalog.getBalloonSlot(slotId: string): BalloonSlotDef?
	return slotsById[slotId]
end

function Catalog.getCosmetic(cosmeticId: string): CosmeticDef?
	return cosmeticsById[cosmeticId]
end

function Catalog.getUpgradeCost(def: BalloonDef, currentLevel: number): number
	local step = math.max(0, currentLevel - 1)
	return math.floor(def.upgradeBaseCost * (def.upgradeCostMultiplier ^ step) + 0.5)
end

function Catalog.getBalloonBonusAtLevel(def: BalloonDef, level: number): (number, number)
	local clamped = math.clamp(level, 1, def.maxLevel)
	local extra = clamped - 1
	return def.baseArrivalBonus + extra * def.levelStepArrival,
		def.baseSaleBonus + extra * def.levelStepSale
end

return Catalog
