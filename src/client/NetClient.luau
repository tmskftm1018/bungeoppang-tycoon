--!strict
-- src/client/NetClient.luau
-- C 소유: 클라이언트 공통 통신 래퍼 (Update 선구독, State.Get, requestId, 중복 방지, 재시도)

local ReplicatedStorage = game:GetService("ReplicatedStorage")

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
local MAX_STATE_GET_RETRIES = 6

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
}

local NetClient = {}
NetClient.__index = NetClient

function NetClient.new(store: any, customTransport: Transport?)
	local self = setmetatable({}, NetClient)
	self._store = store
	self._transport = customTransport :: Transport?
	self._reqSeq = 0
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

function NetClient:_newRequestId(action: string): string
	self._reqSeq += 1
	return string.format("c_%d_%d_%s", self._reqSeq, math.floor(os.clock() * 1000), action)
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

	local requestId = self:_newRequestId(action)
	self._inflightKeyToReqId[key] = requestId
	self._inflightByRequestId[requestId] = {
		action = action,
		dedupKey = key,
		callback = callback,
	}
	self._store:setPending(key, true)

	local body = if typeof(payload) == "table" then payload else {}
	(self._transport :: Transport).fireServer(action, requestId, body)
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
				self._store:pushToast("error", NetClient.getErrorLabel(result.errorCode))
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
		self._store:applySnapshot(data)
	elseif topic == "PublicWorld" then
		self._store:applyPublicWorld(data)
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
