--!strict
-- src/client/UI/Theme.luau
-- C 소유: 모바일 터치 영역(>=44px), 색각 보완(아이콘+텍스트), 공통 UI 컴포넌트 팩토리

local Theme = {}

Theme.Colors = {
	BgDark = Color3.fromRGB(24, 26, 34),
	BgPanel = Color3.fromRGB(34, 37, 48),
	BgCard = Color3.fromRGB(46, 50, 66),
	Accent = Color3.fromRGB(245, 175, 65),
	Primary = Color3.fromRGB(70, 145, 240),
	Success = Color3.fromRGB(70, 195, 120),
	Warning = Color3.fromRGB(240, 165, 55),
	Danger = Color3.fromRGB(225, 80, 85),
	TextMain = Color3.fromRGB(245, 246, 250),
	TextMuted = Color3.fromRGB(175, 182, 200),
	Disabled = Color3.fromRGB(85, 90, 105),
}

Theme.StatusBadges = {
	idle = { icon = "[대기]", color = Color3.fromRGB(175, 182, 200) },
	producing = { icon = "[생산중]", color = Color3.fromRGB(70, 195, 120) },
	materialsNeeded = { icon = "[재료부족]", color = Color3.fromRGB(240, 165, 55) },
	stockFull = { icon = "[재고가득]", color = Color3.fromRGB(70, 145, 240) },
}

Theme.MIN_TOUCH_HEIGHT = 44

function Theme.corner(parent: Instance, radius: number?): UICorner
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius or 8)
	c.Parent = parent
	return c
end

function Theme.padding(parent: Instance, px: number?): UIPadding
	local p = Instance.new("UIPadding")
	local v = UDim.new(0, px or 8)
	p.PaddingTop = v
	p.PaddingBottom = v
	p.PaddingLeft = v
	p.PaddingRight = v
	p.Parent = parent
	return p
end

function Theme.listLayout(parent: Instance, gap: number?, direction: Enum.FillDirection?): UIListLayout
	local layout = Instance.new("UIListLayout")
	layout.Padding = UDim.new(0, gap or 8)
	layout.FillDirection = direction or Enum.FillDirection.Vertical
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = parent
	return layout
end

function Theme.button(parent: Instance, text: string, color: Color3?, onClick: () -> (), disabled: boolean?): TextButton
	local btn = Instance.new("TextButton")
	btn.Size = UDim2.new(1, 0, 0, Theme.MIN_TOUCH_HEIGHT)
	btn.BackgroundColor3 = if disabled then Theme.Colors.Disabled else (color or Theme.Colors.Primary)
	btn.TextColor3 = Theme.Colors.TextMain
	btn.Font = Enum.Font.GothamBold
	btn.TextSize = 15
	btn.Text = text
	btn.AutoButtonColor = not disabled
	btn.Active = not disabled
	btn.Parent = parent
	Theme.corner(btn, 8)
	if not disabled then
		btn.Activated:Connect(onClick)
	end
	return btn
end

function Theme.label(parent: Instance, text: string, size: number?, color: Color3?, bold: boolean?): TextLabel
	local lbl = Instance.new("TextLabel")
	lbl.BackgroundTransparency = 1
	lbl.Size = UDim2.new(1, 0, 0, 0)
	lbl.AutomaticSize = Enum.AutomaticSize.Y
	lbl.TextXAlignment = Enum.TextXAlignment.Left
	lbl.TextWrapped = true
	lbl.Text = text
	lbl.TextSize = size or 15
	lbl.TextColor3 = color or Theme.Colors.TextMain
	lbl.Font = if bold then Enum.Font.GothamBold else Enum.Font.Gotham
	lbl.Parent = parent
	return lbl
end

function Theme.card(parent: Instance): Frame
	local f = Instance.new("Frame")
	f.BackgroundColor3 = Theme.Colors.BgCard
	f.Size = UDim2.new(1, 0, 0, 0)
	f.AutomaticSize = Enum.AutomaticSize.Y
	f.Parent = parent
	Theme.corner(f, 8)
	Theme.padding(f, 10)
	Theme.listLayout(f, 6)
	return f
end

function Theme.formatNumber(n: number?): string
	local v = math.floor(n or 0)
	if v >= 1_000_000_000 then
		return string.format("%.2fB", v / 1_000_000_000)
	elseif v >= 1_000_000 then
		return string.format("%.2fM", v / 1_000_000)
	elseif v >= 1_000 then
		return string.format("%.1fK", v / 1_000)
	end
	return tostring(v)
end

function Theme.formatDuration(seconds: number): string
	local s = math.max(0, math.floor(seconds))
	local m = math.floor(s / 60)
	local rem = s % 60
	if m >= 60 then
		local h = math.floor(m / 60)
		return string.format("%dh %dm", h, m % 60)
	elseif m > 0 then
		return string.format("%dm %02ds", m, rem)
	end
	return string.format("%ds", rem)
end

return Theme
