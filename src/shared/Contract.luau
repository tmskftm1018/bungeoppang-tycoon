--!strict

export type ErrorCode =
	"BAD_REQUEST" | "NOT_READY" | "PROTOCOL_MISMATCH" | "FORBIDDEN" | "NOT_ENOUGH"
	| "COOLDOWN" | "EXPIRED" | "NO_SPACE" | "CONFLICT" | "UNAVAILABLE" | "RESTRICTED" | "INTERNAL"
	| "ALREADY_OWNED" | "ALREADY_RAIDING" | "ATTACKER_COOLDOWN" | "DEAD" | "LEVEL_REQUIRED" | "MAX_LEVEL"
	| "NOT_ENOUGH_EARNED" | "OWN_PLOT" | "OWNER_LOADING" | "OWNER_OFFLINE" | "PAID_RANDOM_RESTRICTED"
	| "PLOT_EMPTY" | "POLICY_PENDING" | "PROTECTED_STOCK" | "PROTECTED" | "QUOTE_CHANGED"
	| "TARGET_BUSY" | "TARGET_GONE" | "TARGET_UNAVAILABLE" | "TOO_FAR" | "VICTIM_COOLDOWN" | "VICTIM_HIT_CAP"
export type RaidKind = "recipe" | "material"
export type Currency = "money" | "diamonds"
export type TransferState = "applied" | "pending" | "rejected"
export type Result = {
	requestId: string,
	action: string,
	ok: boolean,
	data: any?,
	errorCode: ErrorCode?,
}
export type PlotInfo = {
	plotId: string,
	ownerUserId: number,
	assignmentId: string,
	district: string?,
	center: Vector3?,
	recipeAnchor: Vector3,
	materialAnchor: Vector3,
	balloonSlotIds: {string},
}
export type PublicPlot = {
	plotId: string,
	ownerUserId: number,
	assignmentId: string,
	district: string?,
	houseLevel: number,
	balloons: {{slotId: string, balloonId: string, skinId: string?}},
	workers: {{slotId: string, workerId: string, rarityId: string, skinId: string?}},
	shopSkinId: string?,
	machineSkinId: string?,
	franchiseCount: number?,
	title: string?,
}
export type PublicWorld = { revision: number, capacity: number?, plots: {PublicPlot} }
export type WorldDelta = { revision: number, plotId: string, plot: PublicPlot? }
export type SaleFx = {
	saleId: string,
	plotId: string,
	assignmentId: string,
	customerTierId: string,
	quantity: number,
}
export type RaidReward = { kind: RaidKind, targetId: string, quantity: number, expiresAt: number? }
export type RaidProgress = {
	raidId: string,
	plotId: string,
	kind: RaidKind,
	finishAt: number,
	state: "started" | "cancelled" | "pending" | "completed",
	outcome: ("succeeded" | "failed")?,
	reward: RaidReward?,
	reasonCode: ErrorCode?,
}
export type RaidAlert = { raidId: string, plotId: string, kind: RaidKind }
export type Limits = {
	materialPerId: number,
	stockPerRecipe: number,
	workerSlotIds: {string},
	workerBagCapacity: number,
	balloonSlotIds: {string},
	productionLines: number,
}
export type GrowthEffects = {
	productionMultiplier: number,
	saleMultiplier: number,
	materialCostMultiplier: number,
	customerTierWeights: {[string]: number},
	saleBonusChance: number,
	rareMaterialChance: number,
	franchiseChanceBonus: number,
}
export type Worker = { workerId: string, rarityId: string, level: number, abilityLevel: number? }
export type Profile = {
	schemaVersion: number,
	userId: number,
	wallet: {money: number, diamonds: number},
	progression: {level: number, xp: number, houseLevel: number},
	recipes: {
		selectedId: string?,
		permanentById: {[string]: {level: number}},
		temporaryById: {[string]: {expiresAt: number}},
	},
	inventory: {materialsById: {[string]: number}, stockByRecipeId: {[string]: number}},
	franchise: {openedCount: number, protectionTickets: number, title: string?},
	commerce: {entitlements: {[string]: boolean}, paidLinkedMoney: number, paidLinkedDiamonds: number?},
	stats: {totalSales: number, totalSold: number, produced: number, raids: number},
	growth: {
		securityLevel: number,
		workersByUid: {[string]: Worker},
		equippedBySlot: {[string]: string},
		discoveredWorkerIds: {[string]: boolean},
		luckLevel: number,
		raidUpgrades: {[string]: any},
		raidEquippedBySlot: {[string]: string},
		questProgress: {[string]: any},
		extraWorkerSlots: number?,
		raidMasteryUpgradeById: {[string]: number}?,
	},
	world: {
		balloonOwnedById: {[string]: {level: number, skinId: string?}},
		balloonEquippedBySlot: {[string]: string},
		cosmetics: {ownedById: {[string]: boolean}, appliedByTargetId: {[string]: string}},
	},
}
export type CatalogItem = {
	id: string,
	labelKey: string,
	available: boolean,
	price: {currency: Currency, amount: number}?,
	reasonCode: ErrorCode?,
	[string]: any,
}
export type Operations = {
	status: "idle" | "producing" | "materialsNeeded" | "stockFull",
	activeRecipeId: string?,
	batchEndsAt: number?,
	blockingMaterialId: string?,
	batchQuantity: number?,
}
export type Snapshot = {
	contractVersion: number,
	revision: number,
	serverNow: number,
	self: {[string]: any},
	catalogBaseRevision: number?,
	catalog: {[string]: {[string]: {CatalogItem}}},
}
export type Handler = (player: Player, payload: {[string]: any}, requestId: string) -> (boolean, any?, ErrorCode?)
export type Context = {
	registerAction: (name: string, handler: Handler) -> (),
	registerCatalog: (section: string, provider: (profile: Profile) -> {[string]: any}) -> (),
	publish: (name: string, data: {[string]: any}) -> (),
	subscribe: (name: string, handler: (data: {[string]: any}) -> ()) -> (),
	push: (player: Player, topic: string, data: any) -> (),
	broadcast: (topic: string, data: any) -> (),
	data: {
		read: (userId: number) -> Profile?,
		mutate: (userId: number, fn: (draft: Profile) -> (boolean, any?)) -> (boolean, any?),
		transferMaterials: (string, number, number, string, number, number) -> (TransferState, any?),
	},
	economy: {
		getRecipe: (recipeId: string) -> {[string]: any}?,
		getMaterial: (materialId: string) -> {[string]: any}?,
		getLimits: (profile: Profile) -> Limits,
		spendMoney: (draft: Profile, amount: number, purpose: "standard" | "earnedOnly") -> (boolean, ErrorCode?),
		spendDiamonds: (draft: Profile, amount: number, purpose: "standard" | "earnedOnly") -> (boolean, ErrorCode?),
		grantExperience: (draft: Profile, amount: number) -> boolean,
		getWorkerSlotPrice: (profile: Profile) -> number?,
	},
	growth: {
		getEffects: (profile: Profile, recipeId: string?) -> GrowthEffects,
		getWorkerScore: (profile: Profile) -> number,
		awardWorker: (Profile, string, string, string) -> (boolean, ErrorCode?),
	},
	world: {
		getPlotById: (plotId: string) -> PlotInfo?,
		getPlotForUser: (userId: number) -> PlotInfo?,
		sendPublicWorld: (player: Player) -> (),
		getBalloonEffects: (profile: Profile) -> {arrivalMultiplier: number, saleMultiplier: number},
	},
}

local Topics = table.freeze({
	Result = "Result",
	Snapshot = "Snapshot",
	PublicWorld = "PublicWorld",
	WorldDelta = "WorldDelta",
	SaleFx = "SaleFx",
	RaidProgress = "RaidProgress",
	RaidAlert = "RaidAlert",
})

local Events = table.freeze({
	ProfileReady = "ProfileReady",
	ProfileCommitted = "ProfileCommitted",
	ProfileClosing = "ProfileClosing",
	SalesCommitted = "SalesCommitted",
	ProductionCommitted = "ProductionCommitted",
	UpgradeCommitted = "UpgradeCommitted",
	FranchiseOpened = "FranchiseOpened",
	RaidSucceeded = "RaidSucceeded",
	WorkerRecruited = "WorkerRecruited",
	BalloonPlaced = "BalloonPlaced",
})

local Errors = table.freeze({
	BAD_REQUEST = "BAD_REQUEST", NOT_READY = "NOT_READY", PROTOCOL_MISMATCH = "PROTOCOL_MISMATCH",
	FORBIDDEN = "FORBIDDEN", NOT_ENOUGH = "NOT_ENOUGH", COOLDOWN = "COOLDOWN",
	EXPIRED = "EXPIRED", NO_SPACE = "NO_SPACE", CONFLICT = "CONFLICT",
	UNAVAILABLE = "UNAVAILABLE", RESTRICTED = "RESTRICTED", INTERNAL = "INTERNAL",
	ALREADY_OWNED = "ALREADY_OWNED", ALREADY_RAIDING = "ALREADY_RAIDING", ATTACKER_COOLDOWN = "ATTACKER_COOLDOWN",
	DEAD = "DEAD", LEVEL_REQUIRED = "LEVEL_REQUIRED", MAX_LEVEL = "MAX_LEVEL", NOT_ENOUGH_EARNED = "NOT_ENOUGH_EARNED",
	OWN_PLOT = "OWN_PLOT", OWNER_LOADING = "OWNER_LOADING", OWNER_OFFLINE = "OWNER_OFFLINE",
	PAID_RANDOM_RESTRICTED = "PAID_RANDOM_RESTRICTED", PLOT_EMPTY = "PLOT_EMPTY", POLICY_PENDING = "POLICY_PENDING",
	PROTECTED_STOCK = "PROTECTED_STOCK", PROTECTED = "PROTECTED", QUOTE_CHANGED = "QUOTE_CHANGED",
	TARGET_BUSY = "TARGET_BUSY", TARGET_GONE = "TARGET_GONE", TARGET_UNAVAILABLE = "TARGET_UNAVAILABLE",
	TOO_FAR = "TOO_FAR", VICTIM_COOLDOWN = "VICTIM_COOLDOWN", VICTIM_HIT_CAP = "VICTIM_HIT_CAP",
})

export type FieldKind = "id" | "version" | "quantity" | "boolean" | "currency" | "raidKind" | "gearSlot" | "idList"
export type ActionSpec = { owner: string, fields: {[string]: FieldKind} }

local function action(owner: string, fields: {[string]: FieldKind}): ActionSpec
	return table.freeze({ owner = owner, fields = table.freeze(fields) })
end

local Actions: {[string]: ActionSpec} = table.freeze({
	["State.Get"] = action("A", { contractVersion = "version" }),
	["Shop.BuyMaterial"] = action("A", { materialId = "id", quantity = "quantity" }),
	["Recipe.Select"] = action("A", { recipeId = "id" }),
	["Recipe.Unlock"] = action("A", { recipeId = "id" }),
	["Recipe.Upgrade"] = action("A", { recipeId = "id" }),
	["House.Upgrade"] = action("A", {}),
	["Franchise.Preview"] = action("A", {}),
	["Franchise.Attempt"] = action("A", { quoteId = "id", useProtection = "boolean" }),
	["Franchise.BuyProtection"] = action("A", { currency = "currency", quantity = "quantity" }),
	["Ranking.Get"] = action("A", { boardId = "id" }),
	["Commerce.GetCatalog"] = action("A", {}),

	["Worker.Recruit"] = action("B", { poolId = "id", quoteId = "id" }),
	["Worker.Equip"] = action("B", { workerUid = "id", slotId = "id" }),
	["Worker.Unequip"] = action("B", { slotId = "id" }),
	["Worker.Upgrade"] = action("B", { workerUid = "id" }),
	["Worker.UpgradeAbility"] = action("B", { workerUid = "id" }),
	["Worker.BuySlot"] = action("B", {}),
	["Worker.Fuse"] = action("B", { workerUids = "idList" }),
	["Security.Upgrade"] = action("B", {}),
	["Raid.Inspect"] = action("B", { plotId = "id", kind = "raidKind" }),
	["Raid.Start"] = action("B", { plotId = "id", kind = "raidKind", targetId = "id" }),
	["Raid.Cancel"] = action("B", { raidId = "id" }),
	["Raid.Upgrade"] = action("B", { upgradeId = "id" }),
	["Raid.UpgradeMastery"] = action("B", { materialId = "id" }),
	["Raid.Equip"] = action("B", { slotId = "gearSlot", itemId = "id" }),
	["Raid.ActivateSkill"] = action("B", {}),
	["Luck.Preview"] = action("B", {}),
	["Luck.Upgrade"] = action("B", { quoteId = "id" }),
	["Quest.Claim"] = action("B", { questId = "id" }),

	["Balloon.Buy"] = action("C", { balloonId = "id" }),
	["Balloon.Equip"] = action("C", { balloonId = "id", slotId = "id" }),
	["Balloon.Unequip"] = action("C", { slotId = "id" }),
	["Balloon.Upgrade"] = action("C", { balloonId = "id" }),
	["Cosmetic.Buy"] = action("C", { cosmeticId = "id" }),
	["Cosmetic.Apply"] = action("C", { cosmeticId = "id", targetId = "id" }),
})

return table.freeze({
	contractVersion = 2,
	schemaVersion = 1,
	remotesFolder = "TycoonRemotes",
	actionRemote = "Action",
	updateRemote = "Update",
	Actions = Actions,
	Topics = Topics,
	Errors = Errors,
	Events = Events,
})
