# Shorthand

A dictation-only iPhone keyboard. One strip about 50 pt tall, so nearly all of
the screen stays with the app you're writing in. Speech becomes text on the phone.

Status: proving that recording inside the keyboard works. See [DECISIONS.md](DECISIONS.md).

## Build

Needs Xcode 27.1 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

    xcodegen generate
    open Shorthand.xcodeproj

Run `xcodegen generate` again after changing `project.yml`. The speech model
doesn't run in the simulator, so test dictation on an iPhone.

`scripts/pull-diagnostics.sh <device>` prints a Debug build's timings and errors
from a connected iPhone. They never include dictated text.
