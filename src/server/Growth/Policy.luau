-- PolicyService 유료 확률형 아이템 제한 캐시. state: "unknown" | "allowed" | "restricted"
local Policy = {}

function Policy.state(G, userId: number): string
	local entry = G.policy[userId]
	return entry and entry.state or "unknown"
end

-- 동기 조회(핸들러 스레드에서 호출). 실패하면 unknown 유지.
function Policy.fetch(G, player): string
	local ok, restricted = G.env.fetchPaidRandomRestricted(player)
	local state = "unknown"
	if ok then
		state = restricted and "restricted" or "allowed"
	end
	G.policy[player.UserId] = { state = state }
	return state
end

function Policy.ensure(G, player): string
	local state = Policy.state(G, player.UserId)
	if state == "unknown" then
		state = Policy.fetch(G, player)
	end
	return state
end

function Policy.clear(G, userId: number)
	G.policy[userId] = nil
end

return Policy
