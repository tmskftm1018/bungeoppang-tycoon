# 붕어빵 타이쿤

## V4 통합본

[50인 Roblox Studio 파일](places/BungeoppangTycoon_V4_50Players.rbxlx)을 내려받아 Studio에서 열고 **F5**를 누르면 플레이할 수 있다. 로컬 테스트는 메모리 저장을 사용한다.

- [50인 월드 배치와 서버 검증](docs/server-50.md)
- [V4 기획서 대비 변경과 테스트](docs/v4-coverage.md)

Roblox 3인 개발 프로젝트. 공용 계약 v2를 바탕으로 장사·경제, 성장·약탈, 월드·UI를 통합했다.

## Studio에서 장사 테스트

배포한 A 개발용 `.rbxlx` 파일을 Roblox Studio로 열고 **F5**를 누른다. 가게가 배정되면 시작 재료로 자동 생산한다. 첫 손님이 붕어빵을 사면 돈이 늘어난다. 밀가루와 팥 구매 버튼으로 재료를 보충할 수 있고, 팥 레시피 강화와 가게 확장에는 화면에 표시된 잔액이 필요하다.

개발용 장소는 앱 안의 임시 가게·HUD와 메모리 저장소를 사용한다. 테스트를 멈추고 다시 시작하면 시작 상태로 돌아온다. 외형은 C가 연결할 실제 월드와 UI로 교체한다.

## 팀에 공유할 파일

- [공용 통합 문서](docs/integration.md)
- [공용 Luau 타입과 요청 레지스트리](src/shared/Contract.luau)
- [서버·UI 데이터 예시](tests/contract/examples.json)

## 로컬 테스트

공식 Luau CLI와 Python 3.10 이상이 있으면 저장소 루트에서 아래 명령을 실행한다.

```powershell
luau tests/A/run.luau
python tests/A/build_studio_place.py ../붕어빵_타이쿤_A_Studio_테스트.rbxlx
```

Luau 테스트는 메모리 저장소와 실패를 주입한 저장소에서 실행한다. 별도 Roblox 개발용 장소에서의 실제 DataStore, Robux 구매 및 팀 코드 통합에는 [테스트 절차](docs/integration.md)를 사용한다.
