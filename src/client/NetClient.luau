--!strict
-- src/client/NetClient.luau
-- C 소유: 클라이언트 공통 통신 래퍼 (Update 선구독, State.Get, requestId, 중복 방지, 재시도)

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")

export type Transport = {
	fireServer: (action: string, requestId: string, payload: { [string]: any }) -> (),
	onUpdate: (handler: (topic: string, data: any) -> ()) -> (),
}

export type ResultPayload = {
	requestId: string,
	action: string,
	ok: boolean,
	data: any?,
	errorCode: string?,
}

local CONTRACT_VERSION = 2
local MAX_STATE_GET_RETRIES = 19

local ERROR_LABELS: { [string]: string } = {
	BAD_REQUEST = "요청 형식이 올바르지 않습니다.",
	NOT_READY = "서버를 준비 중입니다. 잠시 후 다시 시도합니다.",
	PROTOCOL_MISMATCH = "클라이언트 버전이 다릅니다. 재접속이 필요합니다.",
	FORBIDDEN = "조건 또는 권한이 부족합니다.",
	NOT_ENOUGH = "재화 또는 재료가 부족합니다.",
	COOLDOWN = "재사용 대기 시간이 남아 있습니다.",
	EXPIRED = "만료된 항목입니다.",
	NO_SPACE = "보관 공간이 가득 찼습니다.",
	CONFLICT = "최신 상태와 다릅니다. 정보를 다시 불러옵니다.",
	UNAVAILABLE = "현재 이용할 수 없습니다.",
	RESTRICTED = "지역 또는 정책 제한으로 이용할 수 없습니다.",
	INTERNAL = "일시적인 오류가 발생했습니다.",
	ALREADY_OWNED = "이미 영구 보유 중인 레시피입니다.",
	ALREADY_RAIDING = "이미 약탈을 진행 중입니다.",
	ATTACKER_COOLDOWN = "다음 약탈까지 잠시 기다려 주세요.",
	DEAD = "캐릭터가 다시 등장한 후 시도해 주세요.",
	DIED = "캐릭터가 쓰러져 약탈이 취소됐습니다.",
	LEVEL_REQUIRED = "필요 레벨을 먼저 달성해 주세요.",
	MAX_LEVEL = "최대 레벨에 도달했습니다.",
	NOT_ENOUGH_EARNED = "플레이로 획득한 잔액이 부족합니다.",
	OWN_PLOT = "내 가게는 약탈할 수 없습니다.",
	OWNER_LOADING = "상대 가게가 준비 중입니다.",
	OWNER_OFFLINE = "접속 중인 가게만 약탈할 수 있습니다.",
	PAID_RANDOM_RESTRICTED = "현재 계정은 특별 모집을 이용할 수 없습니다.",
	PLOT_EMPTY = "비어 있는 가게입니다.",
	PLOT_REASSIGNED = "가게 주인이 바뀌었습니다.",
	POLICY_PENDING = "특별 모집 이용 가능 여부를 확인 중입니다.",
	PROTECTED_STOCK = "상대 가게의 남은 재료는 보호됩니다.",
	PROTECTED = "초보 보호 중인 플레이어입니다.",
	QUOTE_CHANGED = "조건이 바뀌었습니다. 최신 견적을 확인해 주세요.",
	ROLL_FAILED = "약탈에 실패했습니다.",
	TARGET_BUSY = "다른 플레이어가 이 가게에서 약탈 중입니다.",
	TARGET_GONE = "대상이 사라졌습니다.",
	TARGET_UNAVAILABLE = "지금은 이 항목을 가져갈 수 없습니다.",
	TOO_FAR = "보관함이나 창고에 더 가까이 다가가세요.",
	TRANSFER_PENDING = "재료 이체를 확인 중입니다.",
	VICTIM_COOLDOWN = "이 가게는 잠시 약탈로부터 보호됩니다.",
	VICTIM_HIT_CAP = "이 가게의 약탈 보호 한도가 적용됐습니다.",
	VICTIM_LEFT = "가게 주인이 나갔습니다.",
}

local NetClient = {}
NetClient.__index = NetClient

function NetClient.new(store: any, customTransport: Transport?)
	local self = setmetatable({}, NetClient)
	self._store = store
	self._transport = customTransport :: Transport?
	self._inflightByRequestId = {} :: { [string]: {
		action: string,
		dedupKey: string,
		callback: ((ResultPayload) -> ())?,
	} }
	self._inflightKeyToReqId = {} :: { [string]: string }
	self._saleFxHandlers = {} :: { (any) -> () }
	self._started = false
	self._stateGetAttempts = 0
	return self
end

function NetClient.getErrorLabel(errorCode: string?): string
	if errorCode and ERROR_LABELS[errorCode] then
		return ERROR_LABELS[errorCode]
	end
	return errorCode or "알 수 없는 오류"
end

function NetClient:onSaleFx(handler: (any) -> ())
	table.insert(self._saleFxHandlers, handler)
end

function NetClient:_newRequestId(): string
	return HttpService:GenerateGUID(false)
end

function NetClient:_createRobloxTransport(): Transport
	local remotes = ReplicatedStorage:WaitForChild("TycoonRemotes", 15)
	assert(remotes, "ReplicatedStorage/TycoonRemotes를 찾을 수 없습니다.")
	local actionRemote = remotes:WaitForChild("Action", 15) :: RemoteEvent
	local updateRemote = remotes:WaitForChild("Update", 15) :: RemoteEvent

	return {
		fireServer = function(action: string, requestId: string, payload: { [string]: any })
			actionRemote:FireServer(action, requestId, payload)
		end,
		onUpdate = function(handler: (topic: string, data: any) -> ())
			updateRemote.OnClientEvent:Connect(handler)
		end,
	}
end

function NetClient:start()
	if self._started then
		return
	end
	self._started = true

	if not self._transport then
		self._transport = self:_createRobloxTransport()
	end

	(self._transport :: Transport).onUpdate(function(topic: string, data: any)
		self:_handleUpdate(topic, data)
	end)

	self:_requestInitialState()
end

function NetClient:_requestInitialState()
	self._stateGetAttempts += 1
	self:request("State.Get", { contractVersion = CONTRACT_VERSION }, function(result: ResultPayload)
		if result.ok then
			return
		end
		if result.errorCode == "PROTOCOL_MISMATCH" then
			self._store:setConnectionStatus("protocol_mismatch")
			self._store:pushToast("error", ERROR_LABELS.PROTOCOL_MISMATCH, 10)
			return
		end
		if result.errorCode == "NOT_READY" and self._stateGetAttempts < MAX_STATE_GET_RETRIES then
			local backoff = math.min(4, 0.5 * self._stateGetAttempts)
			task.delay(backoff, function()
				self:_requestInitialState()
			end)
			return
		end
		self._store:setConnectionStatus("error")
		self._store:pushToast("error", NetClient.getErrorLabel(result.errorCode), 5)
	end, "State.Get")
end

function NetClient:request(
	action: string,
	payload: { [string]: any }?,
	callback: ((ResultPayload) -> ())?,
	dedupKey: string?
): string?
	if self._store.connectionStatus == "protocol_mismatch" and action ~= "State.Get" then
		self._store:pushToast("error", ERROR_LABELS.PROTOCOL_MISMATCH)
		return nil
	end

	local key = dedupKey or action
	if self._inflightKeyToReqId[key] ~= nil then
		return nil
	end

	local requestId = self:_newRequestId()
	self._inflightKeyToReqId[key] = requestId
	self._inflightByRequestId[requestId] = {
		action = action,
		dedupKey = key,
		callback = callback,
	}
	self._store:setPending(key, true)

	local body = if typeof(payload) == "table" then payload else {}
	local function send()
		(self._transport :: Transport).fireServer(action, requestId, body)
	end
	send()
	task.delay(4, function()
		if self._inflightByRequestId[requestId] then send() end
	end)
	task.delay(12, function()
		if self._inflightByRequestId[requestId] then
			self:_handleUpdate("Result", { requestId = requestId, action = action, ok = false, errorCode = "NOT_READY" })
		end
	end)
	return requestId
end

function NetClient:_handleUpdate(topic: string, data: any)
	if topic == "Result" then
		local result = data :: ResultPayload
		local pending = self._inflightByRequestId[result.requestId]
		if pending then
			self._inflightByRequestId[result.requestId] = nil
			if self._inflightKeyToReqId[pending.dedupKey] == result.requestId then
				self._inflightKeyToReqId[pending.dedupKey] = nil
			end
			self._store:setPending(pending.dedupKey, false)
		end

		if not result.ok then
			if result.errorCode == "PROTOCOL_MISMATCH" then
				self._store:setConnectionStatus("protocol_mismatch")
			end
			if result.action ~= "State.Get" then
				self._store:pushToast("error", NetClient.getErrorLabel((result.data and result.data.reasonCode) or result.errorCode))
			end
		end

		if result.ok and result.action == "Raid.Start" and typeof(result.data) == "table" and result.data.raidId then
			self._store:applyRaidProgress({
				raidId = result.data.raidId,
				plotId = result.data.plotId or "",
				kind = result.data.kind or "recipe",
				finishAt = result.data.finishAt or 0,
				state = "started",
			})
		end

		if pending and pending.callback then
			pending.callback(result)
		end
	elseif topic == "Snapshot" then
		if not self._store:applySnapshot(data) and typeof(data) == "table"
			and data.catalogBaseRevision ~= nil and data.revision > self._store.snapshotRevision then
			self:request("State.Get", { contractVersion = CONTRACT_VERSION })
		end
	elseif topic == "PublicWorld" then
		self._store:applyPublicWorld(data)
	elseif topic == "WorldDelta" then
		if self._store.publicWorldRevision >= 0 and not self._store:applyWorldDelta(data) then
			self:request("State.Get", { contractVersion = CONTRACT_VERSION })
		end
	elseif topic == "SaleFx" then
		for _, handler in ipairs(self._saleFxHandlers) do
			handler(data)
		end
	elseif topic == "RaidProgress" then
		self._store:applyRaidProgress(data)
	elseif topic == "RaidAlert" then
		self._store:pushRaidAlert(data)
		self._store:pushToast("warning", "[보안 경보] 누군가 내 가게를 약탈하려 합니다!", 5)
	end
end

return NetClient
