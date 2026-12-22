# Shorthand

A dictation-only iPhone keyboard. One strip about 50 pt tall, so nearly all of
the screen stays with the app you're writing in. Speech becomes text on the phone.

Status: first version, in testing. See [DECISIONS.md](DECISIONS.md).

## Build

Needs Xcode 27.1 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

    xcodegen generate
    open Shorthand.xcodeproj

Run `xcodegen generate` again after changing `project.yml`. The speech model
doesn't run in the simulator, so test dictation on an iPhone.

`scripts/test.sh` runs the unit tests on the iPhone Duo simulator.

`scripts/pull-diagnostics.sh <device>` prints a Debug build's timings and errors
from a connected iPhone. They never include dictated text.

Fluid Speech Mini and Cohere Nano aren't bundled. The app downloads them when
asked, from the pinned files in `App/SpeechModels.json`.

To time an engine on a phone, put `sample-*.wav` files in the App Group's
`Library/Caches`, launch a Debug build with
`-useEngine cohere -focusTestBox -playSamples`, and leave the phone alone. The
keyboard types the samples once.

## Release

`scripts/deploy-testflight.sh` archives and uploads to TestFlight. The top of the
script lists the App Store Connect settings it needs.
