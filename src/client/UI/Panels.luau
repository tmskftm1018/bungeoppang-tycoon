--!strict
-- src/client/UI/Panels.luau
-- C 소유: 전체 메뉴 모달(재료, 레시피, 집·보안·약탈장비, 알바생, 운, 프랜차이즈, 풍선/스킨, 약탈조사, 퀘스트, 랭킹, 유료상점)

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")

local Theme = require(script.Parent.Theme)

local Panels = {}
Panels.__index = Panels

local MENU_TITLES: { [string]: string } = {
	Materials = "재료 상점",
	Recipes = "레시피 관리",
	Upgrades = "집 · 보안 · 약탈 장비",
	Workers = "알바생 모집 · 배치 · 도감",
	Luck = "운 강화",
	Franchise = "프랜차이즈 · 방어권",
	Balloons = "설치형 풍선 · 외형 스킨",
	RaidInspect = "옆 가게 약탈 대상 선택",
	Quests = "퀘스트",
	Ranking = "랭킹",
	Commerce = "유료 상점",
}

function Panels.new(rootGui: ScreenGui, store: any, net: any)
	local self = setmetatable({}, Panels)
	self._rootGui = rootGui
	self._store = store
	self._net = net
	self._selectedFuseUids = {} :: { [string]: boolean }
	self:_buildFrame()
	self:_bind()
	return self
end

function Panels:_buildFrame()
	local modal = Instance.new("Frame")
	modal.Name = "MenuModal"
	modal.Visible = false
	modal.AnchorPoint = Vector2.new(0.5, 0.5)
	modal.Position = UDim2.fromScale(0.5, 0.52)
	modal.Size = UDim2.new(0.92, 0, 0.64, 0)
	modal.BackgroundColor3 = Theme.Colors.BgPanel
	modal.Parent = self._rootGui
	Theme.corner(modal, 12)
	Theme.padding(modal, 12)

	local sizeConstraint = Instance.new("UISizeConstraint")
	sizeConstraint.MaxSize = Vector2.new(640, 560)
	sizeConstraint.Parent = modal

	local header = Instance.new("Frame")
	header.BackgroundTransparency = 1
	header.Size = UDim2.new(1, 0, 0, 44)
	header.Parent = modal

	self._titleLabel = Theme.label(header, "", 18, Theme.Colors.Accent, true)
	self._titleLabel.AutomaticSize = Enum.AutomaticSize.None
	self._titleLabel.Size = UDim2.new(1, -66, 1, 0)

	local closeBtn = Theme.button(header, "닫기", Theme.Colors.Danger, function()
		self._store:setActiveMenu(nil)
	end, false)
	closeBtn.Size = UDim2.new(0, 60, 0, 44)
	closeBtn.AnchorPoint = Vector2.new(1, 0)
	closeBtn.Position = UDim2.new(1, 0, 0, 0)

	local body = Instance.new("ScrollingFrame")
	body.Name = "BodyScroll"
	body.Position = UDim2.new(0, 0, 0, 52)
	body.Size = UDim2.new(1, 0, 1, -52)
	body.BackgroundTransparency = 1
	body.AutomaticCanvasSize = Enum.AutomaticSize.Y
	body.CanvasSize = UDim2.new(0, 0, 0, 0)
	body.ScrollBarThickness = 6
	body.Parent = modal
	Theme.listLayout(body, 10)
	Theme.padding(body, 4)

	self._modal = modal
	self._body = body
end

function Panels:_bind()
	self._store:subscribe("menu", function(menuId: string?)
		self:_onMenuChanged(menuId)
	end)
	self._store:subscribe("snapshot", function()
		if self._store.activeMenu then
			self:render()
		end
	end)
	self._store:subscribe("pending", function()
		if self._store.activeMenu then
			self:render()
		end
	end)
end

function Panels:_onMenuChanged(menuId: string?)
	self._modal.Visible = (menuId ~= nil)
	if not menuId then
		return
	end
	self._titleLabel.Text = MENU_TITLES[menuId] or menuId

	if menuId == "Franchise" then
		self:_fetchFranchisePreview()
	elseif menuId == "Luck" then
		self:_fetchLuckPreview()
	elseif menuId == "Ranking" then
		self:_fetchRanking("wealth")
	elseif menuId == "Commerce" then
		self:_fetchCommerceCatalog()
	end
	self:render()
end

function Panels:_fetchFranchisePreview()
	self._net:request("Franchise.Preview", {}, function(res: any)
		if res.ok then
			self._store.franchisePreview = res.data
			self:render()
		end
	end, "Franchise.Preview")
end

function Panels:_fetchLuckPreview()
	self._net:request("Luck.Preview", {}, function(res: any)
		if res.ok then
			self._store.luckPreview = res.data
			self:render()
		end
	end, "Luck.Preview")
end

function Panels:_fetchRanking(boardId: string)
	self._net:request("Ranking.Get", { boardId = boardId }, function(res: any)
		if res.ok and res.data then
			self._store.rankingByBoard[boardId] = res.data
			self:render()
		end
	end, "Ranking.Get:" .. boardId)
end

function Panels:_fetchCommerceCatalog()
	self._net:request("Commerce.GetCatalog", {}, function(res: any)
		if res.ok and res.data then
			self._store.commerceCatalog = res.data
			self:render()
		end
	end, "Commerce.GetCatalog")
end

function Panels:_clearBody()
	for _, child in ipairs(self._body:GetChildren()) do
		if not child:IsA("UIListLayout") and not child:IsA("UIPadding") then
			child:Destroy()
		end
	end
end

function Panels:render()
	self:_clearBody()
	local menuId = self._store.activeMenu
	local snap = self._store.snapshot
	if not menuId then
		return
	end
	if not snap then
		Theme.label(self._body, "서버 데이터를 불러오는 중입니다...", 15, Theme.Colors.TextMuted)
		return
	end

	if menuId == "Materials" then
		self:_renderMaterials(snap)
	elseif menuId == "Recipes" then
		self:_renderRecipes(snap)
	elseif menuId == "Upgrades" then
		self:_renderUpgrades(snap)
	elseif menuId == "Workers" then
		self:_renderWorkers(snap)
	elseif menuId == "Luck" then
		self:_renderLuck()
	elseif menuId == "Franchise" then
		self:_renderFranchise(snap)
	elseif menuId == "Balloons" then
		self:_renderBalloons(snap)
	elseif menuId == "RaidInspect" then
		self:_renderRaidInspect()
	elseif menuId == "Quests" then
		self:_renderQuests(snap)
	elseif menuId == "Ranking" then
		self:_renderRanking()
	elseif menuId == "Commerce" then
		self:_renderCommerce()
	end
end

function Panels:_renderMaterials(snap: any)
	local materials = (snap.catalog and snap.catalog.economy and snap.catalog.economy.materials) or {}
	local owned = (snap.self.inventory and snap.self.inventory.materialsById) or {}
	for _, mat in ipairs(materials) do
		local card = Theme.card(self._body)
		local qty = owned[mat.id] or 0
		local priceAmt = mat.price and mat.price.amount or 0
		Theme.label(card, string.format("%s (%s) - 보유: %d", mat.labelKey, mat.id, qty), 15, Theme.Colors.TextMain, true)
		Theme.label(card, string.format("단가: %s %s", Theme.formatNumber(priceAmt), mat.price and mat.price.currency or "money"), 13, Theme.Colors.TextMuted)
		Theme.button(card, string.format("10개 구매 (%s)", Theme.formatNumber(priceAmt * 10)), Theme.Colors.Primary, function()
			self._net:request("Shop.BuyMaterial", { materialId = mat.id, quantity = 10 }, nil, "Shop.BuyMaterial:" .. mat.id)
		end, (not mat.available) or self._store:isPending("Shop.BuyMaterial:" .. mat.id))
	end
end

function Panels:_renderRecipes(snap: any)
	local recipes = (snap.catalog and snap.catalog.economy and snap.catalog.economy.recipes) or {}
	local selfRecipes = snap.self.recipes or {}
	local perm = selfRecipes.permanentById or {}
	local temp = selfRecipes.temporaryById or {}
	local stock = (snap.self.inventory and snap.self.inventory.stockByRecipeId) or {}
	local serverUnix = self._store:getServerUnixNow()

	for _, rec in ipairs(recipes) do
		local card = Theme.card(self._body)
		local isSelected = (selfRecipes.selectedId == rec.id)
		local permInfo = perm[rec.id]
		local tempInfo = temp[rec.id]
		local ingParts = {}
		for matId, need in pairs(rec.ingredientsById or {}) do
			table.insert(ingParts, string.format("%s x%d", matId, need))
		end

		local statusTag = if isSelected then "[선택됨] " else ""
		Theme.label(card, string.format("%s%s (진열 재고: %d)", statusTag, rec.labelKey, stock[rec.id] or 0), 15, Theme.Colors.TextMain, true)
		Theme.label(card, "필요 재료: " .. (if #ingParts > 0 then table.concat(ingParts, ", ") else "없음"), 13, Theme.Colors.TextMuted)

		if tempInfo and typeof(tempInfo.expiresAt) == "number" then
			local remain = tempInfo.expiresAt - serverUnix
			local expText = if remain > 0
				then "임시 레시피 남은 시간: " .. Theme.formatDuration(remain)
				else "[만료됨] 추가 생산 불가 (기존 재고 판매 가능)"
			Theme.label(card, expText, 13, Theme.Colors.Warning, true)
		end

		if permInfo or (tempInfo and (tempInfo.expiresAt or 0) > serverUnix) then
			Theme.button(card, if isSelected then "생산 선택 중" else "레시피 선택", Theme.Colors.Success, function()
				self._net:request("Recipe.Select", { recipeId = rec.id }, nil, "Recipe.Select:" .. rec.id)
			end, isSelected)
			if permInfo then
				Theme.button(card, string.format("레시피 강화 (현재 Lv.%d)", permInfo.level or 1), Theme.Colors.Primary, function()
					self._net:request("Recipe.Upgrade", { recipeId = rec.id }, nil, "Recipe.Upgrade:" .. rec.id)
				end, self._store:isPending("Recipe.Upgrade:" .. rec.id))
			end
		else
			local priceText = if rec.price then Theme.formatNumber(rec.price.amount) else "-"
			Theme.button(card, string.format("해금 (%s)", priceText), Theme.Colors.Accent, function()
				self._net:request("Recipe.Unlock", { recipeId = rec.id }, nil, "Recipe.Unlock:" .. rec.id)
			end, not rec.available)
		end
	end
end

function Panels:_renderUpgrades(snap: any)
	local houseLevel = (snap.self.progression and snap.self.progression.houseLevel) or 1
	local secLevel = (snap.self.growth and snap.self.growth.securityLevel) or 0
	local houseLevels = (snap.catalog and snap.catalog.economy and snap.catalog.economy.houseLevels) or {}
	local nextHouse = houseLevels[1]
	local nextHouseCost = if nextHouse and nextHouse.price then Theme.formatNumber(nextHouse.price.amount) else "최대"

	local houseCard = Theme.card(self._body)
	Theme.label(houseCard, string.format("가게 확장 (현재 %d단계 / 최대 8단계)", houseLevel), 15, Theme.Colors.TextMain, true)
	Theme.button(houseCard, string.format("가게 업그레이드 (%s)", nextHouseCost), Theme.Colors.Accent, function()
		self._net:request("House.Upgrade", {}, nil, "House.Upgrade")
	end, houseLevel >= 8 or self._store:isPending("House.Upgrade"))

	local secCard = Theme.card(self._body)
	Theme.label(secCard, string.format("가게 보안 (현재 Lv.%d)", secLevel), 15, Theme.Colors.TextMain, true)
	Theme.button(secCard, "보안 강화", Theme.Colors.Primary, function()
		self._net:request("Security.Upgrade", {}, nil, "Security.Upgrade")
	end, self._store:isPending("Security.Upgrade"))

	local skillCard = Theme.card(self._body)
	Theme.label(skillCard, "약탈 액티브 스킬", 15, Theme.Colors.TextMain, true)
	Theme.button(skillCard, "약탈 스킬 발동", Theme.Colors.Warning, function()
		self._net:request("Raid.ActivateSkill", {}, nil, "Raid.ActivateSkill")
	end, self._store:isPending("Raid.ActivateSkill"))

	local raidUpgrades = (snap.catalog and snap.catalog.growth and snap.catalog.growth.raidUpgrades) or {}
	for _, up in ipairs(raidUpgrades) do
		local card = Theme.card(self._body)
		Theme.label(card, string.format("약탈 장비: %s", up.labelKey), 15, Theme.Colors.TextMain, true)
		Theme.button(card, "강화/구매", Theme.Colors.Primary, function()
			self._net:request("Raid.Upgrade", { upgradeId = up.id }, nil, "Raid.Upgrade:" .. up.id)
		end, not up.available)
		if up.slotId == "tool" or up.slotId == "gloves" then
			Theme.button(card, string.format("%s 슬롯 장착", up.slotId), Theme.Colors.Success, function()
				self._net:request("Raid.Equip", { slotId = up.slotId, itemId = up.id }, nil, "Raid.Equip:" .. up.id)
			end, false)
		end
	end
end

function Panels:_renderWorkers(snap: any)
	local growth = snap.self.growth or {}
	local pools = (snap.catalog and snap.catalog.growth and snap.catalog.growth.recruitPools) or {}
	local slots = (snap.catalog and snap.catalog.growth and snap.catalog.growth.workerSlots) or {}

	for _, pool in ipairs(pools) do
		local card = Theme.card(self._body)
		Theme.label(card, string.format("모집: %s", pool.labelKey), 15, Theme.Colors.Accent, true)
		if typeof(pool.outcomes) == "table" then
			local odds = {}
			for _, o in ipairs(pool.outcomes) do
				table.insert(odds, string.format("%s(%s): %.0f%%", o.workerId, o.rarityId, (o.chance or 0) * 100))
			end
			Theme.label(card, "개별 확률: " .. table.concat(odds, " | "), 12, Theme.Colors.TextMuted)
		end
		if not pool.available and pool.reasonCode then
			Theme.label(card, "모집 불가: " .. pool.reasonCode, 13, Theme.Colors.Danger, true)
		end
		Theme.button(card, "알바생 모집", Theme.Colors.Primary, function()
			self._net:request("Worker.Recruit", { poolId = pool.id, quoteId = pool.quoteId }, function(res: any)
				if res.ok and res.data then
					self._store:pushToast("success", string.format("획득: [%s] %s", res.data.rarityId, res.data.workerId))
				elseif res.errorCode == "CONFLICT" then
					self._net:request("State.Get", { contractVersion = 2 }, nil, "State.Refresh")
				end
			end, "Worker.Recruit:" .. pool.id)
		end, not pool.available)
	end

	local firstAvailableSlotId = if #slots > 0 then slots[1].id else "slot_1"
	local equipped = growth.equippedBySlot or {}
	local workersByUid = growth.workersByUid or {}

	local bagCard = Theme.card(self._body)
	local discoveredCount = 0
	for _ in pairs(growth.discoveredWorkerIds or {}) do
		discoveredCount += 1
	end
	Theme.label(bagCard, string.format("보유 알바생 & 도감 (%d종 발견)", discoveredCount), 15, Theme.Colors.TextMain, true)

	local selectedList = {}
	for uid in pairs(self._selectedFuseUids) do
		if workersByUid[uid] then
			table.insert(selectedList, uid)
		end
	end
	if #selectedList >= 2 then
		Theme.button(bagCard, string.format("선택한 %d명 합성", #selectedList), Theme.Colors.Warning, function()
			self._net:request("Worker.Fuse", { workerUids = selectedList }, function(res: any)
				if res.ok then
					self._selectedFuseUids = {}
				end
			end, "Worker.Fuse")
		end, false)
	end

	for uid, w in pairs(workersByUid) do
		local card = Theme.card(self._body)
		local equippedSlot: string? = nil
		for sid, eUid in pairs(equipped) do
			if eUid == uid then
				equippedSlot = sid
				break
			end
		end
		Theme.label(card, string.format("[%s] %s Lv.%d %s", w.rarityId, w.workerId, w.level or 1, if equippedSlot then "(배치:" .. equippedSlot .. ")" else ""), 14, Theme.Colors.TextMain, true)
		if equippedSlot then
			Theme.button(card, "배치 해제", Theme.Colors.Danger, function()
				self._net:request("Worker.Unequip", { slotId = equippedSlot }, nil, "Worker.Unequip:" .. equippedSlot)
			end, false)
		else
			Theme.button(card, "슬롯 배치", Theme.Colors.Success, function()
				self._net:request("Worker.Equip", { workerUid = uid, slotId = firstAvailableSlotId }, nil, "Worker.Equip:" .. uid)
			end, false)
		end
		Theme.button(card, "알바생 강화", Theme.Colors.Primary, function()
			self._net:request("Worker.Upgrade", { workerUid = uid }, nil, "Worker.Upgrade:" .. uid)
		end, false)
		local isPicked = self._selectedFuseUids[uid] == true
		Theme.button(card, if isPicked then "합성 선택 해제" else "합성 대상 선택", Theme.Colors.BgDark, function()
			self._selectedFuseUids[uid] = if isPicked then nil else true
			self:render()
		end, false)
	end
end

function Panels:_renderLuck()
	local preview = self._store.luckPreview
	local card = Theme.card(self._body)
	if not preview then
		Theme.label(card, "운 견적 정보를 불러오는 중...", 14, Theme.Colors.TextMuted)
		return
	end
	Theme.label(card, string.format("다음 운 레벨: Lv.%d", preview.nextLevel or 1), 16, Theme.Colors.Accent, true)
	Theme.label(card, string.format("비용: %s  |  성공 확률: %.1f%%", Theme.formatNumber(preview.cost), (preview.chance or 0) * 100), 14, Theme.Colors.TextMain)
	if not preview.canAttempt and preview.reasonCode then
		Theme.label(card, "강화 불가: " .. preview.reasonCode, 13, Theme.Colors.Danger, true)
	end
	Theme.button(card, "운 강화 시도", Theme.Colors.Primary, function()
		self._net:request("Luck.Upgrade", { quoteId = preview.quoteId }, function(res: any)
			if res.ok and res.data then
				local msg = if res.data.outcome == "succeeded" then "운 강화 성공!" else "운 강화 실패"
				self._store:pushToast(if res.data.outcome == "succeeded" then "success" else "warning", msg)
				self:_fetchLuckPreview()
			elseif res.errorCode == "CONFLICT" then
				self:_fetchLuckPreview()
			end
		end, "Luck.Upgrade")
	end, not preview.canAttempt)
end

function Panels:_renderFranchise(snap: any)
	local preview = self._store.franchisePreview
	local franchise = snap.self.franchise or {}

	local infoCard = Theme.card(self._body)
	Theme.label(infoCard, string.format("보유 지점: %d  |  방어권: %d개", franchise.openedCount or 0, franchise.protectionTickets or 0), 15, Theme.Colors.TextMain, true)
	Theme.button(infoCard, "방어권 1개 구매 (800원)", Theme.Colors.BgDark, function()
		self._net:request("Franchise.BuyProtection", { currency = "money", quantity = 1 }, function()
			self:_fetchFranchisePreview()
		end, "Franchise.BuyProtection")
	end, false)

	local tryCard = Theme.card(self._body)
	if not preview then
		Theme.label(tryCard, "프랜차이즈 견적을 불러오는 중...", 14, Theme.Colors.TextMuted)
		return
	end
	Theme.label(tryCard, string.format("다음 지점: %d호점 | 비용: %s | 확률: %.1f%%", preview.nextLevel or 1, Theme.formatNumber(preview.cost), (preview.chance or 0) * 100), 14, Theme.Colors.Accent, true)
	local function attempt(useProtection: boolean)
		self._net:request("Franchise.Attempt", { quoteId = preview.quoteId, useProtection = useProtection }, function(res: any)
			if res.ok and res.data then
				local msg = if res.data.outcome == "succeeded" then "프랜차이즈 확장 성공!" else "프랜차이즈 시도 실패"
				self._store:pushToast(if res.data.outcome == "succeeded" then "success" else "warning", msg)
				self:_fetchFranchisePreview()
			elseif res.errorCode == "CONFLICT" then
				self:_fetchFranchisePreview()
			end
		end, "Franchise.Attempt")
	end
	Theme.button(tryCard, "일반 도전", Theme.Colors.Primary, function()
		attempt(false)
	end, not preview.canAttempt)
	Theme.button(tryCard, "방어권 사용 도전", Theme.Colors.Success, function()
		attempt(true)
	end, (not preview.canAttempt) or (not preview.protectionAvailable))
end

function Panels:_renderBalloons(snap: any)
	local worldCat = (snap.catalog and snap.catalog.world) or {}
	local worldSelf = snap.self.world or {}
	local owned = worldSelf.balloonOwnedById or {}
	local equipped = worldSelf.balloonEquippedBySlot or {}
	local slots = worldCat.balloonSlots or {}

	local unlockedSlotIds = {}
	for _, s in ipairs(slots) do
		if s.available then
			table.insert(unlockedSlotIds, s.id)
		end
	end
	local defaultSlotId = unlockedSlotIds[1] or "balloon_1"
	for _, sid in ipairs(unlockedSlotIds) do
		if not equipped[sid] then
			defaultSlotId = sid
			break
		end
	end

	local slotCard = Theme.card(self._body)
	Theme.label(slotCard, "가게 앞 풍선 슬롯 현황", 15, Theme.Colors.Accent, true)
	for _, s in ipairs(slots) do
		local eqId = equipped[s.id]
		Theme.label(slotCard, string.format("%s (%s): %s", s.labelKey, s.id, if eqId then eqId elseif s.available then "비어 있음" else "[잠금 - 가게 확장 필요]"), 13, Theme.Colors.TextMain)
		if eqId then
			Theme.button(slotCard, s.labelKey .. " 회수", Theme.Colors.Danger, function()
				self._net:request("Balloon.Unequip", { slotId = s.id }, nil, "Balloon.Unequip:" .. s.id)
			end, false)
		end
	end

	for _, b in ipairs(worldCat.balloons or {}) do
		local card = Theme.card(self._body)
		local ownInfo = owned[b.id]
		Theme.label(card, string.format("%s %s", b.labelKey, if ownInfo then string.format("(Lv.%d)", ownInfo.level or 1) else ""), 15, Theme.Colors.TextMain, true)
		Theme.label(card, string.format("유입 +%.0f%% | 판매 +%.0f%% (필요 가게 %d단계)", (b.arrivalBonus or 0) * 100, (b.saleBonus or 0) * 100, b.minHouseLevel or 1), 13, Theme.Colors.TextMuted)
		if ownInfo then
			Theme.button(card, defaultSlotId .. " 슬롯에 설치/교체", Theme.Colors.Success, function()
				self._net:request("Balloon.Equip", { balloonId = b.id, slotId = defaultSlotId }, nil, "Balloon.Equip:" .. b.id)
			end, false)
			if b.upgradePrice then
				Theme.button(card, string.format("풍선 강화 (%s)", Theme.formatNumber(b.upgradePrice.amount)), Theme.Colors.Primary, function()
					self._net:request("Balloon.Upgrade", { balloonId = b.id }, nil, "Balloon.Upgrade:" .. b.id)
				end, false)
			end
		else
			Theme.button(card, string.format("구매 (%s)", Theme.formatNumber(b.price and b.price.amount or 0)), Theme.Colors.Accent, function()
				self._net:request("Balloon.Buy", { balloonId = b.id }, nil, "Balloon.Buy:" .. b.id)
			end, not b.available)
		end
	end

	for _, cos in ipairs(worldCat.cosmetics or {}) do
		local card = Theme.card(self._body)
		Theme.label(card, string.format("[스킨] %s (%s)", cos.labelKey, cos.targetType), 14, Theme.Colors.TextMain, true)
		if cos.owned then
			local applyTarget = if cos.targetType == "shop" then "shop" else next(owned)
			Theme.button(card, "스킨 적용", Theme.Colors.Primary, function()
				if applyTarget then
					self._net:request("Cosmetic.Apply", { cosmeticId = cos.id, targetId = applyTarget }, nil, "Cosmetic.Apply:" .. cos.id)
				end
			end, applyTarget == nil)
		else
			Theme.button(card, string.format("스킨 구매 (%s)", Theme.formatNumber(cos.price and cos.price.amount or 0)), Theme.Colors.Accent, function()
				self._net:request("Cosmetic.Buy", { cosmeticId = cos.id }, nil, "Cosmetic.Buy:" .. cos.id)
			end, not cos.available)
		end
	end
end

function Panels:_renderRaidInspect()
	local state = self._store.raidInspectState
	if not state then
		Theme.label(self._body, "조사된 가게 정보가 없습니다.", 14, Theme.Colors.TextMuted)
		return
	end
	Theme.label(self._body, string.format("대상 가게: %s (%s 약탈)", state.plotId, state.kind == "recipe" and "레시피" or "재료"), 15, Theme.Colors.Accent, true)
	if #state.targets == 0 then
		Theme.label(self._body, "현재 약탈 가능한 항목이 없습니다.", 14, Theme.Colors.TextMuted)
		return
	end
	for _, target in ipairs(state.targets) do
		local card = Theme.card(self._body)
		Theme.label(card, string.format("%s (%s)", target.labelKey, target.id), 15, Theme.Colors.TextMain, true)
		Theme.button(card, "약탈 시작", Theme.Colors.Danger, function()
			self._net:request("Raid.Start", {
				plotId = state.plotId,
				kind = state.kind,
				targetId = target.id,
			}, function(res: any)
				if res.ok then
					self._store:setActiveMenu(nil)
				end
			end, "Raid.Start:" .. state.plotId)
		end, false)
	end
end

function Panels:_renderQuests(snap: any)
	local quests = (snap.catalog and snap.catalog.growth and snap.catalog.growth.quests) or {}
	local progress = (snap.self.growth and snap.self.growth.questProgress) or {}
	for _, q in ipairs(quests) do
		local card = Theme.card(self._body)
		local p = progress[q.id]
		local claimed = p and p.claimed == true
		local completed = p and p.completed == true
		Theme.label(card, string.format("%s %s", q.labelKey, if claimed then "[수령완료]" elseif completed then "[보상가능]" else "[진행중]"), 15, Theme.Colors.TextMain, true)
		Theme.button(card, if claimed then "완료" else "보상 받기", Theme.Colors.Success, function()
			self._net:request("Quest.Claim", { questId = q.id }, nil, "Quest.Claim:" .. q.id)
		end, claimed or not completed)
	end
end

function Panels:_renderRanking()
	local board = self._store.rankingByBoard["wealth"]
	if not board then
		Theme.label(self._body, "랭킹을 불러오는 중...", 14, Theme.Colors.TextMuted)
		return
	end
	for _, entry in ipairs(board.entries or {}) do
		local card = Theme.card(self._body)
		Theme.label(card, string.format("#%d  %s  —  %s", entry.rank, entry.displayName, Theme.formatNumber(entry.value)), 15, Theme.Colors.TextMain, true)
	end
end

function Panels:_renderCommerce()
	local catalog = self._store.commerceCatalog
	if not catalog then
		Theme.label(self._body, "상품 카탈로그를 불러오는 중...", 14, Theme.Colors.TextMuted)
		return
	end
	local player = Players.LocalPlayer
	for _, prod in ipairs(catalog.products or {}) do
		local card = Theme.card(self._body)
		Theme.label(card, string.format("%s (%s)", prod.labelKey, prod.kind), 15, Theme.Colors.TextMain, true)
		Theme.button(card, "구매하기", Theme.Colors.Accent, function()
			if not player or not prod.robloxId then
				self._store:pushToast("info", "테스트 환경에서는 실제 결제 ID가 연결되지 않았습니다.")
				return
			end
			if prod.kind == "pass" then
				MarketplaceService:PromptGamePassPurchase(player, prod.robloxId)
			elseif prod.kind == "developerProduct" then
				MarketplaceService:PromptProductPurchase(player, prod.robloxId)
			end
		end, not prod.available)
	end
end

return Panels
