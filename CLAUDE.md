# pokit-watch

watchOS app that talks to a Pokit Meter / Pokit Pro multimeter over Bluetooth LE directly from
the Apple Watch. The owner has a Windows PC, an iPhone and an Apple Watch, and **no Mac**.

## Where things are

- `PokitKit/` – Swift package with the protocol (UUIDs, settings/reading/status encoding, range
  tables, value formatting). No Apple frameworks; unit-tested.
- `PokitWatch/` – the watch app. `Bluetooth/PokitCentral.swift` is the connection state machine
  (scan, connect, auto-reconnect, watchdog, background/foreground) and drives the three tools:
  multimeter, oscilloscope, data logger (`tool`; state in `ToolStates.swift`). `Views/` is SwiftUI.
- `PokitWatch/Recording/Recorder.swift` – the measurement log on the watch (see "Measurement
  log" below). Its data model, the series parser and the steadiness rules are in
  `PokitKit/Sources/PokitKit/Recording.swift`, unit-tested.
- `PokitWidgets/` – WidgetKit extension: complications for the watch face and the Smart Stack.
  They only launch the app, plain or in a given mode (`QuickStartLink` in PokitKit carries the
  mode to `RootView.onOpenURL`); no data is shared with the app (that would need an app group).
  Complications cannot be rendered in CI, so their layout is unverified until the owner looks.
- `PokitPhone/` – iOS app. It carries the watch app and shows the measurement log the watch
  sends (`PhoneStore` receives over WatchConnectivity; `SessionViews.swift`).
- `project.yml` – XcodeGen definition. The `.xcodeproj` and the `Info.plist` files are generated.
- `docs/PROTOCOL.md` – byte-level protocol reference with sources. Read it before touching the
  protocol or adding the oscilloscope / data logger.
- `docs/DEPLOYMENT.md` (German) – how the app gets onto the watch: TestFlight, or a free
  Apple ID for 7 days.

## Building and checking

Nothing Apple-specific can be built locally without a Mac. GitHub Actions is the compiler:

- `swift test --package-path PokitKit` runs the protocol tests wherever a Swift toolchain exists
  (Linux, macOS, Windows). In a Linux session without one, Docker does it (start `dockerd` if
  it is not running): `docker run --rm -v "$PWD/PokitKit":/pkg -w /pkg swift:6.4-noble swift test`.
  The same image catches syntax errors in the app sources before a CI round trip:
  `swiftc -frontend -parse PokitWatch/**/*.swift PokitWidgets/*.swift` (syntax only, no types).
- Every push runs `.github/workflows/build.yml`: PokitKit tests, simulator build, unsigned device
  archive, bundle checks, simulator screenshots, and the artifact `PokitWatch-unsigned-ipa`.
  A run takes about 10 minutes (15+ with screenshots). `gh` porcelain (`gh run watch`, `gh pr`)
  fails here because GraphQL is refused; use REST through `gh api`: runs
  `repos/DionHo/pokit-watch/actions/runs?branch=<b>&event=push&per_page=1`, jobs
  `…/runs/<id>/jobs`, logs `…/actions/jobs/<id>/logs`, start TestFlight with
  `-X POST …/actions/workflows/testflight.yml/dispatches -f ref=<b> -F 'inputs[upload]=true'`,
  PRs `-X POST …/pulls` and `-X PUT …/pulls/<n>/merge`. Wait for runs with a background shell
  loop (tool timeout up to an hour); `xcode-27` runners sometimes queue for half an hour.
  Artifacts cannot be downloaded from this environment.
- A commit message containing `[screenshots]` makes CI commit fresh screenshots to
  `docs/screenshots/` on that branch. Pull before the next push. Use it for UI changes only;
  the screenshots are the only way to see the UI without a device.
- The simulator has no Bluetooth. The app has a demo mode for it: launch arguments
  `-PokitDemo meter|pro|list`, `-meter.mode <raw value>`,
  `-PokitDemoScreen modes|ranges|device|log|record|saved`, `-PokitDemoTool scope|logger`.
  The iPhone app takes `-PhoneDemo list|detail`; CI screenshots it as `phone-*.png` on an
  iPhone of the newest iOS runtime.
- `.github/workflows/testflight.yml` is started by hand (pick the branch to ship) and needs the
  Apple Developer secrets, which are set in this repository. It archives unsigned, then signs
  with Apple's cloud-managed certificate during export and uploads; that works (first upload
  2026-11-27). A run takes about 3 minutes, plus Apple's processing before TestFlight offers
  the build. The build number is the UTC time of the run (`yymmddHHMM`), which tells which
  commit a build in TestFlight came from. The owner wants a run as soon as something new is
  ready to test (standing request since 2026-11-30): start one once CI is green for a change
  worth trying on the device, and say which build number it got. The run
  summary shows the SDKs that went into the archive and any warnings App Store Connect returned
  with the upload.
- Toolchain: every job that runs `xcodebuild` (build and TestFlight) runs on GitHub's separate
  Xcode 27 image, `runs-on: xcode-27` (macOS 27, arm64), and its first step selects the newest
  stable Xcode there (27.0, 27.1 and 27.2 are installed) and logs it. Reason: App Store Connect
  requires the iOS 27 SDK for uploads from April 2027 and warned on every upload built with
  the 26.5 SDK; the `macos-26` image only carries Xcode 26.0–26.6, so selecting a newer Xcode
  there does not help. The Linux test job stays on `ubuntu-latest`. The deployment targets
  (iOS 17, watchOS 10) did not change. The build workflow prints `DTSDKName` of all three
  bundles and warns if one is below 27. On that image every simulator exists once per runtime
  (watchOS 27.0 and 27.2), and a device of the older runtime can shut down right after booting;
  the screenshot step therefore picks watches from `simctl list -j`, newest runtime first, and
  checks that the device is booted, retrying the boot. When GitHub ships a newer Xcode image,
  move `runs-on` to it in both workflows. Verified 2026-11-29: Xcode 27.2 (27B52) selected,
  all three bundles built with the 27.2 SDKs, no new compiler warnings (the
  `appintentsmetadataprocessor` "Metadata extraction skipped" notice appeared with 26.6 too),
  screenshots from SE 3 40 mm and Series 12 46 mm on watchOS 27.2, and TestFlight build
  2611290615 uploaded without App Store Connect's SDK warning.
- GitHub actions in use: `checkout@v5`, `upload-artifact@v7`, `download-artifact@v8`, all on
  the Node.js 24 runtime (`runs.using` in their `action.yml`). `upload-artifact@v5` and
  `download-artifact@v5` declared Node.js 20, which the runners only run forced onto Node.js 24
  with a deprecation warning; moved on 2026-11-29. Newer majors can be checked with
  `git ls-remote --tags https://github.com/actions/<name>` and their `action.yml`.
- Swift: Xcode 27.2 ships Swift 6.4.2; the Linux test job and the local Docker commands use the
  `swift:6.4-noble` image to match (was 6.2 until 2026-11-29). The app stays in Swift 5 language
  mode.
- A commit message containing `[deprecations]` runs an extra job that builds once with the
  deployment targets raised to the SDK versions and lists every deprecation warning in the run
  summary. With the real targets (iOS 17, watchOS 10) the compiler hides APIs deprecated in
  later versions. Use it when the runner moves to a new Xcode.

Because a compile error costs a full CI round trip, keep changes small, stay with APIs that
exist on watchOS 10, and read the surrounding code before editing. Swift language mode is 5.

## State of things

- Verified: protocol tests (byte captures from real devices, via dokit), CI builds, UI in the
  simulator on 40 mm and 46 mm, signing and upload to TestFlight.
- On real hardware: the owner has a Pokit Meter and a Pokit Pro. Version 0.3.0 (connected
  only while on screen, complications incl. quick starts, oscilloscope, data logger,
  diagnostics) "works flawlessly" with both (2026-11-27). That is a general verdict, not a
  feature-by-feature check, so the protocol uncertainties below stand until something more
  specific comes back.
- Pokit Pro and its switch, as observed by the owner with 0.3.0: a mode picked in the wrong
  switch position is refused ("Mode not available"); once the switch is corrected the mode
  starts by itself after a few seconds (the watchdog repeats the command every 4 s), or when
  hold is used. Moving the switch during a measurement shows "Check the switch on the Pokit"
  and the measurement carries on when the switch is back. The owner is content with this.
- 0.3.1 was a mistake and is reverted: it added a retry button for a refused mode, a restart
  when Status reports another switch position, an idle command before the retry and a queue
  matching write answers to commands, all to fix a problem that turned out not to exist. On
  the owner's watch it showed only a black screen once a device was detected. The cause was
  never found (nothing in the diff runs differently on a normal connect, and the simulator
  showed the screens fine). If any of it is wanted again, start over in small steps and have
  each one tried on the watch. The 0.3.1 build is still listed in TestFlight.
- 0.3.2 (build 2611290615, uploaded 2026-11-29) is the code of 0.3.0 built with the 27 SDK,
  numbered to sort above 0.3.1 in TestFlight. Superseded by 0.4.0.
- `main` has everything up to and including 0.7.1 (PR #2: rename and docs, PR #3: 0.3.0,
  PR #4: the Xcode 27 toolchain, PR #5: Node.js 24 actions, Swift 6.4 on Linux, deprecation
  check, PR #6: the measurement log, boards, cutting sessions). New work goes on the work
  branch and reaches `main` when the
  owner asks for it. The owner may let a PR be merged without review; GitHub refuses an approval
  from this session because PRs are opened under the owner's account, and `main` needs none.
- Measurement log. Step 1 (watch) is 0.4.0, TestFlight build 2611301154: the owner tried it;
  dictation wrote "inputs G1 to G5" as "inputs G1 2G5", so the series parser also reads a "2"
  between two items with the same letters as "to". Step 2 (0.5.0, TestFlight build 2611301325;
  works on the owner's devices, sessions arrive on the iPhone): every
  change to a session is sent to the iPhone (`PhoneLink`: `transferUserInfo`, or a file above
  60 KB; outstanding transfers for the same session are cancelled first; sessions not yet
  delivered are kept in UserDefaults and sent again on the next start, and the watch's list
  says "On iPhone" / "Not on iPhone yet"). The iPhone app lists the sessions and shows each
  label as dictated with its values; it stores them in Application Support and replaces a
  session that arrives again. Agreed with the owner on 2026-11-30:
  - A microphone button in the meter screen's top-right corner (`.topBarTrailing`), always
    there, no separate log mode. A tap opens the system text input (dictation) through
    `TextFieldLink`; the owner first asked for tap-and-hold, but dictation cannot be started
    that way and hold-to-talk audio could not be read on the watch (no speech recognition on
    watchOS), so the owner chose the tap.
  - After a label, steady readings are saved automatically (`StableReadingDetector`: about
    1 s within a small band; the next save needs the reading to move away first, e.g. probes
    lifted). Readings that look like lifted probes (≈0 V/A/F, overload) are never saved
    automatically. Manual save: Pokit Pro button (instead of hold while a label is active)
    and a long press on the value.
  - The dictated text is kept unchanged. A series in it ("G1 to G5", "bis", number words)
    gives provisional names in order and the expected count; after the last one the watch
    asks for the next label (sheet with dictation, keep measuring, stop). The owner may take
    several readings per label; the real naming and cleanup happen on the iPhone.
  - Saving stops when the app leaves the screen (background, not wrist-down). A label after
    more than 30 minutes without activity starts a new session. Sessions are named, cleaned
    up or deleted on the iPhone, not on the watch.
  - Step 3 (0.6.0, TestFlight build 2611301409; renaming tried by the owner with 0.7.0, CSV
    export not reported yet; built while the owner tested 0.5.0, at their request): editing
    on the
    iPhone. `ReceivedLog` keeps `SessionEdits` per session apart from the received data
    (title, names by value ID, removed value IDs) plus tombstones for deleted sessions, so a
    resend from the watch replaces the session without losing edits or reviving deletions.
    Names given on the iPhone are shown in the primary colour, the watch's guesses in grey.
    "Name values" on a label takes a series ("G1 – G5", parsed by `SeriesLabel`) for the
    remaining values in order, or one name for all. Removed values are only hidden; there is
    no UI to restore them yet. CSV export (`CSVExport`) per session or for all: semicolon and
    decimal comma when the iPhone's decimal separator is a comma (German Excel), else comma
    and point; UTF-8 with BOM; English column names; the file is written only when shared
    (`CSVFile`, a `Transferable`).
- Dictation language: apps cannot choose it (`TextFieldLink` has no language option). The
  owner switches it in the watch's dictation screen; watchOS remembers it per app (found
  2026-11-30). Observed transcriptions so far: "inputs G1 2G5" and "From G1 2G3" (English),
  "Eingänge, G.1 bis G3" (German; 0.6.1, TestFlight build 2611301609, reads the dot as
  nothing). Both sessions arrived on the iPhone, so the transfer works. Second batch from the
  owner (all in `testOwnersGermanExamples`): "G5 bis sieben", "Aus 3-11", "Ausgänge 3-11",
  "Eingänge G. Elf bis G.6", "Ausgänge G.7 bis G8", and "Ausgang G. 13, G elf G zwölf und G
  23-24", which needed lists. 0.6.2 (TestFlight build 2611301658) rebuilt `SeriesLabel` as a
  tokenizer: ranges, lists
  (comma, und/and; a bare number keeps the letters before it; points without a comma only
  when both carry letters), one or two letters joined to the number ("G 23" → G23), three
  letters keep their space ("Pin 3"); `compactText` writes names back as short as the parser
  reads them. Confirm/discard on the watch, without an extra tap per label: the label line
  shows the next point ("→ G11 · 1/5"); tapping it shows "Series: …" and offers "Without
  series" (`MeasurementLog.dropSeries`). The owner may still ask for an explicit confirmation
  screen after each dictation. 0.6.3: board names with digits ("M5StickS3", "ESP32") are not
  points; points without a comma only join when they share their letters.
- Boards (0.7.0, TestFlight build 2611301804; the owner tried it and renamed titles on the
  iPhone successfully; owner's choices on
  2026-11-30; 0.6.3 was never uploaded, its run was cancelled in favour of 0.7.0): the first
  label of a session names the board
  (`RecordedLabel.isBoard`, set in `MeasurementLog.addLabel`), unless it names a series itself
  (then the session has none; guards against a forgotten board). It applies to that session
  only and goes in front of every value name ("M5StickS3 G1") on the watch's list, the
  iPhone and in the CSV Name column; it is stored once and prefixed when shown
  (`RecordedSession.name(_:onBoard:)`, `ReceivedLog.displayName`), so a correction on the
  iPhone (`SessionEdits.board`, empty = no board) renames every value. The iPhone uses the
  board as the session title when none was given. The owner did not want a separate CSV
  column or a keyword ("Board …") to mark it.
- Cutting sessions on the iPhone (0.7.1, TestFlight build 2612012109, not yet tried on a
  device; after the owner's continuity check at a USB port and
  a battery check landed in one session, the first label taken for the board): a scissors
  menu on each label (not the first of its session) starts a new session there; the session
  menu joins a cut-off part back and names the board of any session. `ReceivedLog` keeps the
  received sessions as sent and shows *parts* (`sessions` is computed): part ID = received
  session ID for the first part, the starting label's ID for later ones. Titles, boards and
  deletions are per part; value names and removals stay keyed by the received session, so
  they survive cutting and joining. Cuts are label IDs in `splits`; what the watch adds later
  goes to the last part. A board label whose board was emptied shows as an ordinary label.
- Open, offered to the owner or noticed, not built: a wrist-down timeout that disconnects
  independently of watchOS's "Return to Clock" setting; quick-start complications for more
  modes; an explicit confirmation screen after each dictation (instead of the label line and
  "Without series"); hiding the empty "No values" row under a board heading on the iPhone; a
  way to restore values removed on the iPhone. Not yet reported from a device: the "next
  point" label line, CSV export, cutting/joining sessions (0.7.1), oscilloscope and logger in
  detail.
- Oscilloscope and data logger are implemented from the documentation and dokit's byte vectors
  only; whether a real device behaves as assumed (order of Metadata and samples, the Pro's
  sample counts, what a multimeter command does to a running log) is unverified until the
  owner has tried them. The app never writes a multimeter or oscilloscope command while the
  logger reports that it is recording, and after connecting it waits for the logger's state
  before the first command; keep it that way.
- The link to the meter exists only while the app is on screen (`setAppActive` in
  `PokitCentral`, driven by `scenePhase`): going to the background writes idle and
  disconnects, becoming active reconnects. The owner asked for this to spare the meter's
  battery; do not reintroduce background connections or pending connects.
- There is no way to read logs from the watch without Xcode. To debug behaviour on the device,
  ask the owner for a screenshot of *Diagnostics* (device page, bottom): a rolling record of
  link events, commands sent (hex) and metadata received (`DiagnosticsLog`, filled from
  `PokitCentral`). Add entries there for whatever a new feature needs rather than guessing.

## Conventions

- Code, comments, README and commit messages are in English; `docs/DEPLOYMENT.md` is in
  German. Talk to the owner in the language of their last message (they switch between
  German and English). UI strings are English in code, with German in
  `Localizable.xcstrings` (keep both catalogs in step when adding strings; mode titles from
  `MultimeterMode.title` are localisation keys too).
- Comments explain why, not what.
- Never commit signing material (`.p8`, `.p12`, profiles) or Apple ID details.
- A new target needs its bundle ID registered in the developer portal before the TestFlight
  workflow can sign it; tell the owner and add it to step 2 of `docs/DEPLOYMENT.md`.
- Unofficial project: no Pokit branding or assets. The app is called **Wristmeter** (App Store
  Connect record, home-screen name on phone and watch). "Pokit" is a registered trademark of
  Pokit Innovations: use it only to refer to the meters ("works with Pokit Meter"), never as
  or in the app's own name. Repo, target, folder and bundle-ID names are internal and stay.
