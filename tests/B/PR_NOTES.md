# B PR — 알바생·약탈·보안·운·퀘스트 (src/server/Growth)

## integration/v4 반영 사항 (A 계약·C UI·V4 기획안 대조 후)

- 퀘스트 저장 형태를 A의 Snapshot 공개 필드와 C UI에 맞춤: `questProgress[questId] = {progress, target, completed, claimed, cycleId, resetAt?, lastClaimAt?}`, 내부 값은 `_period/_daily/_total/_seen/_seenOrder`(A가 `_` 키를 숨김).
- `Raid.Equip` 해제는 `itemId = "none"`(A 라우터가 빈 문자열을 거절).
- `catalog.growth.raidUpgrades[].slotId` 추가(C UI가 읽음). 집중 수집 스킬은 `focus_collect` 업그레이드로 돈 해금·강화(기획안 9-05), 미해금 시 `Raid.ActivateSkill` → FORBIDDEN.
- 훔친 레시피 사용 시간을 등급별로(기획안 7): normal 30분, rare 20, epic 15, legendary 10, mythic 5, hidden 3.
- 보안 6단계 이름을 기획안 3-2 순서로: lock_basic, lock_reinforced, cctv, alarm, auto_gate, advanced.
- 초보 보호 `protectedBelowLevel = 1`(통합 테스트용으로 꺼 둠, 출시 전 조정).
- 이체 ID `raidxfer:<GUID>` = 45자(A 제한 48자 이내).


## 상태 (제안 / 실행 / 통합 구분)

| 구분 | 내용 |
|---|---|
| 제안(작성됨) | `src/server/Growth/*` 13개 모듈, `tests/B/*` 테스트 7개 파일 |
| 실행됨 | 정적 점검만 함(비 Luau 문법 grep). **Luau 런타임이 없어 테스트는 아직 실행하지 못함** |
| 통합됨 | 없음. GitHub 저장소·기준 main 커밋·A의 `Contract.luau`를 받지 못함 |

- 계약: 공통 명세 v2 본문 기준(`contractVersion = 2`, `schemaVersion = 1`). repo의 Contract와 대조하지 못했으므로 **이름·토픽·오류 문자열은 명세 본문의 철자를 그대로 사용**했다. A의 Contract가 합쳐지면 차이를 대조해야 한다.
- 기준 main 커밋: 없음(저장소 없음). 브랜치·PR을 만들지 않았다.

## 변경 파일과 소유권 (모두 B 소유 경로)

```
src/server/Growth/Service.luau   공개 진입점 register(ctx)/start(ctx), 액션 15개, catalog "growth"
src/server/Growth/Config.luau    서버 카탈로그·임시 밸런스
src/server/Growth/Env.luau       Roblox 런타임 접근(시계·난수·위치·PolicyService) — 테스트에서 교체
src/server/Growth/Util.luau      growth 기본값, 한도 조회, 차감·지급 어댑터
src/server/Growth/Quotes.luau    quoteId 캐시(TTL 300s, 사용자당 16개)
src/server/Growth/Policy.luau    유료 확률형 제한 캐시
src/server/Growth/Effects.luau   getEffects(순수), 경비/수집 전문가 효과
src/server/Growth/Workers.luau   모집·배치·강화·합성·awardWorker·getWorkerScore
src/server/Growth/RaidMath.luau  방어/단축 6종/시간/성공률/수량(순수)
src/server/Growth/Raids.luau     Inspect/Start/Cancel, tick, 확정, 이체 pending 복구, 보안·장비·스킬
src/server/Growth/Luck.luau      Luck.Preview / Luck.Upgrade
src/server/Growth/Quests.luau    이벤트 구독·중복 방지·Quest.Claim
src/server/Growth/Catalog.luau   Snapshot.catalog.growth
tests/B/loader.luau              Lune에서 require(script.Parent.X) 흉내
tests/B/fakes.luau               A·C 가짜 ctx(테스트 전용 mock)
tests/B/harness.luau, run.luau, spec_workers.luau, spec_raids.luau, spec_luck_quests.luau
```

`.luau` = ModuleScript. Script Sync 결과: `ServerScriptService/TycoonServer/Growth/Service` 등. `tests/`는 동기화 밖.

## 테스트 실행 방법 (미실행)

```
lune run tests/B/run.luau     # 저장소 루트에서. Lune 0.8+ 필요
```

검증 항목(완료 기준 대응): 모집 가용/정책 제한/조회 실패, earnedOnly, 견적 CONFLICT, 가방 한도, 슬롯 범위, 합성 중복 UID·배치 중 거절, 약탈 시작 검증 7종, 진행 중 재배정·피해자 퇴장·사망·이탈 취소, 완료 직전 재확인, 원본 레시피 유지·만료 갱신, 재료 이체 applied/rejected/pending→applied(같은 transferId·1회 적용), 재접속 복구, 동시 소모 시 A가 수량 축소, 단축 6종 개별/합산/상한/최소시간/시작 시 고정, 운 성공·실패·견적 만료, 퀘스트 이벤트 중복·수령 중복·일일 초기화·보상 실패 시 미수령.

## Studio 실행 단계와 기대값 (미실행)

1. A의 Bootstrap이 `Growth.Service.register(ctx)` → `start(ctx)`를 호출하는지 확인. 출력에 `[Growth]` 오류 없음.
2. 서버+클라이언트 3명(Test → Clients and Servers). 플레이어 레벨 3 이상으로 설정(초보 보호 `protectedBelowLevel = 3`).
3. P1이 P2 가게 recipeAnchor 14스터드 안에서 `Raid.Start {kind="recipe"}` → Result에 raidId/finishAt, 10초 뒤 RaidProgress completed/succeeded, P1 `recipes.temporaryById[id].expiresAt = now+1800`, P2 영구 레시피 유지. 이후 A의 판매가 임시 레시피로 동작하는지.
4. 진행 중 P2 퇴장 → P1에게 cancelled/VICTIM_LEFT. 진행 중 P1이 20스터드 밖 → TOO_FAR.
5. 재료 약탈 진행 중 P2가 같은 재료로 생산 → 완료 보상 수량이 `재고 − minRaidRemaining` 이하.
6. 다이아 특별 모집: 제한 계정(또는 Env 교체)에서 RESTRICTED, 일반 모집은 가능.

## C가 바로 연결할 응답 (Result.data / push)

| action | 성공 data |
|---|---|
| Worker.Recruit | `{workerUid, workerId, rarityId}` |
| Worker.Equip | `{slotId, workerUid}` |
| Worker.Unequip | `{slotId}` |
| Worker.Upgrade | `{workerUid, level, paidAmount}` |
| Worker.Fuse | `{workerUid, workerId, rarityId, consumed=[uid]}` |
| Security.Upgrade | `{newLevel, paidAmount}` |
| Raid.Inspect | `{targets=[{id, labelKey}]}` (수량·방어 수치 없음) |
| Raid.Start | `{raidId, plotId, kind, finishAt, state="started"}` |
| Raid.Cancel | `{raidId, state="cancelled"}` |
| Raid.Upgrade | `{upgradeId, newLevel, paidAmount}` |
| Raid.Equip | `{slotId, itemId}` (`itemId=""`이면 해제) |
| Raid.ActivateSkill | `{skillId, activeUntil, readyAt}` (Unix 초, Snapshot.serverNow와 비교) |
| Luck.Preview | `{quoteId, nextLevel, cost, chance, canAttempt, reasonCode?, effectsAfter?}` |
| Luck.Upgrade | `{outcome, newLevel, paidAmount}` |
| Quest.Claim | `{questId, reward={kind, amount? , workerId?, workerUid?}}` |

실패 시 `ok=false, errorCode` + 가능하면 `data.reasonCode`:
`OWN_PLOT, PLOT_EMPTY, OWNER_OFFLINE, OWNER_LOADING, DEAD, TOO_FAR, PROTECTED, ALREADY_RAIDING, TARGET_BUSY, ATTACKER_COOLDOWN(+retryAt), VICTIM_COOLDOWN, VICTIM_HIT_CAP, ALREADY_OWNED, TARGET_UNAVAILABLE, PROTECTED_STOCK, QUOTE_CHANGED, PAID_RANDOM_RESTRICTED, POLICY_PENDING, MAX_LEVEL`.

**RaidProgress** (공격자에게만): `{raidId, plotId, kind, finishAt, state}`
- `started` → (`pending`, 재료만) → `completed` + `outcome`
- succeeded: `reward={kind, targetId, quantity, expiresAt?}` (expiresAt은 레시피만)
- failed: `reasonCode` = `ROLL_FAILED | ALREADY_OWNED | TARGET_GONE | NOT_ENOUGH | NO_SPACE | …`
- cancelled: `reasonCode` = `USER | ATTACKER_LEFT | VICTIM_LEFT | PLOT_REASSIGNED | DIED | TOO_FAR`
- pending 재시도 중이면 `reasonCode="TRANSFER_PENDING"`. 서버 내부 "resolving"은 started로 보인다(이때 Cancel → CONFLICT).

**RaidAlert** (피해자에게만): `{raidId, plotId, kind}` — 보안 단계의 alertChance로 시작 시 1회 판정.

**catalog.growth**: `workers, recruitPools{quoteId, outcomes[{workerId,rarityId,chance}], price, available, reasonCode?}, workerSlots{workerUid?}, securityLevels{level,current,owned,price?,addSeconds,successPenalty,quantityReduction,alertChance}, raidUpgrades{kind="dexterity"|"item"|"skill", slot?, level, maxLevel, reduction, equipped, price?, activeUntil?, readyAt?}, quests{kind,metric,target,progress,claimed,reward}` + B 보조 필드 `raidStatus{attackReadyAt, masteryById, transferPending, maxTimeReduction, minSeconds}`, `effects`, `questResetAt`.

## 서버 간 계약 사용

- 등록: `ctx.growth.getWorkerScore / awardWorker / getEffects`, `ctx.registerCatalog("growth")`, 액션 15개.
- 발행: `WorkerRecruited {eventId="recruit:<uid>", …}`, `RaidSucceeded {eventId="raid:<raidId>" | "raidxfer:<raidId>", kind, targetId, quantity}`.
- 구독: `ProfileReady`(정책 조회·이체 복구), `ProfileClosing`(약탈 취소), 퀘스트용 `SalesCommitted, ProductionCommitted, UpgradeCommitted, FranchiseOpened, RaidSucceeded, WorkerRecruited, BalloonPlaced`.
- 난수·UID·transferId는 모두 `mutate` 밖에서 준비. 퀘스트 이벤트는 `이벤트명:eventId`로 최근 256개 중복 차단.
- 재료 이체: 확정 전 공격자 `growth.pendingRaidTransfer`에 표식 저장 → `transferMaterials(transferId="raidxfer:<raidId>", …)` → applied/rejected에서 표식 제거. pending이면 같은 ID로만 재시도, 재접속 시 `ProfileReady`에서 복구. 표식이 남아 있으면 새 약탈 시작 불가.

## 팀 합의가 필요한 변경 (A의 공용 계약 PR 후보)

1. **다이아 차감 API 없음** — `ctx.economy.spendDiamonds(draft, amount, purpose)`를 제안. 없으면 B가 `draft.wallet.diamonds`를 직접 차감(임시).
2. **보상 지급 API 없음** — `ctx.economy.grantMoney / grantDiamonds / grantProtectionTickets(draft, amount, source)` 제안. 없으면 직접 증가(임시). 퀘스트 보상 돈은 earned로 취급.
3. **임시 레시피 부여** — 현재 B가 `draft.recipes.temporaryById[id] = {expiresAt}`를 직접 쓴다(만료 = max(기존, now+1800), Unix 초). A의 `grantTemporaryRecipe` 함수가 생기면 교체.
4. **growth 추가 필드** — `raidMasteryById, raidCooldowns{attackUntil, skillActiveUntil, skillReadyAt}, pendingRaidTransfer`. A의 Snapshot 필터에서 `pendingRaidTransfer`는 내부 재시도 기록이므로 **제외**해 주세요(화면은 `catalog.growth.raidStatus.transferPending` 사용).
5. **ProfileClosing 동기 콜백** — `ctx.growth.onProfileClosing(userId)`를 등록함. A가 이것을 동기 호출하거나 ProfileClosing 이벤트를 커밋 전에 전달하는지 확정 필요(둘 다 멱등).
6. 토픽 이름 `RaidProgress`, `RaidAlert` / 실패 응답에도 `data.reasonCode` 포함.
7. 피해자 쿨타임·피격 횟수는 **세션 메모리**(서버 이동 시 초기화). 공격자 쿨타임은 프로필에 저장(취소해도 적용).
8. 합성은 `WorkerRecruited`를 발행하지 않음(모집 퀘스트에 미반영).
9. C와: 초보자 연습 가게 미구현(현재는 레벨 3 미만 가게 보호만). 경보·진행 바 표시는 위 페이로드 기준.

## 임시 밸런스 (Config.luau)

- 등급 power 1/1.6/2.5/4/6/8, maxLevel 30/25/20/15/12/10(낮은 등급이 더 오래 육성), 레벨당 +10%.
- 역할 효과(power 1당): 요리 생산 +5%, 판매 판매 +5%, 재료 재료비 −3%(하한 0.5), 매니저 생산·판매 +2%, 사업가 프랜차이즈 +0.5%p, 경비 +1.5s/−2%p/−3%, 수집 전문가 −3%(상한 25%).
- 모집: 일반 500 money(earnedOnly) 70/25/5(일반/희귀/영웅), 특별 50 diamonds 50/35/12/3(희귀~신화). 히든은 보상 지급만.
- 보안 6단계 가격 0/2k/6k/15k/40k/100k, 추가 0~10s, 성공률 −0~20%p, 수량 −0~30%, 경보 25%/40%/100%….
- 약탈: 레시피 10s·75%, 재료 8s·85%·10개, 시작 14·이탈 20스터드, 공격자 30s, 피해자 45s, 10분 5회, 단축 합산 상한 60%, 최소 3s.
- 단축 6종: 손재주 2%/lv(10), 도구 5~17.5%, 장갑 4~15.5%, 수집 전문가, 숙련 3%/단계(3·10·25·50·100회), 집중 스킬 15%·60s·쿨 300s.
- 운: 비용 1000×1.6^lv, 확률 90%−4%p/lv(최소 10%), 최대 20. lv당 good+5%·vip+3%·legendary+2%·hidden+1% 가중치, 추가 판매 +0.5%p, 희귀 재료 +0.3%p.
- 퀘스트 10종(일일 5, 성장 5), 초기화 UTC 0시.
