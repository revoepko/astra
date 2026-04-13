# 설치

[English](INSTALLATION.md)

## GitHub Release

서명과 노타리제이션을 마친 빌드는 GitHub Releases에서 DMG 파일로 배포합니다. GitHub가 자동 생성하는 source archive는 앱 배포 패키지가 아닙니다.

최신 릴리즈에서 아래 두 파일을 내려받습니다.

- `Astra.dmg`
- `Astra.dmg.sha256`

checksum을 확인합니다.

```zsh
shasum -a 256 -c Astra.dmg.sha256
```

앱을 설치합니다.

1. `Astra.dmg`를 엽니다.
2. **`Astra.app`을 `Applications`로 드래그합니다.**
3. DMG를 eject합니다.
4. `/Applications`에서 `Astra.app`을 엽니다.
5. notarization을 마친 앱에 대한 macOS 검증을 허용합니다.
