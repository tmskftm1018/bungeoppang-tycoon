local Audience = {}

function Audience.nearby(playersByUserId, center, radius, visit)
	for _, player in pairs(playersByUserId) do
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		if root and root:IsA("BasePart") and (root.Position - center).Magnitude <= radius then
			visit(player)
		end
	end
end

return Audience
