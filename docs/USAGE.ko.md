# 사용법

[English](USAGE.md)

Astra는 macOS 메뉴바에서 실행됩니다.

## 메뉴바

Astra 메뉴바 항목을 클릭하면 팝오버가 열립니다.

팝오버에서 볼 수 있는 항목:

- 현재 전력 추정치
- 오늘 에너지 사용량
- 이번주 에너지 사용량
- 이번달 에너지 사용량
- 최근 sleep 정보

## 로컬 데이터

Astra는 로컬 데이터를 아래 경로에 저장합니다.

```zsh
~/Library/Application Support/Astra/
```

현재 저장 파일:

- `samples.astra`
- `sleep-events.json`
- `observed-power-intervals.json`

샘플 저장소는 최근 데이터 중심으로 동작하며, 30일 retention window를 기준으로 설계되어 있습니다.

## 정확도

전력값은 추정치입니다. 현재 구현은 사용 가능한 경우 SMC `PSTR` 신호를 사용합니다.
