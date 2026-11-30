-- 견적(quoteId) 캐시: 플레이어 + 범위(scope) + 조건 지문에 연결. 수명·개수 제한.
-- 같은 조건이면 같은 quoteId를 재사용해 스냅샷마다 ID가 바뀌지 않게 한다.
local Quotes = {}

function Quotes.new(ttl: number, maxPerUser: number)
	return { byUser = {}, ttl = ttl, maxPerUser = maxPerUser }
end

local function prune(store, list, now)
	for i = #list, 1, -1 do
		if list[i].expiresAt <= now then
			table.remove(list, i)
		end
	end
	while #list > store.maxPerUser do
		table.remove(list, 1)
	end
end

function Quotes.issue(store, userId: number, scope: string, fingerprint: string, now: number, newId: () -> string): string
	local list = store.byUser[userId]
	if list == nil then
		list = {}
		store.byUser[userId] = list
	end
	prune(store, list, now)
	for _, quote in list do
		if quote.scope == scope and quote.fingerprint == fingerprint then
			quote.expiresAt = now + store.ttl
			return quote.quoteId
		end
	end
	local quote = { quoteId = newId(), scope = scope, fingerprint = fingerprint, expiresAt = now + store.ttl }
	table.insert(list, quote)
	prune(store, list, now)
	return quote.quoteId
end

-- 반환: true면 현재 조건과 일치. false면 CONFLICT로 새 확인을 유도한다.
function Quotes.check(store, userId: number, scope: string, quoteId, fingerprint: string, now: number): boolean
	if type(quoteId) ~= "string" then
		return false
	end
	local list = store.byUser[userId]
	if list == nil then
		return false
	end
	for _, quote in list do
		if quote.quoteId == quoteId then
			return quote.scope == scope and quote.fingerprint == fingerprint and quote.expiresAt > now
		end
	end
	return false
end

function Quotes.clear(store, userId: number)
	store.byUser[userId] = nil
end

return Quotes
