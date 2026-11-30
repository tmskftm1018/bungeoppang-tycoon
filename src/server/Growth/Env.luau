-- Roblox 런타임 접근을 한 곳에 모은다. 테스트는 Service._setEnvForTests로 교체한다.
-- 모든 Roblox 전역은 함수 안에서만 참조한다(테스트 런타임에서 로드 가능하도록).
local Env = {}

local rng = nil

function Env.unixNow(): number
	return DateTime.now().UnixTimestamp
end

function Env.serverNow(): number
	return workspace:GetServerTimeNow()
end

function Env.random(): number
	if rng == nil then
		rng = Random.new()
	end
	return rng:NextNumber()
end

function Env.newId(): string
	return game:GetService("HttpService"):GenerateGUID(false)
end

function Env.getPlayer(userId: number)
	return game:GetService("Players"):GetPlayerByUserId(userId)
end

function Env.getPosition(player)
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return root and root.Position or nil
end

function Env.isAlive(player): boolean
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	return humanoid ~= nil and humanoid.Health > 0
end

function Env.distance(a, b): number
	return (a - b).Magnitude
end

-- 반환: (ok, restricted). 조회 실패 시 ok=false → 유료 모집은 성공 처리하지 않는다.
function Env.fetchPaidRandomRestricted(player): (boolean, boolean)
	local PolicyService = game:GetService("PolicyService")
	local ok, info = pcall(function()
		return PolicyService:GetPolicyInfoForPlayerAsync(player)
	end)
	if not ok or type(info) ~= "table" then
		return false, true
	end
	return true, info.ArePaidRandomItemsRestricted == true
end

function Env.every(interval: number, fn: () -> ())
	task.spawn(function()
		while true do
			task.wait(interval)
			local ok, err = pcall(fn)
			if not ok then
				warn("[Growth] tick error:", err)
			end
		end
	end)
end

function Env.spawn(fn, ...)
	task.spawn(fn, ...)
end

function Env.wait(seconds: number)
	task.wait(seconds)
end

function Env.warn(...)
	warn("[Growth]", ...)
end

return Env
