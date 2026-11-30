--!strict
-- The place builder reads these same tables for the edit-mode map.
local Layout = {}

Layout.CAPACITY = 50
Layout.PLOT_SPACING = 44
Layout.ROW_OFFSET = 34
Layout.BASE_SIZE = 38
Layout.FX_RADIUS = 105
Layout.SLOT_COUNT = 4

-- id | center X | center Z | accent
local DISTRICTS = [=[
A|0|-146|77,151,147
B|-116|146|213,132,85
C|116|146|117,149,94
D|-230|-146|154,113,165
E|230|-146|113,143,190
]=]

-- menu | label | X | Z | accent
local KIOSKS = [=[
Materials|재료 상점|-52|-27|83,154,109
Workers|알바 모집소|-18|-27|97,127,173
Upgrades|강화 상점|18|-27|218,155,77
Franchise|가맹점 센터|52|-27|151,112,176
Balloons|풍선·스킨 상점|-52|27|210,113,148
Quests|주간 이벤트|-18|27|77,142,131
Ranking|랭킹 보드|18|27|213,170,77
Commerce|프리미엄 상점|52|27|190,112,67
]=]

-- name | center X | center Z | length X | length Z | accent
local FLOORS = [=[
Ground|0|0|704|432|95,127,104
NorthWalk|0|-75|684|20|182,170,149
SouthWalk|0|75|452|20|182,170,149
PlazaApproach|0|0|24|182|182,170,149
CentralPlaza|0|0|164|104|227,214,186
]=]

local function rows(data: string): {{string}}
	local result = {}
	for line in string.gmatch(data, "[^\n]+") do
		table.insert(result, string.split(line, "|"))
	end
	return result
end

local function color(rgb: string): Color3
	local channels = string.split(rgb, ",")
	return Color3.fromRGB(assert(tonumber(channels[1])), assert(tonumber(channels[2])), assert(tonumber(channels[3])))
end

Layout.districts = {}
for _, row in ipairs(rows(DISTRICTS)) do
	table.insert(Layout.districts, {
		id = row[1], x = assert(tonumber(row[2])), z = assert(tonumber(row[3])), color = color(row[4]),
	})
end

Layout.kiosks = {}
for _, row in ipairs(rows(KIOSKS)) do
	table.insert(Layout.kiosks, {
		id = row[1], label = row[2], x = assert(tonumber(row[3])), z = assert(tonumber(row[4])), color = color(row[5]),
	})
end

Layout.floors = {}
for _, row in ipairs(rows(FLOORS)) do
	table.insert(Layout.floors, {
		id = row[1], x = assert(tonumber(row[2])), z = assert(tonumber(row[3])),
		sx = assert(tonumber(row[4])), sz = assert(tonumber(row[5])), color = color(row[6]),
	})
end

function Layout.eachPlot(visit: (string, CFrame, Color3, string) -> ())
	local id = 0
	for _, district in ipairs(Layout.districts) do
		-- Fill adjacent stalls first so a small server still has a lively street.
		for _, col in ipairs({ 0, -1, 1, -2, 2 }) do
			for _, side in ipairs({ -1, 1 }) do
				id += 1
				local origin = Vector3.new(district.x + col * Layout.PLOT_SPACING, 0.5, district.z + side * Layout.ROW_OFFSET)
				local front = Vector3.new(0, 0, -side)
				visit("plot_" .. id, CFrame.lookAt(origin, origin + front), district.color, district.id)
			end
		end
	end
end

return Layout
