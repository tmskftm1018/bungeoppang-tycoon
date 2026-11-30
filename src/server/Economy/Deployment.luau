-- Studio and unpublished test places default to in-memory storage.
-- Enter the approved test place IDs and store prefix before exercising DataStore.
return table.freeze({
	persistentPlaceIds = table.freeze({}),
	storePrefix = "Bungeoppang_dev_v1",
	paidProductPlaceIds = table.freeze({}),
	paidProtectionPlaceIds = table.freeze({}),
	materialTransferPlaceIds = table.freeze({}),
	gamePassIds = table.freeze({}),
	developerProductIds = table.freeze({}),
})
