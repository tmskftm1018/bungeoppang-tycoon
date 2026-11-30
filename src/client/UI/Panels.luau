--!strict
-- src/client/UI/Panels.luau
-- C 소유: 전체 메뉴 모달(재료, 레시피, 집·보안·약탈장비, 알바생, 운, 프랜차이즈, 풍선/스킨, 약탈조사, 퀘스트, 랭킹, 유료상점)

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")

local Theme = require(script.Parent.Theme)
local Labels = require(script.Parent.Labels)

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
	self._rankingBoard = "wealth"
	self._recruitOdds = {} :: { [string]: boolean }
	self._showWorkerIndex = false
	self._workerSlot = nil :: string?
	self._balloonSlot = nil :: string?
	self._renderedMenu = nil :: string?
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
		self:_fetchRanking(self._rankingBoard)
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
	local menuId = self._store.activeMenu
	local snap = self._store.snapshot
	local scroll = if self._renderedMenu == menuId then self._body.CanvasPosition else Vector2.zero
	self._renderedMenu = menuId
	self:_clearBody()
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
	task.defer(function()
		if self._renderedMenu == menuId then self._body.CanvasPosition = scroll end
	end)
end

function Panels:_renderMaterials(snap: any)
	local materials = (snap.catalog and snap.catalog.economy and snap.catalog.economy.materials) or {}
	local owned = (snap.self.inventory and snap.self.inventory.materialsById) or {}
	for _, mat in ipairs(materials) do
		local card = Theme.card(self._body)
		local qty = owned[mat.id] or 0
		local priceAmt = mat.price and mat.price.amount or 0
		Theme.label(card, string.format("%s · 보유 %d개", Labels.name(mat.id), qty), 15, Theme.Colors.TextMain, true)
		for _, amount in ipairs({ 1, 10 }) do
			Theme.button(card, string.format("%d개 구매 (%s원)", amount, Theme.formatNumber(priceAmt * amount)), Theme.Colors.Primary, function()
				self._net:request("Shop.BuyMaterial", { materialId = mat.id, quantity = amount }, nil, "Shop.BuyMaterial:" .. mat.id)
			end, (not mat.available) or self._store:isPending("Shop.BuyMaterial:" .. mat.id))
		end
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
			table.insert(ingParts, string.format("%s ×%d", Labels.name(matId), need))
		end

		local statusTag = if isSelected then "[선택됨] " else ""
		Theme.label(card, string.format("%s%s (%s) · 진열 %d개", statusTag, Labels.name(rec.labelKey),
			Labels.name(rec.tierId), stock[rec.id] or 0), 15, Theme.Colors.TextMain, true)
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
				Theme.button(card, if (permInfo.level or 1) >= (rec.maxLevel or 10) then "최대 강화" else
					string.format("Lv.%d 강화 (%s원)", permInfo.level or 1, Theme.formatNumber(rec.price and rec.price.amount)), Theme.Colors.Primary, function()
					self._net:request("Recipe.Upgrade", { recipeId = rec.id }, nil, "Recipe.Upgrade:" .. rec.id)
				end, (permInfo.level or 1) >= (rec.maxLevel or 10) or self._store:isPending("Recipe.Upgrade:" .. rec.id))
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
	local nextHouse = houseLevels[houseLevel + 1]
	local nextHouseCost = if nextHouse and nextHouse.price then Theme.formatNumber(nextHouse.price.amount) else "최대"

	local houseCard = Theme.card(self._body)
	Theme.label(houseCard, string.format("가게 확장 (현재 %d단계 / 최대 8단계)", houseLevel), 15, Theme.Colors.TextMain, true)
	if nextHouse then
		Theme.label(houseCard, string.format("%s · 동시 생산 %d개", nextHouse.name or nextHouse.labelKey, nextHouse.productionLines or 1),
			14, Theme.Colors.TextMuted)
	end
	Theme.button(houseCard, string.format("가게 업그레이드 (%s)", nextHouseCost), Theme.Colors.Accent, function()
		self._net:request("House.Upgrade", {}, nil, "House.Upgrade")
	end, houseLevel >= 8 or self._store:isPending("House.Upgrade"))

	local secCard = Theme.card(self._body)
	local growthCatalog = (snap.catalog and snap.catalog.growth) or {}
	local security = growthCatalog.securityLevels or {}
	local nextSecurity = security[secLevel + 1]
	Theme.label(secCard, string.format("가게 보안 · Lv.%d %s", secLevel, Labels.name(security[secLevel] and security[secLevel].id)), 15, Theme.Colors.TextMain, true)
	if nextSecurity then
		Theme.label(secCard, string.format("%s · 약탈 시간 +%d초 · 성공률 −%s · 도난량 −%s",
			Labels.name(nextSecurity.id), nextSecurity.addSeconds, Labels.chance(nextSecurity.successPenalty),
			Labels.chance(nextSecurity.quantityReduction)), 13, Theme.Colors.TextMuted)
	end
	Theme.button(secCard, if nextSecurity then "보안 강화 (" .. Theme.formatNumber(nextSecurity.price.amount) .. "원)" else "최대 보안", Theme.Colors.Primary, function()
		self._net:request("Security.Upgrade", {}, nil, "Security.Upgrade")
	end, nextSecurity == nil or self._store:isPending("Security.Upgrade"))

	local unixNow = self._store:getServerUnixNow()
	local raidUpgrades = growthCatalog.raidUpgrades or {}
	for _, up in ipairs(raidUpgrades) do
		local card = Theme.card(self._body)
		Theme.label(card, string.format("%s · Lv.%d · 단축 %s", Labels.name(up.id), up.level or 0, Labels.chance(up.reduction)), 15, Theme.Colors.TextMain, true)
		Theme.button(card, if up.price then "강화·구매 (" .. Theme.formatNumber(up.price.amount) .. "원)" else "최대 강화", Theme.Colors.Primary, function()
			self._net:request("Raid.Upgrade", { upgradeId = up.id }, nil, "Raid.Upgrade:" .. up.id)
		end, not up.available)
		if up.slotId == "tool" or up.slotId == "gloves" then
			local itemId = if up.equipped then "none" else up.id
			Theme.button(card, if up.equipped then "장착 해제" else "장착", Theme.Colors.Success, function()
				self._net:request("Raid.Equip", { slotId = up.slotId, itemId = itemId }, nil, "Raid.Equip:" .. up.slotId)
			end, (up.level or 0) == 0)
		elseif up.kind == "skill" then
			local active = math.max(0, (up.activeUntil or 0) - unixNow)
			local cooldown = math.max(0, (up.readyAt or 0) - unixNow)
			Theme.label(card, if active > 0 then "발동 중 · " .. Theme.formatDuration(active)
				elseif cooldown > 0 then "재사용까지 " .. Theme.formatDuration(cooldown)
				else string.format("지속 %d초 · 재사용 %d초", up.duration or 0, up.cooldown or 0), 13, Theme.Colors.TextMuted)
			Theme.button(card, "집중 수집 발동", Theme.Colors.Warning, function()
				self._net:request("Raid.ActivateSkill", {}, nil, "Raid.ActivateSkill")
			end, (up.level or 0) == 0 or cooldown > 0)
		end
	end
	local mastery = (growthCatalog.raidStatus or {}).masteryById or {}
	local masteryCard = Theme.card(self._body)
	Theme.label(masteryCard, "재료별 숙련도", 15, Theme.Colors.Accent, true)
	if not next(mastery) then
		Theme.label(masteryCard, "약탈로 재료를 얻으면 해당 재료의 숙련도가 열립니다.", 13, Theme.Colors.TextMuted)
	end
	for materialId, entry in pairs(mastery) do
		Theme.label(masteryCard, string.format("%s · 획득 %d회 · 단축 %s", Labels.name(materialId), entry.successes,
			Labels.chance(entry.reduction)), 13, Theme.Colors.TextMain)
		if entry.price then
			Theme.button(masteryCard, "숙련 강화 (" .. Theme.formatNumber(entry.price) .. "원)", Theme.Colors.Primary, function()
				self._net:request("Raid.UpgradeMastery", { materialId = materialId }, nil, "Raid.UpgradeMastery:" .. materialId)
			end, false)
		end
	end
end

function Panels:_renderWorkers(snap: any)
	local growth = snap.self.growth or {}
	local catalog = (snap.catalog and snap.catalog.growth) or {}
	local pools = catalog.recruitPools or {}
	local slots = catalog.workerSlots or {}
	local training = catalog.workerTraining or {}
	local playerBalance = snap.self.wallet or {}

	for _, pool in ipairs(pools) do
		local card = Theme.card(self._body)
		local price = pool.price or { currency = "money", amount = 0 }
		local afford = (playerBalance[price.currency] or 0) >= price.amount
		Theme.label(card, if pool.id == "special" then "특별 모집" else "일반 모집", 15, Theme.Colors.Accent, true)
		local expanded = self._recruitOdds[pool.id] == true
		Theme.button(card, if expanded then "확률 접기" else "알바생별 획득 확률 보기", Theme.Colors.BgDark, function()
			self._recruitOdds[pool.id] = not expanded
			self:render()
		end, false)
		if expanded and typeof(pool.outcomes) == "table" then
			Theme.label(card, "반올림으로 표시 확률의 합계가 100%와 조금 다를 수 있습니다.", 12, Theme.Colors.TextMuted)
			for _, o in ipairs(pool.outcomes) do
				Theme.label(card, Labels.worker(o.workerId, o.rarityId) .. string.format("  %.7f%%", o.chance * 100), 13, Theme.Colors.TextMuted)
			end
		end
		if not pool.available and pool.reasonCode then
			Theme.label(card, self._net.getErrorLabel(pool.reasonCode), 13, Theme.Colors.Danger, true)
		end
		Theme.button(card, string.format("모집 (%s %s)%s", Theme.formatNumber(price.amount), Labels.name(price.currency),
			if afford then "" else " · 잔액 부족"), Theme.Colors.Primary, function()
			self._net:request("Worker.Recruit", { poolId = pool.id, quoteId = pool.quoteId }, function(res: any)
				if res.ok and res.data then
					self._store:pushToast("success", "획득: " .. Labels.worker(res.data.workerId, res.data.rarityId))
				elseif res.errorCode == "CONFLICT" then
					self._net:request("State.Get", { contractVersion = 2 }, nil, "State.Refresh")
				end
			end, "Worker.Recruit:" .. pool.id)
		end, not pool.available or not afford or self._store:isPending("Worker.Recruit:" .. pool.id))
	end

	local equipped = growth.equippedBySlot or {}
	local workersByUid = growth.workersByUid or {}

	local bagCard = Theme.card(self._body)
	local slotsById, orderedWorkers = {}, {}
	for _, slot in ipairs(slots) do slotsById[slot.id] = slot end
	for uid in pairs(workersByUid) do table.insert(orderedWorkers, uid) end
	table.sort(orderedWorkers)
	if not self._workerSlot or not slotsById[self._workerSlot] then
		self._workerSlot = slots[1] and slots[1].id
		for _, slot in ipairs(slots) do
			if not equipped[slot.id] then self._workerSlot = slot.id break end
		end
	end
	Theme.label(bagCard, string.format("알바생 %d/%d명 · 배치 슬롯 %d개", #orderedWorkers, training.bagCapacity or 0, #slots), 15, Theme.Colors.TextMain, true)
	for _, slot in ipairs(slots) do
		local current = workersByUid[equipped[slot.id] or ""]
		Theme.button(bagCard, string.format("%s · %s%s", Labels.name(slot.id),
			if current then Labels.worker(current.workerId, current.rarityId) else "비어 있음",
			if slot.id == self._workerSlot then " · 선택됨" else ""), Theme.Colors.BgDark, function()
			self._workerSlot = slot.id
			self:render()
		end, false)
	end
	if training.slotPrice then
		Theme.button(bagCard, "배치 슬롯 추가 (" .. Theme.formatNumber(training.slotPrice) .. "원)", Theme.Colors.Accent, function()
			self._net:request("Worker.BuySlot", {}, nil, "Worker.BuySlot")
		end, false)
	end

	local selectedList = {}
	local equippedUids = {}
	for _, uid in pairs(equipped) do equippedUids[uid] = true end
	for _, uid in ipairs(orderedWorkers) do
		if self._selectedFuseUids[uid] and not equippedUids[uid] then
			table.insert(selectedList, uid)
		end
	end
	local rarity = selectedList[1] and workersByUid[selectedList[1]].rarityId
	local fuseFee = rarity and (training.fuseCosts or {})[rarity]
	if #selectedList == 3 and fuseFee then
		local first = workersByUid[selectedList[1]]
		local role = first.workerId:match("^([^_]+)_") or first.workerId
		Theme.label(bagCard, "합성 결과: 다음 등급 " .. Labels.name(role), 13, Theme.Colors.TextMuted)
		Theme.button(bagCard, string.format("선택한 3명 합성 (%s원)", Theme.formatNumber(fuseFee)), Theme.Colors.Warning, function()
			self._net:request("Worker.Fuse", { workerUids = selectedList }, function(res: any)
				if res.ok then
					self._selectedFuseUids = {}
				end
			end, "Worker.Fuse")
		end, false)
	else
		Theme.label(bagCard, string.format("합성: 같은 등급 미배치 알바생 3명 (%d/3)", #selectedList), 13, Theme.Colors.TextMuted)
	end

	for _, uid in ipairs(orderedWorkers) do
		local w = workersByUid[uid]
		local card = Theme.card(self._body)
		local equippedSlot: string? = nil
		for sid, eUid in pairs(equipped) do
			if eUid == uid then
				equippedSlot = sid
				break
			end
		end
		Theme.label(card, string.format("%s · Lv.%d · 능력 %d%s", Labels.worker(w.workerId, w.rarityId), w.level or 1,
			w.abilityLevel or 0, if equippedSlot then " · " .. Labels.name(equippedSlot) else ""), 14, Theme.Colors.TextMain, true)
		if equippedSlot then
			Theme.button(card, "배치 해제", Theme.Colors.Danger, function()
				self._net:request("Worker.Unequip", { slotId = equippedSlot }, nil, "Worker.Unequip:" .. equippedSlot)
			end, false)
		else
			local slotId = self._workerSlot
			Theme.button(card, Labels.name(slotId) .. "에 배치·교체", Theme.Colors.Success, function()
				if slotId then self._net:request("Worker.Equip", { workerUid = uid, slotId = slotId }, nil, "Worker.Equip:" .. uid) end
			end, slotId == nil)
		end
		Theme.button(card, "알바생 강화", Theme.Colors.Primary, function()
			self._net:request("Worker.Upgrade", { workerUid = uid }, nil, "Worker.Upgrade:" .. uid)
		end, false)
		Theme.button(card, "특수 능력 강화", Theme.Colors.Primary, function()
			self._net:request("Worker.UpgradeAbility", { workerUid = uid }, nil, "Worker.UpgradeAbility:" .. uid)
		end, (w.level or 1) < (training.minimumLevel or 3) or (w.abilityLevel or 0) >= (training.maximumAbilityLevel or 5))
		local isPicked = self._selectedFuseUids[uid] == true
		Theme.button(card, if isPicked then "합성 선택 해제" else "합성 대상 선택", Theme.Colors.BgDark, function()
			self._selectedFuseUids[uid] = if isPicked then nil else true
			self:render()
		end, equippedSlot ~= nil or (not isPicked and (#selectedList >= 3 or (rarity ~= nil and rarity ~= w.rarityId))))
	end
	local indexCard = Theme.card(self._body)
	local discovered = growth.discoveredWorkerIds or {}
	local discoveredCount = 0
	for _, found in pairs(discovered) do if found then discoveredCount += 1 end end
	Theme.button(indexCard, string.format("알바생 도감 %d/%d종 %s", discoveredCount, #(catalog.workers or {}),
		if self._showWorkerIndex then "접기" else "보기"), Theme.Colors.Accent, function()
		self._showWorkerIndex = not self._showWorkerIndex
		self:render()
	end, false)
	if self._showWorkerIndex then
		for _, entry in ipairs(catalog.workers or {}) do
			Theme.label(indexCard, (if discovered[entry.id] then "발견  " else "미발견  ")
				.. Labels.worker(entry.id, entry.rarityId), 13, Theme.Colors.TextMuted)
		end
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
	local effects = preview.effectsAfter
	if effects then
		Theme.label(card, string.format("성공 시 판매 보너스 %s · 희귀 재료 %s", Labels.chance(effects.saleBonusChance),
			Labels.chance(effects.rareMaterialChance)), 13, Theme.Colors.TextMuted)
	end
	Theme.label(card, "실패하면 시도 비용이 소모돼요. 기존 운 레벨은 유지됩니다.", 13, Theme.Colors.TextMuted)
	if not preview.canAttempt and preview.reasonCode then
		Theme.label(card, self._net.getErrorLabel(preview.reasonCode), 13, Theme.Colors.Danger, true)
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
	Theme.label(infoCard, string.format("본점 판매 수익에 +%d%%", (franchise.openedCount or 0) * 12), 13, Theme.Colors.TextMuted)
	if franchise.title then Theme.label(infoCard, franchise.title, 14, Theme.Colors.Accent, true) end
	local prices = (snap.catalog.economy or {}).protectionPrices or {}
	for _, currency in ipairs({ "money", "diamonds" }) do
		if prices[currency] then
			Theme.button(infoCard, string.format("방어권 1개 (%s %s)", Theme.formatNumber(prices[currency]), Labels.name(currency)), Theme.Colors.BgDark, function()
				self._net:request("Franchise.BuyProtection", { currency = currency, quantity = 1 }, function()
					self:_fetchFranchisePreview()
				end, "Franchise.BuyProtection")
			end, false)
		end
	end

	local tryCard = Theme.card(self._body)
	if not preview then
		Theme.label(tryCard, "프랜차이즈 견적을 불러오는 중...", 14, Theme.Colors.TextMuted)
		return
	end
	Theme.label(tryCard, string.format("다음 지점: %d호점 | 비용: %s | 확률: %.1f%%", preview.nextLevel or 1, Theme.formatNumber(preview.cost), (preview.chance or 0) * 100), 14, Theme.Colors.Accent, true)
	local req = preview.requirements
	if req then
		Theme.label(tryCard, string.format("가게 %d단계 · 플레이어 Lv.%d · %s · 알바생 %d명 배치",
			req.houseLevel, req.level, Labels.name("recipe." .. req.recipeId), req.workers), 13, Theme.Colors.TextMuted)
	end
	if preview.incomePercent then Theme.label(tryCard, string.format("개설 후 본점 판매 수익 +%d%%", preview.incomePercent), 13, Theme.Colors.TextMuted) end
	if not preview.canAttempt and preview.reasonCode then
		Theme.label(tryCard, self._net.getErrorLabel(preview.reasonCode), 13, Theme.Colors.Danger, true)
	end
	Theme.label(tryCard, "보호 도전 실패 시 전액 환급되고 방어권 1개가 소모됩니다.", 13, Theme.Colors.TextMuted)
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
	Theme.button(tryCard, if preview.usesPaidProtection then "구매한 방어권으로 보호 도전" else "방어권 사용 도전", Theme.Colors.Success, function()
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
	for _, slot in ipairs(slots) do
		if slot.available then table.insert(unlockedSlotIds, slot.id) end
	end
	if not self._balloonSlot or not table.find(unlockedSlotIds, self._balloonSlot) then
		self._balloonSlot = unlockedSlotIds[1]
		for _, sid in ipairs(unlockedSlotIds) do
			if not equipped[sid] then self._balloonSlot = sid break end
		end
	end

	local slotCard = Theme.card(self._body)
	Theme.label(slotCard, "가게 앞 풍선 슬롯 현황", 15, Theme.Colors.Accent, true)
	local effects = worldCat.effects
	if effects then Theme.label(slotCard, string.format("현재 광고 효과 · 유입 +%s · 매출 +%s",
		Labels.chance(effects.arrivalMultiplier - 1), Labels.chance(effects.saleMultiplier - 1)), 13, Theme.Colors.TextMuted) end
	for _, s in ipairs(slots) do
		local eqId = equipped[s.id]
		Theme.button(slotCard, string.format("%s · %s%s", s.labelKey,
			if eqId then Labels.name(eqId) elseif s.available then "비어 있음" else "가게 " .. tostring(s.minHouseLevel) .. "단계에서 해금",
			if s.id == self._balloonSlot then " · 선택됨" else ""), Theme.Colors.BgDark, function()
			self._balloonSlot = s.id
			self:render()
		end, not s.available)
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
			local slotId = self._balloonSlot
			Theme.button(card, Labels.name(slotId) .. "에 설치·교체", Theme.Colors.Success, function()
				if slotId then self._net:request("Balloon.Equip", { balloonId = b.id, slotId = slotId }, nil, "Balloon.Equip:" .. b.id) end
			end, slotId == nil)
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
		Theme.label(card, string.format("%s · %s 스킨", cos.labelKey, Labels.name(cos.targetType)), 14, Theme.Colors.TextMain, true)
		if cos.owned then
			local targets = {}
			if cos.targetType == "shop" or cos.targetType == "machine" then
				targets[cos.targetType] = Labels.name(cos.targetType)
			elseif cos.targetType == "balloon" then
				for balloonId in pairs(owned) do targets[balloonId] = Labels.name(balloonId) end
			elseif cos.targetType == "worker" then
				for uid, worker in pairs((snap.self.growth or {}).workersByUid or {}) do
					targets[uid] = Labels.worker(worker.workerId, worker.rarityId) .. " Lv." .. tostring(worker.level)
				end
			end
			local keys = {}
			for key in pairs(targets) do table.insert(keys, key) end
			table.sort(keys)
			if #keys == 0 then Theme.label(card, "적용할 대상이 없습니다.", 13, Theme.Colors.TextMuted) end
			for _, targetId in ipairs(keys) do
				Theme.button(card, targets[targetId] .. "에 적용", Theme.Colors.Primary, function()
					self._net:request("Cosmetic.Apply", { cosmeticId = cos.id, targetId = targetId }, nil, "Cosmetic.Apply:" .. targetId)
				end, false)
			end
		elseif not cos.available and cos.reasonText then
			Theme.label(card, cos.reasonText, 13, Theme.Colors.TextMuted)
		else
			Theme.button(card, string.format("스킨 구매 (%s %s)", Theme.formatNumber(cos.price and cos.price.amount or 0),
				Labels.name(cos.price and cos.price.currency)), Theme.Colors.Accent, function()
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
		Theme.label(card, Labels.name(target.labelKey), 15, Theme.Colors.TextMain, true)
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
		local p = if q.progress ~= nil then q else progress[q.id]
		local claimed = p and p.claimed == true
		local completed = p and p.completed == true
		local kind = ({ daily = "일일", event = "주간 이벤트", milestone = "달성", growth = "성장" })[q.kind] or "퀘스트"
		Theme.label(card, string.format("%s · %s", kind, Labels.name(q.labelKey)), 15, Theme.Colors.TextMain, true)
		local reward = q.reward
		local rewardText = if reward and reward.workerId then Labels.name((reward.workerId:match("^([^_]+)_") or reward.workerId))
			elseif reward then Theme.formatNumber(reward.amount) .. " " .. Labels.name(reward.kind)
			else "—"
		local reset = q.resetAt and (" · 초기화까지 " .. Theme.formatDuration(math.max(0, q.resetAt - self._store:getServerUnixNow()))) or ""
		Theme.label(card, string.format("%d/%d · 보상 %s%s", (p and p.progress) or 0, q.target or 1, rewardText, reset),
			13, Theme.Colors.TextMuted)
		Theme.button(card, if claimed then "완료" else "보상 받기", Theme.Colors.Success, function()
			self._net:request("Quest.Claim", { questId = q.id }, nil, "Quest.Claim:" .. q.id)
		end, claimed or not completed)
	end
end

function Panels:_renderRanking()
	local choices = Theme.card(self._body)
	for _, id in ipairs({ "wealth", "sales", "franchises", "produced", "workers", "raids" }) do
		Theme.button(choices, Labels.name(id), if self._rankingBoard == id then Theme.Colors.Accent else Theme.Colors.BgDark, function()
			self._rankingBoard = id
			self:_fetchRanking(id)
			self:render()
		end, false)
	end
	local board = self._store.rankingByBoard[self._rankingBoard]
	if not board then
		Theme.label(self._body, "랭킹을 불러오는 중...", 14, Theme.Colors.TextMuted)
		return
	end
	if #(board.entries or {}) == 0 then Theme.label(self._body, "아직 순위 기록이 없습니다.", 14, Theme.Colors.TextMuted) end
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
		Theme.label(card, Labels.name(prod.labelKey), 15, Theme.Colors.TextMain, true)
		Theme.button(card, if prod.kind == "inGame" then "프랜차이즈 메뉴에서 구매"
			elseif prod.available then "구매하기" else "판매 준비 중", Theme.Colors.Accent, function()
			if prod.kind == "inGame" then self._store:setActiveMenu("Franchise") return end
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
