-- 실행: 저장소 루트에서 `lune run tests/B/run.luau`
local process = require("@lune/process")

local specs = {
	require("./spec_workers"),
	require("./spec_raids"),
	require("./spec_luck_quests"),
}

local passed, failed = 0, 0
for _, spec in specs do
	for _, case in spec do
		local ok, err = pcall(case.fn)
		if ok then
			passed += 1
			print("PASS  " .. case.name)
		else
			failed += 1
			print("FAIL  " .. case.name .. "\n      " .. tostring(err))
		end
	end
end

print(string.format("\n%d passed, %d failed", passed, failed))
process.exit(failed == 0 and 0 or 1)
