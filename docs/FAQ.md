# FAQ

[한국어](FAQ.ko.md)

## Does Astra measure exact power usage?

No. Astra reports an estimate. macOS does not provide a public API for exact whole-device wattage on every Mac.

## Where is data stored?

Local data is stored under:

```zsh
~/Library/Application Support/Astra/
```

## Does Astra upload data?

No. Astra is designed as a local menu bar app.

## How long is sample data kept?

The current storage contract is built around a 30-day retention window.

## Why does the value differ from an external power meter?

Astra estimates system power from local signals. External meters measure power at a different point in the electrical path and can include adapter and charging behavior.
