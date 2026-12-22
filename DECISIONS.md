# Decisions

Agreed with the owner on 2026-12-21. In-keyboard recording worked on the owner's Duo that day.

## Product

| Topic | Decision |
|---|---|
| Name | "Shorthand" on the phone, "Shorthand: Voice Keyboard" on the App Store (reserved) |
| IDs | App `com.bvj303.shorthand`, keyboard `com.bvj303.shorthand.keyboard`, App Group `group.com.bvj303.shorthand`, team `89R449GG5Z` |
| Audience | The owner, through internal TestFlight. App Store eventually |
| Platform | iOS 27+, iPhone only, optimized for iPhone Duo |
| Recording | Inside the keyboard. Build the jump-to-app method only if this proves unreliable |
| Engine | Switchable: Apple Speech (default), Apple Dictation, Fluid Speech Mini, Cohere Nano. Apple types live. Fluid or Cohere then corrects the text on stop. Agreed on 2026-12-21, in place of Parakeet |
| Strip | About 50 pt tall: large mic with a level display, return, delete, globe. The mic's color and level show the state, so words appear only for problems. No letters or punctuation keys |
| Layout | Mic, return, delete and globe grouped on the right, with a setting to flip them left. Swiping the empty space moves them too, except while dictating. Messages appear beside them. Changed on 2026-12-21: the globe had been alone at the far end, next to a constant hint. Never put a control in the center: that is the fold on an open Duo in landscape |
| Interaction | Tap to start, tap to stop. Words appear in the app's text box as they're heard, and settle on stop. Changed on 2026-12-21 from inserting on stop, after the owner used build 1 |
| Cleanup | Punctuation, capitals, drop "um" and "uh". Never reword. Can be turned off |
| Custom words | Second build, edited in the app |
| Limits | Stop after 3 minutes. Never save audio. No audio or text leaves the phone. The app downloads models only when asked, and the keyboard never uses the network |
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
- **Seen on the owner's Duo** (iOS 27.4): the first four dictations all recorded
  on the first attempt. First audio came 0.8 to 1.0 s after the first tap in a
  session and 0.2 to 0.4 s after later ones. That proves the method. It is too
  few to call it reliable.
- Apple doesn't document this and could close it.

## Speech

- Extension memory limit: about 177 MB, reported on an iPhone 16.
- **Seen on the owner's Duo**: the limit is 177 MB, and the keyboard used 14 MB
  with the page and `SpeechTranscriber` loaded. Final text came about 0.05 s after stop.
- Reported in an extension: `SpeechTranscriber` peaked under 20 MB and returned
  final text about 0.15 s after stop (zh-CN test, [InkFlow #355](https://github.com/nervouna/InkFlow/issues/355)).
- `SpeechAnalyzer` does not convert audio: resample to `bestAvailableAudioFormat`.
- `DictationTranscriber` documents custom words through
  `AnalysisContext.contextualStrings`. Support in `SpeechTranscriber` is unconfirmed.
- One developer's 11-clip test: Parakeet TDT v2 2.6% word errors, Apple
  `SpeechTranscriber` 6.0%, mostly on technical terms. Parakeet is about 550 MB
  with its word spotter.

## Downloaded models

Compared on the owner's Mac on 2026-12-21, on 718 clips. Word errors in percent:

| Engine | Read audiobooks | With a second voice | Everyday sentences | Technical sentences |
|---|---|---|---|---|
| Apple Speech | 5.1 | 18.9 | 1.0 | 10.4 |
| Apple Dictation | 14.6 | 41.8 | 0.3 | 12.4 |
| Fluid Speech Mini | 4.0 | 5.7 | 0.3 | 4.8 |
| Cohere Nano | 3.5 | 7.1 | 0.0 | 3.5 |
| Kirinki-110M (dropped) | 5.6 | 18.0 | 0.5 | 7.3 |

The last two columns are computer voices, not people. Fluid and Cohere were too
close to separate.

- Neither model works live, so they run once over the whole dictation on stop.
  If the model isn't loaded or fails, Apple's text stands.
- The app downloads to the App Group from one pinned revision and checks every
  file's SHA-256 (`App/SpeechModels.json`) before the keyboard can see it.
- FluidAudio logs transcripts by default. `LocalRecognizer` turns its log off.
- **Seen on the owner's Duo** (iOS 27.4, Debug build, 2026-12-21), playing recordings
  through the keyboard:

  | | Fluid | Cohere |
  |---|---|---|
  | Correct 10 s | 0.1 s | 0.3 s |
  | Correct 35 s | 0.2 s | 0.7 s |
  | Correct 3 min | 0.6 s | 2.9 s |
  | Peak memory, 3 min, of 177 MB | 112 MB | 67 MB |
  | First load | 9 to 13 s, peak 73 MB | 14 s, peak 119 MB |
  | Later loads | 0.1 s | 0.1 s |

  After a reinstall, one Fluid load took 211 s, probably because the phone slept
  partway. Until a model loads, Apple's text stands.
- The Duo's screen dimmed during 3-minute clips with nobody touching it, and two
  earlier long clips were dropped after the keyboard left the screen. Auto-Lock is
  a possible cause, not a proven one.
- Not yet measured on the Duo: accuracy on the owner's own voice.

## Typing live

Words go in as marked text, which apps display in place and each update replaces.
Seen in the simulator with a scripted dictation (`scriptedDictation` default):

- `unmarkText` alone leaves the underline on screen. Clear the marked text, then
  insert the settled text.
- Folding replaces the keyboard's view, and the app keeps the old view's marked
  text. The new view must unmark it before typing, or it gets replaced.
- Words typed before a fold can't be corrected after it.
- Tapping elsewhere in the text box while dictating lost and repeated nothing.

Not yet tried in other apps or web pages, which can handle marked text differently.

## iPhone Duo

Developer reports, none from a real Duo:

- Extensions get no fold or hinge signal, only size and size class.
- Outer display 466×678 pt. Inner 669×951 pt, regular × regular, phone idiom.
- Accounts conflict on whether the system globe and mic buttons crowd
  third-party keyboards, and on whether `needsInputModeSwitchKey` is reliable.

On the owner's Duo, closed: 466 pt wide, compact × regular, as reported. Open in
landscape: 801 pt wide, regular × regular. `needsInputModeSwitchKey` is true in
both, so the strip shows its own globe. Open, iOS draws no globe or mic over it.

In the iPhone Duo simulator on iOS 27.1, `needsInputModeSwitchKey` is false and
iOS draws its own globe and mic:

- Closed, they land on the ends of a 50 pt strip, and the safe area doesn't
  report them. iOS sometimes narrows the keyboard to 346 pt to clear them. When it
  doesn't, the strip moves in 54 pt at each end.
- Open, they sit below the strip in portrait and beside it in landscape, where
  iOS insets the keyboard to 801 pt. No extra room is needed.
- `SpeechTranscriber` is unavailable there, so test speech on a phone.

Build with the 27.1 SDK or later. With 27.0 the app is letterboxed when closed.

## Before the App Store

Guideline 4.4.1 requires keyboards to work without Full Access and not to launch
other apps besides Settings. Recording here needs Full Access, so this is unsolved.

## Building and publishing

- Follow [vj_test_kitchen_ios](https://github.com/bvj303/vj_test_kitchen_ios):
  XcodeGen with an uncommitted `.xcodeproj`, `scripts/deploy-testflight.sh`, and
  its App Store Connect API key variables (`ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_PATH`).
- The app and keyboard must have the same build number.
- The App Store Connect key from that repo works here. It stays outside the
  repo, and the gitignored `.env` points to it.
- The App Store Connect app entry exists. Builds 1 and 2 (0.1) were uploaded on 2026-12-21.
