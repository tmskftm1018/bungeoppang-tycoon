-- Studio 전용 테스트 로더: Growth 폴더를 테스트마다 복제해 require 캐시와 Config 변경이 새도록 하지 않는다.
local Loader = {}

local holder = nil

function Loader.new(_rootDir)
	local source = game:GetService("ServerScriptService"):WaitForChild("TycoonServer"):WaitForChild("Growth")
	if holder == nil then
		holder = Instance.new("Folder")
		holder.Name = "_GrowthTestClones"
		holder.Parent = script.Parent
	end
	local folder = source:Clone()
	folder.Parent = holder
	return {
		require = function(name: string)
			return require(folder:FindFirstChild(name))
		end,
	}
end

return Loader
