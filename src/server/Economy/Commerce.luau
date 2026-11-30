local Commerce = {}

local MAX_AMOUNT = 9000000000000

function Commerce.new(catalog, deployment, enabled, paidProtectionEnabled)
	local items, products, passPerks = {}, {}, {}

	local function addConfigured(definitions, ids, kind)
		for _, item in ipairs(definitions) do
			local robloxId = ids[item.id]
			local available = enabled and type(robloxId) == "number" and robloxId > 0 and robloxId % 1 == 0
				and (not item.needsProtectionApproval or paidProtectionEnabled == true)
			table.insert(items, {
				id = item.id, kind = kind, robloxId = if available then robloxId else nil,
				labelKey = "product." .. item.id, available = available,
			})
			if available then
				if kind == "pass" then
					assert(not passPerks[robloxId], "Duplicate game pass ID")
					passPerks[robloxId] = item.entitlement
				else
					assert(not products[robloxId], "Duplicate developer product ID")
					products[robloxId] = item
				end
			end
		end
	end

	addConfigured(catalog.passItems, deployment.gamePassIds, "pass")
	addConfigured(catalog.productItems, deployment.developerProductIds, "developerProduct")
	table.insert(items, { id = "protection_ticket", kind = "inGame", labelKey = "product.protection_ticket", available = true })

	local function applyReceipt(draft, purchaseId, productId)
		if type(purchaseId) ~= "string" or #purchaseId == 0 or #purchaseId > 128 then
			return false, "BAD_REQUEST"
		end
		local prior = draft.internal.receipts[purchaseId]
		if prior then
			if prior == productId then
				return true
			end
			return false, "CONFLICT"
		end
		local item = products[productId]
		if not item then
			return false, "UNAVAILABLE"
		end
		if item.diamonds then
			if draft.wallet.diamonds > MAX_AMOUNT - item.diamonds then
				return false, "NO_SPACE"
			end
			draft.wallet.diamonds += item.diamonds
			draft.commerce.paidLinkedDiamonds = (draft.commerce.paidLinkedDiamonds or 0) + item.diamonds
		end
		if item.cosmeticId then
			draft.world.cosmetics.ownedById[item.cosmeticId] = true
		end
		if item.protectionTickets then
			local franchise = draft.franchise
			if franchise.protectionTickets > MAX_AMOUNT - item.protectionTickets then
				return false, "NO_SPACE"
			end
			franchise.protectionTickets += item.protectionTickets
			franchise.paidProtectionTickets = (franchise.paidProtectionTickets or 0) + item.protectionTickets
		end
		draft.internal.receipts[purchaseId] = productId
		return true
	end

	return {
		catalog = function(canUsePaidProtection)
			local visible = table.clone(items)
			for i, item in ipairs(items) do
				if item.id == "protection_ticket_pack" and not canUsePaidProtection then
					visible[i] = { id = item.id, kind = item.kind, labelKey = item.labelKey, available = false }
				end
			end
			return { products = visible }
		end,
		passPerks = passPerks,
		applyReceipt = applyReceipt,
	}
end

return Commerce
