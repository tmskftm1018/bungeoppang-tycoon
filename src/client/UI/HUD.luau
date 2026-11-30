--!strict
-- src/client/UI/HUD.luau
-- C 소유: 장사 HUD, 하단 메뉴, 온보딩 가이드, RaidProgress 바, RaidAlert 경보, 토스트/버전 불일치 배너

local RunService = game:GetService("RunService")
local Players = game:GetService("Players")

local Theme = require(script.Parent.Theme)
local Labels = require(script.Parent.Labels)

local HUD = {}
HUD.__index = HUD

local MENU_ITEMS = {
	{ id = "Materials", label = "재료" },
	{ id = "Recipes", label = "레시피" },
	{ id = "Upgrades", label = "강화" },
	{ id = "Workers", label = "알바" },
	{ id = "Luck", label = "운" },
	{ id = "Franchise", label = "지점" },
	{ id = "Balloons", label = "풍선" },
	{ id = "Quests", label = "퀘스트" },
	{ id = "Ranking", label = "랭킹" },
	{ id = "Commerce", label = "상점" },
}

local ONBOARDING_TEXT = {
	[1] = "1/5 내 가게로 이동해 레시피를 선택하세요.",
	[2] = "2/5 재료 상점에서 붕어빵 재료를 구매하세요.",
	[3] = "3/5 자동 생산·첫 판매가 완료될 때까지 지켜보세요.",
	[4] = "4/5 번 돈으로 첫 가게(집) 강화를 해보세요.",
	[5] = "5/5 레벨 2 이상인 옆 가게를 방문해 레시피나 재료를 조사하세요.",
}

function HUD.new(rootGui: ScreenGui, store: any, net: any)
	local self = setmetatable({}, HUD)
	self._rootGui = rootGui
	self._store = store
	self._net = net
	self._lastTick = 0
	self:_build()
	self:_bind()
	return self
end

function HUD:_build()
	local topBar = Instance.new("Frame")
	topBar.Name = "TopHudBar"
	topBar.Size = UDim2.new(1, -20, 0, 78)
	topBar.Position = UDim2.new(0, 10, 0, 8)
	topBar.BackgroundColor3 = Theme.Colors.BgDark
	topBar.BackgroundTransparency = 0.1
	topBar.Parent = self._rootGui
	Theme.corner(topBar, 10)
	Theme.padding(topBar, 10)

	self._walletLabel = Theme.label(topBar, "로딩 중...", 16, Theme.Colors.Accent, true)
	self._walletLabel.AutomaticSize = Enum.AutomaticSize.None
	self._walletLabel.Size = UDim2.new(1, 0, 0, 26)

	self._opsLabel = Theme.label(topBar, "[연결중] 서버 스냅샷 대기 중...", 14, Theme.Colors.TextMain, false)
	self._opsLabel.AutomaticSize = Enum.AutomaticSize.None
	self._opsLabel.Position = UDim2.new(0, 0, 0, 30)
	self._opsLabel.Size = UDim2.new(1, 0, 0, 24)

	self._onboardingBanner = Instance.new("TextLabel")
	self._onboardingBanner.Size = UDim2.new(1, -20, 0, 30)
	self._onboardingBanner.Position = UDim2.new(0, 10, 0, 92)
	self._onboardingBanner.BackgroundColor3 = Theme.Colors.Primary
	self._onboardingBanner.BackgroundTransparency = 0.15
	self._onboardingBanner.TextColor3 = Theme.Colors.TextMain
	self._onboardingBanner.Font = Enum.Font.GothamBold
	self._onboardingBanner.TextSize = 13
	self._onboardingBanner.TextWrapped = true
	self._onboardingBanner.Text = ONBOARDING_TEXT[1]
	self._onboardingBanner.Parent = self._rootGui
	Theme.corner(self._onboardingBanner, 6)

	self._alertBanner = Instance.new("TextLabel")
	self._alertBanner.Visible = false
	self._alertBanner.Size = UDim2.new(1, -20, 0, 38)
	self._alertBanner.Position = UDim2.new(0, 10, 0, 154)
	self._alertBanner.BackgroundColor3 = Theme.Colors.Danger
	self._alertBanner.TextColor3 = Theme.Colors.TextMain
	self._alertBanner.Font = Enum.Font.GothamBold
	self._alertBanner.TextSize = 15
	self._alertBanner.Parent = self._rootGui
	Theme.corner(self._alertBanner, 8)

	self._districtLabel = Theme.label(self._rootGui, "", 12, Theme.Colors.TextMain, true)
	self._districtLabel.Name = "DistrictStatus"
	self._districtLabel.AutomaticSize = Enum.AutomaticSize.None
	self._districtLabel.BackgroundColor3 = Theme.Colors.BgDark
	self._districtLabel.BackgroundTransparency = 0.15
	self._districtLabel.Position = UDim2.fromOffset(10, 127)
	self._districtLabel.Size = UDim2.fromOffset(206, 20)
	self._districtLabel.TextXAlignment = Enum.TextXAlignment.Center
	self._districtLabel.Visible = false
	Theme.corner(self._districtLabel, 5)

	local raidBox = Instance.new("Frame")
	raidBox.Visible = false
	raidBox.Size = UDim2.new(0.94, 0, 0, 96)
	raidBox.AnchorPoint = Vector2.new(0.5, 1)
	raidBox.Position = UDim2.new(0.5, 0, 1, -78)
	raidBox.BackgroundColor3 = Theme.Colors.BgDark
	raidBox.Parent = self._rootGui
	local raidSize = Instance.new("UISizeConstraint")
	raidSize.MaxSize = Vector2.new(360, 96)
	raidSize.Parent = raidBox
	Theme.corner(raidBox, 10)
	Theme.padding(raidBox, 10)
	self._raidBox = raidBox

	self._raidText = Theme.label(raidBox, "", 14, Theme.Colors.TextMain, true)
	self._raidText.AutomaticSize = Enum.AutomaticSize.None
	self._raidText.Size = UDim2.new(1, -90, 0, 40)

	local barBg = Instance.new("Frame")
	barBg.Size = UDim2.new(1, 0, 0, 16)
	barBg.Position = UDim2.new(0, 0, 1, -20)
	barBg.BackgroundColor3 = Theme.Colors.BgCard
	barBg.Parent = raidBox
	Theme.corner(barBg, 6)

	local barFill = Instance.new("Frame")
	barFill.Size = UDim2.fromScale(0, 1)
	barFill.BackgroundColor3 = Theme.Colors.Warning
	barFill.Parent = barBg
	Theme.corner(barFill, 6)
	self._raidBarFill = barFill

	local cancelBtn = Theme.button(raidBox, "취소", Theme.Colors.Danger, function()
		local rid = self._store.activeRaidId
		if rid then
			self._net:request("Raid.Cancel", { raidId = rid }, nil, "Raid.Cancel:" .. rid)
		end
	end, false)
	cancelBtn.Size = UDim2.new(0, 80, 0, 36)
	cancelBtn.AnchorPoint = Vector2.new(1, 0)
	cancelBtn.Position = UDim2.new(1, 0, 0, 0)
	self._raidCancelBtn = cancelBtn

	local toastContainer = Instance.new("Frame")
	toastContainer.BackgroundTransparency = 1
	toastContainer.Size = UDim2.new(0.94, 0, 0, 160)
	toastContainer.AnchorPoint = Vector2.new(1, 0)
	toastContainer.Position = UDim2.new(1, -10, 0, 154)
	toastContainer.Parent = self._rootGui
	toastContainer.ZIndex = 30
	local toastSize = Instance.new("UISizeConstraint")
	toastSize.MaxSize = Vector2.new(360, 160)
	toastSize.Parent = toastContainer
	Theme.listLayout(toastContainer, 6)
	self._toastContainer = toastContainer

	local mismatch = Instance.new("TextLabel")
	mismatch.Visible = false
	mismatch.ZIndex = 100
	mismatch.Size = UDim2.fromScale(1, 1)
	mismatch.BackgroundColor3 = Color3.fromRGB(15, 15, 20)
	mismatch.BackgroundTransparency = 0.15
	mismatch.TextColor3 = Theme.Colors.Danger
	mismatch.Font = Enum.Font.GothamBold
	mismatch.TextSize = 22
	mismatch.TextWrapped = true
	mismatch.Text = "[버전 불일치] 서버와 게임 버전이 다릅니다.\n최신 서버로 재접속해 주세요."
	mismatch.Parent = self._rootGui
	self._mismatchOverlay = mismatch

	local navScroll = Instance.new("ScrollingFrame")
	navScroll.Size = UDim2.new(1, -20, 0, 58)
	navScroll.AnchorPoint = Vector2.new(0.5, 1)
	navScroll.Position = UDim2.new(0.5, 0, 1, -10)
	navScroll.BackgroundColor3 = Theme.Colors.BgDark
	navScroll.BackgroundTransparency = 0.1
	navScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
	navScroll.AutomaticCanvasSize = Enum.AutomaticSize.X
	navScroll.ScrollingDirection = Enum.ScrollingDirection.X
	navScroll.ScrollBarThickness = 4
	navScroll.Parent = self._rootGui
	Theme.corner(navScroll, 10)
	Theme.padding(navScroll, 6)
	Theme.listLayout(navScroll, 6, Enum.FillDirection.Horizontal)

	for _, item in ipairs(MENU_ITEMS) do
		local btn = Theme.button(navScroll, item.label, Theme.Colors.BgCard, function()
			if self._store.activeMenu == item.id then
				self._store:setActiveMenu(nil)
			else
				self._store:setActiveMenu(item.id)
			end
		end, false)
		btn.Size = UDim2.new(0, 76, 0, 44)
	end
end

function HUD:_bind()
	self._store:subscribe("snapshot", function()
		self:_refreshHud()
	end)
	self._store:subscribe("connection", function(status: string)
		self._mismatchOverlay.Visible = (status == "protocol_mismatch")
	end)
	self._store:subscribe("onboarding", function(step: number)
		self._onboardingBanner.Text = ONBOARDING_TEXT[step] or ""
		self._onboardingBanner.Visible = (step <= 5)
	end)
	self._store:subscribe("publicWorld", function(world: any)
		local plot = self._store:getPlotByOwner(Players.LocalPlayer.UserId)
		local plotIndex = if plot then tonumber(plot.plotId:match("^plot_(%d+)$")) else nil
		self._districtLabel.Visible = plot ~= nil and plot.district ~= nil and plotIndex ~= nil and world.capacity ~= nil
		if self._districtLabel.Visible then
			self._districtLabel.Text = string.format("내 가게 %s-%02d  ·  상점 %d/%d", plot.district, (plotIndex - 1) % 10 + 1, #world.plots, world.capacity)
		end
	end)
	self._store:subscribe("raidProgress", function()
		self:_refreshRaidBar()
	end)
	self._store:subscribe("raidAlert", function(alert: any)
		self._alertBanner.Text = string.format("[경보] 내 가게 %s 약탈 시도 감지!", alert.kind == "recipe" and "레시피" or "재료")
		self._alertBanner.Visible = true
		task.delay(6, function()
			self._alertBanner.Visible = false
		end)
	end)
	self._store:subscribe("toast", function()
		self:_refreshToasts()
	end)

	RunService.Heartbeat:Connect(function()
		local now = os.clock()
		if now - self._lastTick < 0.1 then
			return
		end
		self._lastTick = now
		self:_refreshHud()
		self:_refreshRaidBar()
		self:_pruneToasts()
	end)
end

function HUD:_refreshHud()
	local snap = self._store.snapshot
	if not snap or not snap.self then
		return
	end
	local s = snap.self
	local wallet = s.wallet or {}
	local prog = s.progression or {}
	local ops = s.operations or { status = "idle" }

	self._walletLabel.Text = string.format(
		"돈: %s  |  다이아: %s  |  Lv.%d (가게 %d단계)",
		Theme.formatNumber(wallet.money),
		Theme.formatNumber(wallet.diamonds),
		prog.level or 1,
		prog.houseLevel or 1
	)

	local badge = Theme.StatusBadges[ops.status] or Theme.StatusBadges.idle
	local detail = ""
	if ops.status == "producing" and typeof(ops.batchEndsAt) == "number" then
		local remain = math.max(0, ops.batchEndsAt - self._store:getServerTimeNow())
		detail = string.format(" %s ×%d · %.1f초", Labels.name("recipe." .. (ops.activeRecipeId or "")), ops.batchQuantity or 1, remain)
	elseif ops.status == "materialsNeeded" then
		detail = string.format(" 부족 재료: %s", Labels.name(ops.blockingMaterialId))
	elseif ops.status == "stockFull" then
		detail = " 진열대 재고 가득 (판매 진행 중)"
	end

	local stockTotal = 0
	if s.inventory and s.inventory.stockByRecipeId then
		for _, qty in pairs(s.inventory.stockByRecipeId) do
			stockTotal += qty
		end
	end

	self._opsLabel.TextColor3 = badge.color
	self._opsLabel.Text = string.format("%s%s  |  진열 재고: %d", badge.icon, detail, stockTotal)
end

function HUD:_refreshRaidBar()
	local rid = self._store.activeRaidId
	local raid = if rid then self._store.raidsById[rid] else nil
	if not raid then
		self._raidBox.Visible = false
		return
	end

	self._raidBox.Visible = true
	local now = self._store:getServerTimeNow()
	if raid.state == "started" then
		local remain = math.max(0, raid.finishAt - now)
		local total = math.max(0.5, raid.finishAt - (raid.startedAt or (raid.finishAt - 4)))
		local ratio = math.clamp(1 - (remain / total), 0.05, 1)
		self._raidText.Text = string.format("[약탈 진행중] %s (%.1f초 남음)", raid.kind == "recipe" and "레시피" or "재료", remain)
		self._raidBarFill.BackgroundColor3 = Theme.Colors.Warning
		self._raidBarFill.Size = UDim2.fromScale(ratio, 1)
		self._raidCancelBtn.Visible = true
	elseif raid.state == "pending" then
		self._raidText.Text = "[지급 대기] 서버 재료 이체 확인 중..."
		self._raidBarFill.BackgroundColor3 = Theme.Colors.Primary
		self._raidBarFill.Size = UDim2.fromScale(1, 1)
		self._raidCancelBtn.Visible = false
	elseif raid.state == "cancelled" then
		self._raidText.Text = string.format("[취소됨] 약탈 취소 (%s)", raid.reasonCode or "사용자 취소")
		self._raidBarFill.BackgroundColor3 = Theme.Colors.Disabled
		self._raidCancelBtn.Visible = false
	elseif raid.state == "completed" then
		if raid.outcome == "succeeded" then
			local rw = raid.reward
			local rwText = if rw then string.format("%s x%d", rw.targetId, rw.quantity) else "보상 획득"
			self._raidText.Text = "[약탈 성공] " .. rwText
			self._raidBarFill.BackgroundColor3 = Theme.Colors.Success
		else
			self._raidText.Text = string.format("[약탈 실패] %s", raid.reasonCode or "보안에 발각됨")
			self._raidBarFill.BackgroundColor3 = Theme.Colors.Danger
		end
		self._raidBarFill.Size = UDim2.fromScale(1, 1)
		self._raidCancelBtn.Visible = false
	end
end

function HUD:_refreshToasts()
	for _, child in ipairs(self._toastContainer:GetChildren()) do
		if child:IsA("TextLabel") then
			child:Destroy()
		end
	end
	for _, t in ipairs(self._store.toasts) do
		local color = if t.kind == "error"
			then Theme.Colors.Danger
			elseif t.kind == "warning" then Theme.Colors.Warning
			elseif t.kind == "success" then Theme.Colors.Success
			else Theme.Colors.BgCard
		local lbl = Instance.new("TextLabel")
		lbl.Size = UDim2.new(1, 0, 0, 34)
		lbl.BackgroundColor3 = color
		lbl.TextColor3 = Theme.Colors.TextMain
		lbl.Font = Enum.Font.GothamBold
		lbl.TextSize = 13
		lbl.TextWrapped = true
		lbl.Text = t.message
		lbl.ZIndex = 31
		lbl.Parent = self._toastContainer
		Theme.corner(lbl, 6)
	end
end

function HUD:_pruneToasts()
	local now = os.clock()
	local removed = false
	for i = #self._store.toasts, 1, -1 do
		if self._store.toasts[i].expiresAt <= now then
			table.remove(self._store.toasts, i)
			removed = true
		end
	end
	if removed then
		self:_refreshToasts()
	end
end

return HUD
