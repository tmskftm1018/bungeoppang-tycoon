--!strict
local Labels = {}

local names: {[string]: string} = {
	flour = "밀가루", red_bean_paste = "팥소", custard = "슈크림", sweet_potato = "고구마",
	chocolate = "초콜릿", pizza_filling = "피자 속재료", rainbow_sugar = "무지개 설탕", gold_flakes = "금빛 가루", star_dust = "별가루",
	red_bean = "팥 붕어빵", pizza = "피자 붕어빵", rainbow = "무지개 붕어빵", golden = "황금 붕어빵", space = "우주 붕어빵",
	common = "일반", normal = "일반", rare = "희귀", epic = "영웅", legendary = "전설", mythic = "신화", hidden = "히든",
	cook = "요리사", seller = "판매원", materials = "재료 담당", guard = "경비원", manager = "매니저", business = "가맹 전문가", collector = "수집 전문가",
	lock_basic = "기본 잠금장치", lock_reinforced = "강화 잠금장치", cctv = "CCTV", alarm = "경보 시스템",
	auto_gate = "자동 보안 게이트", advanced = "첨단 보안 시스템",
	dexterity = "손재주", tool_basic = "기본 수집 도구", tool_pro = "전문 수집 도구", gloves_basic = "수집 장갑",
	gloves_pro = "고급 수집 장갑", focus_collect = "집중 수집",
	basic_bungeoppang = "붕어빵 풍선", giant_bungeoppang = "대형 붕어빵 풍선", dancing_air_sign = "춤추는 에어간판",
	golden_bungeoppang = "황금 붕어빵 풍선", rainbow_bungeoppang = "무지개 풍선",
	shop = "가게", machine = "생산 기계", worker = "알바생", balloon = "풍선",
	money = "원", diamonds = "다이아", xp = "경험치", protectionTicket = "실패 방어권",
	wealth = "현재 재산", sales = "누적 매출", franchises = "가맹점", produced = "누적 생산", workers = "알바생 능력", raids = "약탈 성공",
	double_sales = "수익 2배", double_xp = "경험치 2배", extra_worker_slot = "추가 알바생 슬롯",
	extra_storage = "추가 보관함", vip = "VIP", diamonds_small = "다이아 50개", protection_ticket = "실패 방어권",
	protection_ticket_pack = "실패 방어권 3개",
	shop_skin_winter = "눈꽃 가게", worker_skin_winter = "눈꽃 유니폼",
	machine_skin_winter = "눈꽃 생산 기계", balloon_skin_winter = "눈꽃 풍선",
	growth_first_sale = "첫 손님 맞이하기", milestone_level_2 = "레벨 2 달성", milestone_level_5 = "레벨 5 달성",
	milestone_franchise_4 = "4호점 열기", milestone_franchise_7 = "7호점 열기",
	event_weekly_market = "이번 주 장터 판매", event_weekly_collect = "이번 주 재료 원정",
	daily_sell_100 = "붕어빵 100개 판매", daily_produce_50 = "붕어빵 50개 생산", daily_raid_1 = "약탈 1회 성공",
	daily_recruit_1 = "알바생 1명 모집", daily_upgrade_1 = "강화 1회", growth_upgrade_5 = "강화 5회",
	growth_balloon_1 = "풍선 첫 설치", growth_franchise_1 = "프랜차이즈 1호점 열기",
	growth_raid_10 = "약탈 10회 성공", growth_recruit_10 = "알바생 10명 모집",
}

function Labels.name(id: string?): string
	if not id then return "—" end
	local key = id:match("([^%.]+)$") or id
	local slot = key:match("^worker_(%d+)$")
	if slot then return "알바 슬롯 " .. slot end
	slot = key:match("^balloon_(%d+)$")
	if slot then return "풍선 슬롯 " .. slot end
	if id:match("^recipe%.") and (key == "custard" or key == "sweet_potato" or key == "chocolate") then
		return (names[key] or key) .. " 붕어빵"
	end
	return names[key] or id
end

function Labels.worker(workerId: string, rarityId: string): string
	local role = workerId:match("^([^_]+)_") or workerId
	return string.format("%s · %s", Labels.name(role), Labels.name(rarityId))
end

function Labels.chance(value: number?): string
	local percent = (value or 0) * 100
	if percent > 0 and percent < 0.0001 then return "<0.0001%" end
	return (string.format("%.4f", percent):gsub("0+$", ""):gsub("%.$", "")) .. "%"
end

return Labels
