<p align="center">
  <img src="readme_images/astra-social-preview.png" width="879" alt="Astra">
</p>

# Astra

Astra는 macOS 메뉴바에서 시스템 전력 사용량 추정치를 확인하는 가벼운 앱입니다.

[English](README.md)

작고 로컬 중심인 사용 흐름에 집중합니다.

- 현재 전력 추정치
- 오늘, 이번주, 이번달 에너지 사용량
- sleep, wake, dark wake interval 기록
- 5초 간격 샘플 수집
- 최근 30일 로컬 샘플 보관
- 현재 macOS 열 상태와 최근 상태 변경 3건.

## 정확도

macOS는 모든 Mac에서 정확한 whole-device wattage를 읽을 수 있는 공개 API를 제공하지 않습니다. Astra는 현재 SMC `PSTR` 신호를 실용적인 추정값으로 사용하며, 표시값을 근사치로 다룹니다.

## 요구 사항

- macOS 14.0+

## 설치

서명과 노타리제이션을 마친 DMG 빌드는 GitHub Releases를 통해 배포합니다. GitHub가 자동 생성하는 source archive는 앱 배포 패키지가 아닙니다.

자세한 내용은 [docs/INSTALLATION.ko.md](docs/INSTALLATION.ko.md)를 참고하세요.

## 사용법

Astra는 메뉴바 앱으로 실행됩니다. 메뉴바 항목을 클릭하면 팝오버가 열리고 현재 전력, 오늘, 이번주, 이번달 사용량을 전환할 수 있습니다.

로컬 데이터는 아래 경로에 저장됩니다.

```zsh
~/Library/Application Support/Astra/
```

현재 동작은 [docs/USAGE.ko.md](docs/USAGE.ko.md)를 참고하세요.

## 소스 코드

앱 소스는 검토용으로 공개합니다. 이 저장소는 전체 개발 workspace가 아니며, 직접 빌드하는 용도로 제공하지 않습니다.

빌드, 테스트, 서명, notarization, 릴리즈 설정은 이 public repository 밖에서 관리합니다. 설치에는 GitHub Releases의 서명 및 notarization 완료 DMG를 사용하세요.

## 문서

- [설치](docs/INSTALLATION.ko.md)
- [사용법](docs/USAGE.ko.md)
- [제거](docs/UNINSTALLATION.ko.md)
- [FAQ](docs/FAQ.ko.md)

## 지원

Astra는 단독 maintainer 프로젝트로 개발되며, 있는 그대로 제공됩니다. 버그 리포트는 GitHub Issues로 열 수 있습니다.

현재 pull request와 외부 contribution은 받지 않습니다.

## 보안

보안 이슈는 public GitHub Issues로 신고하지 마세요. [SECURITY.ko.md](SECURITY.ko.md)를 참고하세요.

## 라이선스

Astra는 [Apache License 2.0](LICENSE)로 배포됩니다.
