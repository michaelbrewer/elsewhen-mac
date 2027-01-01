# Contributing to Elsewhen for macOS

Pull requests and bug reports are welcome!

## Development
Requires **macOS 14+** and Xcode / Swift 5.10+.

```bash
swift test
./scripts/build-app.sh
open Elsewhen.app
```

## Guidelines
- Keep the package at **zero third-party Swift dependencies** and minimal optional permissions (one-shot macOS Location Services coarsened to ~1 km and matched offline against `WorldDataset`, isolated from `#if DEBUG` `--snapshot` and unit tests).
- Put new calculation, parsing, or state-mutation logic in `Sources/ElsewhenCore/` with unit tests in `Tests/ElsewhenCoreTests/`.
- For UI changes, include before/after screenshots (you can capture them with `swift build && .build/debug/Elsewhen --snapshot /tmp/elsewhen-shots`).
- Before opening a PR, run `swift test` and `UNIVERSAL=1 ./scripts/build-app.sh`.
