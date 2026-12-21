# Decisions

Agreed with the owner on 2026-12-21. The recording proof is written but hasn't run on a phone yet.

## Product

| Topic | Decision |
|---|---|
| Name | "Shorthand" on the phone, "Shorthand: Voice Keyboard" on the App Store (availability unconfirmed) |
| IDs | App `com.bvj303.shorthand`, keyboard `com.bvj303.shorthand.keyboard`, App Group `group.com.bvj303.shorthand`, team `89R449GG5Z` |
| Audience | The owner, through internal TestFlight. App Store eventually |
| Platform | iOS 27+, iPhone only, optimized for iPhone Duo |
| Recording | Inside the keyboard. Build the jump-to-app method only if this proves unreliable |
| Engine | Apple's first, behind a switchable interface. Parakeet is the likely second |
| Strip | About 50 pt tall: live preview, delete, return, large mic with a level display. No letters or punctuation keys |
| Layout | Mic, delete and return grouped on the right, with a setting to flip them left. Preview fills the rest. Never put a control in the center: that is the fold on an open Duo in landscape |
| Interaction | Tap to start, tap to stop. Latest words preview on one line; text goes into the app on stop |
| Cleanup | Punctuation, capitals, drop "um" and "uh". Never reword. Can be turned off |
| Custom words | Second build, edited in the app |
| Limits | Stop after 3 minutes. Never save audio. Nothing leaves the phone |
| Main app | Setup, settings and a test box only |
| Releases | TestFlight uploads only when something is worth testing, with short notes on what to try. Tests run on every change |

The first build should prove that in-keyboard recording works on the owner's Duo.

## Recording inside the keyboard

iOS refuses microphone access to keyboard extensions. The workaround is a tiny,
nearly transparent `WKWebView` in the keyboard that calls `getUserMedia`;
WebKit records under the containing app's microphone permission and posts PCM
back to Swift.

- Needs Full Access, mic permission granted once in the app, and
  `NSMicrophoneUsageDescription` in both Info.plists. Reported to fail in Lockdown Mode.
- Reference: [tgrozier25/parakeet-keyboard](https://github.com/tgrozier25/parakeet-keyboard)
  (MIT; keep its notice if code is reused). Its `WebMicCapture` covers the
  failures worth copying fixes for: pre-warming, health check, one retry with a
  fresh web view, rebuild when the view controller changes, stale-session
  messages, all-zero audio after Bluetooth changes.
- Reported latency is about 0.4 to 0.7 s from tap to mic. Start on touch-down.
- Apple doesn't document this and could close it.

## Speech

- Extension memory limit: about 177 MB, reported on an iPhone 16.
- Reported in an extension: `SpeechTranscriber` peaked under 20 MB and returned
  final text about 0.15 s after stop (zh-CN test, [InkFlow #355](https://github.com/nervouna/InkFlow/issues/355)).
- `SpeechAnalyzer` does not convert audio: resample to `bestAvailableAudioFormat`.
- `DictationTranscriber` documents custom words through
  `AnalysisContext.contextualStrings`. Support in `SpeechTranscriber` is unconfirmed.
- One developer's 11-clip test: Parakeet TDT v2 2.6% word errors, Apple
  `SpeechTranscriber` 6.0%, mostly on technical terms. Parakeet is about 550 MB
  with its word spotter.

## iPhone Duo

Developer reports, none from a real Duo:

- Extensions get no fold or hinge signal, only size and size class.
- Outer display 466×678 pt. Inner 669×951 pt, regular × regular, phone idiom.
- Accounts conflict on whether the system globe and mic buttons crowd
  third-party keyboards, and on whether `needsInputModeSwitchKey` is reliable.

Seen in the iPhone Duo simulator, closed, iOS 27.1, built with the 27.0 SDK.
Not yet checked on the phone or open:

- iOS draws its own globe and mic over the keyboard's bottom left and right
  corners, on top of our controls. The safe area doesn't include them.
- `needsInputModeSwitchKey` is false there, which matches the system globe.
- The keyboard can use about 110 pt and still clear them, but a 50 pt strip with
  controls on the right has to avoid the system mic.
- The app is letterboxed, with a black band on the right, while Settings fills
  the screen. The older SDK is the likely cause.
- `SpeechTranscriber` is unavailable in the simulator, so speech needs the phone.
- With Full Access, the hidden recording page loads in the keyboard at 25 MB.
  Recording wasn't tried there.

## Before the App Store

Guideline 4.4.1 requires keyboards to work without Full Access and not to launch
other apps besides Settings. Recording here needs Full Access, so this is unsolved.

## Building and publishing

- Follow [vj_test_kitchen_ios](https://github.com/bvj303/vj_test_kitchen_ios):
  XcodeGen with an uncommitted `.xcodeproj`, `scripts/deploy-testflight.sh`, and
  its App Store Connect API key variables (`ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_PATH`).
- The app and keyboard must have the same build number.
- The owner creates the App Store Connect app entry once, after the bundle ID is registered.
