# 3인 통합 절차

공용 네트워크 계약은 v2, 플레이어 저장 스키마는 v1이다. 브랜치를 만들기 전 A의 코드가 들어 있는 `main` 커밋을 세 팀원이 공유한다. 각 AI에 그 커밋, 이 문서, `src/shared/Contract.luau`, 자기 역할 프롬프트를 제공한다.

## 소유 경로와 Script Sync

| GitHub 경로 | Studio Explorer 경로 |
|---|---|
| `src/shared` | `ReplicatedStorage/TycoonShared` |
| `src/server` | `ServerScriptService/TycoonServer` |
| `src/client` | `StarterPlayer/StarterPlayerScripts/TycoonClient` |

A는 `src/shared/Contract.luau`, `src/server/Bootstrap.server.luau`, `src/server/Economy`, 통합 문서와 공용 테스트를 관리한다. B의 서버 진입점은 `src/server/Growth/Service.luau`다. C의 진입점은 `src/server/World/Service.luau`와 `src/client/Main.local.luau`다.

개인 테스트 장소의 각 Explorer 폴더를 우클릭하고 **Script Sync → Sync with Directory**에서 위 Git 경로를 연결한다. 빈 `src/client` 폴더는 C가 첫 클라이언트 파일을 올릴 때 만들 수 있다. 각자 자기 작업 브랜치를 개인 장소에서 테스트한다. 공유 개발 장소에는 A가 검토·병합된 `main`의 스크립트를 반영하고, C가 Studio에서 맵과 모델을 관리한다. 브랜치를 바꾸기 전에 Script Sync를 중지하거나 별도 체크아웃과 테스트 장소를 사용한다. 충돌 창에는 변경·삭제될 스크립트가 보이므로 반영 전에 확인한다.

`.luau`는 ModuleScript, `.server.luau`는 서버 Script, `.local.luau`는 LocalScript다. `tests/`와 `docs/`는 동기화 폴더 밖에 둔다. 임시 HUD는 사용자 제공 A 테스트 장소에만 포함된다.

## 서버 연결

- B와 C의 Service는 `register(ctx)`와 `start(ctx)`를 내보낸다. `register`에서 주입된 `ctx.growth` 또는 `ctx.world`의 필드에 함수를 등록하고, 담당 액션과 카탈로그 섹션을 등록한다. 서버는 폴더에 두 모듈이 준비된 뒤 세션을 연다.
- B가 제공하는 함수는 `getEffects`, `getWorkerScore`, `awardWorker`다. C는 `getPlotById`, `getPlotForUser`, `sendPublicWorld`, `getBalloonEffects`를 제공한다. C가 `ProfileReady`에서 가게를 배정한 뒤 가게가 있는 플레이어의 장사가 시작된다. `ProfileClosing` 콜백은 동기적으로 실행되며 가게 해제 및 약탈 정리에 사용한다.
- A의 `getLimits`가 내보내는 알바생 슬롯은 `worker_1`부터, 풍선 슬롯은 `balloon_1`부터 시작한다. C의 실제 모델에도 같은 이름을 사용한다. 레시피와 재료의 고정 ID는 `Economy/Catalog.luau`에 있다.
- `ctx.data.mutate` 콜백 안에서는 기다리거나 인터넷·DataStore를 호출하지 않는다. A가 관리하는 재고를 이동할 때 B는 `transferMaterials`를 호출하고 `applied` 이후에만 성공 이벤트를 발행한다. 이체 ID는 최대 48자이며 예를 들어 괄호 없는 GUID를 사용한다. `pending`의 재시도에는 처음 인자를 유지한다.
- 개인 `Snapshot`의 퀘스트 상태는 `progress`, `count`, `target`, `claimed`, `completed`, `resetAt`, `cycleId`, `lastClaimAt`만 UI에 노출한다. 표시 이름과 추가 설명은 성장 카탈로그에서 전달한다.
- `Ranking.Get`의 보드 ID는 `wealth`, `sales`, `franchises`, `produced`, `workers`, `raids`다. 계정명은 현재 재산을 포함한 다른 플레이어의 공개 순위에만 사용한다.
- 요청 ID는 최대 64자의 괄호 없는 GUID 등 영문 숫자·`_ . : -` 조합을 사용한다. 같은 의도의 네트워크 재시도에는 이전 ID를 유지한다. 모든 응답 이름과 고정 샘플은 [계약](../src/shared/Contract.luau)과 [입출력 예시](../tests/contract/examples.json)에 있다.

## 저장소와 구매 설정

`src/server/Economy/Deployment.luau`를 관리하는 담당자는 A다. 초기 저장 값과 가격은 테스트용이다. 시작 잔액은 100원, 밀가루·팥은 각 6개다. 1단계 가게에서는 팥 붕어빵을 3초에 하나 생산하고 일반 고객에게 한 개당 10원을 받는다. 가게당 순차 배치가 사용된다.

- `persistentPlaceIds`에 별도 개발 장소 ID를 등록하고 해당 개발 장소의 DataStore 접근을 준비하면 지속 저장을 테스트할 수 있다. 개발 장소의 `storePrefix`와 출시 환경 접두사는 분리한다. 초기 구성이 비어 있으면 메모리에서 실행된다.
- `gamePassIds`와 `developerProductIds`는 카탈로그의 키를 실제 상품 번호에 매핑한다. `paidProductPlaceIds`의 장소에만 상품이 노출된다. 게임 내 보호권은 플레이 획득 돈으로 구매한다. 유료 보호권 경로는 Roblox 정책과 팀의 재화 설계를 확정한 뒤 연결한다.
- `materialTransferPlaceIds`는 실제 저장소의 재료 이체를 승인한 개발 장소에만 설정한다. DataStore에서 잠금·이체·재접속을 검증하고, 장기 부하와 거래 기록 증가를 확인한 뒤 출시 환경을 구성한다. 실패 복구 중에는 같은 요청으로 상태를 재확인한다.

## 통합 확인

1. 두 명 이상으로 Studio 개발 장소를 실행한다. 다른 가게가 배정되고 한 사람이 가게에서 재료를 사도 다른 사람의 잔액·재고가 달라지지 않는지 확인한다.
2. A가 만든 테스트용 경제와 B·C의 실제 모듈을 연결한다. 상대 가게의 임시 레시피를 획득하고 선택한다. 유효시간 중에 생산한 뒤 만료 이후에는 새 배치가 정지하며, 기존 완제품은 계속 판매된다.
3. 지속 저장 개발 장소에서는 구매를 마친 뒤 퇴장하고 다시 들어온다. 잔액·재고가 복구되고 오프라인 시간 동안은 생산·판매가 진행되지 않아야 한다.
4. 약탈이 시작된 뒤 한 명의 퇴장·거리 이탈을 시험한다. 확정 단계의 재료 이체는 같은 ID로 복구돼야 한다. 희생자 재고 차감과 수령자 재고 증가가 각각 한 번뿐인지 확인한다.
5. 프랜차이즈 세 결과, 오래된 견적, 두 클라이언트의 동일 요청, 구매 영수증 재전달을 확인한다. 동일 테스트에 사용한 Git 커밋과 Studio 출력 결과를 PR에 적는다.

현재 A의 Luau 단위·통합 샘플에는 메모리 저장, 만료 레시피, 영수증 중복, 이체 중단 복구가 들어 있다. 실제 DataStore와 상품 ID를 사용하는 검증은 출시 전 개발 장소 테스트에서 수행한다.
