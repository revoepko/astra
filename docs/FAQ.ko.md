# FAQ

[English](FAQ.md)

## Astra는 정확한 전력 사용량을 측정하나요?

아니요. Astra는 추정치를 표시합니다. macOS는 모든 Mac에서 정확한 whole-device wattage를 읽을 수 있는 공개 API를 제공하지 않습니다.

## 데이터는 어디에 저장되나요?

로컬 데이터는 아래 경로에 저장됩니다.

```zsh
~/Library/Application Support/Astra/
```

## Astra가 데이터를 업로드하나요?

아니요. Astra는 로컬 메뉴바 앱으로 설계되어 있습니다.

## 샘플 데이터는 얼마나 오래 보관되나요?

현재 저장소 계약은 30일 retention window를 기준으로 합니다.

## 외부 전력계와 값이 다른 이유는 무엇인가요?

Astra는 로컬 신호를 기반으로 시스템 전력을 추정합니다. 외부 전력계는 전기 경로의 다른 지점을 측정하며, 어댑터와 충전 동작까지 포함할 수 있습니다.
