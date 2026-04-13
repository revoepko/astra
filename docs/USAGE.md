# Usage

[한국어](USAGE.ko.md)

Astra runs in the macOS menu bar.

## Menu Bar

Click the Astra menu bar item to open the popover.

The popover can show:

- current power estimate
- today energy usage
- this week energy usage
- this month energy usage
- recent sleep information

## Local Data

Astra stores local data under:

```zsh
~/Library/Application Support/Astra/
```

Current store files:

- `samples.astra`
- `sleep-events.json`
- `observed-power-intervals.json`

The sample store keeps recent data and is designed around a 30-day retention window.

## Accuracy

Power values are estimates. The current implementation uses the SMC `PSTR` signal where available.
