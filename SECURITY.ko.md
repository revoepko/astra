# 보안 정책

[English](SECURITY.md)

## 취약점 신고

보안 이슈는 public GitHub Issues로 신고하지 마세요.

가능하다면 이 저장소의 GitHub private vulnerability reporting을 사용해 주세요. 신고에는 아래 내용을 포함해 주세요.

- 영향을 받는 버전 또는 commit
- macOS 버전
- 재현 절차
- 예상 영향
- 관련 로그 또는 스크린샷

검토가 끝나기 전까지 exploit 세부 정보를 공개적으로 공유하지 말아주세요.

## 지원 버전

보안 수정은 최신 public release만 대상으로 합니다.

## 프로젝트 경계

Astra는 로컬 macOS 메뉴바 앱입니다. 원격 telemetry, 사용자 계정, network-backed analytics를 의도적으로 수집하지 않습니다.

현재 빌드는 로컬 전력 추정치를 읽기 위해 macOS SMC/IOKit 인터페이스를 사용합니다. 이 접근 경로는 Astra의 현재 범위에서 App Sandbox와 양립하지 않으므로 릴리즈 빌드는 의도적으로 sandbox를 사용하지 않습니다. 보완 경계는 Developer ID 서명, hardened runtime, notarization, stapled DMG 배포, 로컬 전용 데이터 저장입니다.

이 public repository에는 검토 가능한 앱 소스와 사용자 문서만 둡니다. 빌드, 테스트, 서명, notarization, 릴리즈 설정은 이 저장소 밖에서 관리합니다. 보안 수정은 서명 및 notarization을 마친 DMG 릴리즈로 배포합니다.
