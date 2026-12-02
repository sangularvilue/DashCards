# DashCards for iPhone, iPad and Mac

One SwiftUI app (`DashCards/`) for iOS/iPadOS 17+ and macOS 14+, plus a Swift package (`Packages/DashCardsCore/`) with the card reader, data model and statistics. Confirmed decisions and the data model are in [`docs/v1-spec.md`](../docs/v1-spec.md). How it looks: [`docs/design-bible.md`](../docs/design-bible.md), with the tokens and shared components in `DashCards/Design/Theme.swift`.

## Build and run

```bash
brew install xcodegen      # once
cd apple && xcodegen       # makes DashCards.xcodeproj from project.yml
open DashCards.xcodeproj
```

Pick an iPhone, iPad or "My Mac" and run. Signing uses team 7722S99HXA; the bundle ID is `xyz.grannis.dashcards`.

- **Tests:** `cd apple/Packages/DashCardsCore && swift test` checks the reader against saved test frames (made with the original reader, which now lives in git history), plus the data model, sync, teams, cards, backups and import. Run `swift test -c release` for realistic speed.
- **App Store build:** archive with `xcodebuild -project DashCards.xcodeproj -scheme DashCards -destination 'generic/platform=iOS' -configuration Release -archivePath build/DashCards-iOS.xcarchive -allowProvisioningUpdates archive`, then export with `xcodebuild -exportArchive -archivePath build/DashCards-iOS.xcarchive -exportOptionsPlist ExportOptions.plist -exportPath build/export-ios -allowProvisioningUpdates`. Set `destination` in `ExportOptions.plist` to `upload` to send it straight to TestFlight once the app exists in App Store Connect.
- **Demo data:** launch with `-seedSample YES -libraryFile demo-library.json` to try the app with sample courses without touching real data.

## What v1 does

- **Courses, classes, students:**
  - Create a course with its first class by pasting names. Add more classes (periods).
  - Add existing students to another class, with "same person?" suggestions; nothing merges automatically.
  - Edit names, card numbers and scoreboard nicknames.
  - Merge any two students, with undo.
- **Questions:** question sets per course. Add questions one at a time, paste them as text, or import JSON (there's a prompt to get it from an AI chatbot).
- **Run a session:**
  - The camera reads cards on the device.
  - Two camera modes: **hold and sweep** (three agreeing frames) or **on a stand** (half a second steady).
  - Teacher screen with who has answered, results, revealing the answer, typing answers by hand, game mode with speed bonus.
  - Keyboard and presentation clickers work: → / Space / Page Down for the next step.
- **Projector:**
  - On iPhone/iPad, an HDMI adapter or AirPlay screen mirroring shows the class view as a separate screen.
  - On a Mac it's a separate window to drag to the projector.
- **History:** per student, per question (with flags for confusing questions or a likely wrong answer key), per topic, and CSV export.
- **Cards and backup:** print cards as a PDF (standard or large), and save or restore a backup file.

## Presentations (slides with questions)

A presentation is a deck with DashCards questions woven in: a quiz block, opinion questions or questions with an answer between the slides. Present it to a class and the projector shows each slide full screen on black; questions run exactly like a quiz session, and everything answered is saved as one session in history (`Session.lessonId`). In the code and the saved data a presentation is still a `Lesson` (`lessonId`, `lessonList`), so libraries and sync stay compatible; only the words on screen changed. Model and import code: `Packages/DashCardsCore/Sources/DashCardsCore/Lessons.swift`, `DeckOutline.swift`, `PDFDeck.swift`, `ZipReader.swift`; app code in `DashCards/Lessons/` and `Session/LessonController.swift`.

- **PDF** (from any app): pages become slides. The PDF is kept whole, so slides are drawn from vector at the projector's own resolution.
- **What we promise:** Google Slides links and PDFs, on every device. PowerPoint and Keynote are best effort on iPad/iPhone only; on the Mac the import sheet asks for a PDF export (no faithful converter fits in a sandboxed app: Quick Look has no PowerPoint preview, Keynote can only write to its own container, and LibreOffice is ~600 MB).
- **PowerPoint (.pptx):** titles, text and speaker notes are read from the file on every device. Pictures: on iPad and iPhone, QuickLook draws the slides in a web view and each is snapshotted (best effort, untested on a device); on the Mac nothing in the sandbox can draw PowerPoint, so the teacher exports a PDF and it pairs with the notes by order.
- **Keynote (.key):** only the slide count can be read (slides are in Apple's private IWA format). Pictures as for PowerPoint: QuickLook on iPad/iPhone, or a PDF export.
- **Google Slides link:** downloads that deck's PDF and PowerPoint export from Google (shared "Anyone with the link" only; no sign-in).
- **Sync:** the presentation syncs; slide pictures stay on the device that imported them until the teacher sends them ("Send slide pictures to …", slow over Bluetooth).
- **Resume or start fresh:** one class has one run of a presentation. "End presentation" partway keeps the run and where it stopped (`Session.lessonPosition`, `lessonStepId`; `lessonFinished` once it reaches the end). Presenting it to that class again offers **Resume** (the default: the same session continues at that step, questions already asked show their results, game scores carry on; a finished run resumes from the first slide) or **Start fresh (clears previous answers)**, which deletes that class's earlier run of it from history so nothing counts twice. A resumed presenter shows "Resumed · Start fresh…" in its header. The run is an ordinary session record, so it syncs and resumes on another device too. Core: `Library.lastRun(ofLesson:classId:)`, `deleteRuns`, `LessonPlan.resume(_:)`; app: `SessionRunner.prepare`, `startFresh()`.
- **Pairing during a session:** the live session and presenter headers have a phone menu (connected / reconnecting / not paired) with the pairing code and "Use this device's camera". On the Mac, View ▸ Pair a Phone… (⇧⌘K) shows the code any time. A phone that connects mid-session becomes the camera and its reads go into the open question.

## Not yet

- **Two students given the same card on different devices** both keep it after syncing; the class page shows the clash to fix by hand.

## Phone as the camera (Bluetooth)

The Mac (or an iPad) runs the session and the projector; an iPhone held by the teacher reads the cards.

- **Pairing:**
  - The Run screen on the Mac shows a QR code. On an iPad it's under "Use an iPhone as this device's camera".
  - On the iPhone: Run → "Be the camera for a Mac or iPad". The phone pairs with the first DashCards code it sees. There's no other step.
  - The phone remembers the code and reconnects by itself next time. "New code…" on the Mac makes old pairings stop working.
- **Why Bluetooth LE:** it works without Wi-Fi (school networks often block devices from talking to each other), needs no server, and the data is tiny.
- **Roles:** after scanning the code, the phone is the Bluetooth peripheral and advertises the service ID from the code. The host (Mac/iPad) is the central: it scans for that ID and connects. (The other way round, the iPhone never managed to connect to the Mac in testing.)
- **What's sent:**
  - Phone → host: each frame's card numbers and answers.
  - Host → phone: the roster's card numbers, whether a question is open, and which cards have counted. The phone outlines counted cards green and the rest yellow, so the person sweeping knows where to look again.
  - No video and no names cross the link.
- **Security:** the QR code holds a 256-bit key. Every message both ways is sealed with it (ChaChaPoly), so a nearby device can't read answers or send fake ones.
- **Wire format:** `Packages/DashCardsCore/Sources/DashCardsCore/RemoteLink.swift`, with tests.

## Sync between devices, with no server

While the phone and the Mac (or iPad) are connected, their libraries sync both ways over the same sealed Bluetooth link: courses, classes, students, quizzes, merges and session results.

- **How:** every record has an ID, and the library remembers when each record last changed and when deleted ones were deleted. On connecting, each device sends a manifest (ID → time). The other sends back only what's missing or older, and each keeps the newer version of every record. A delete wins over an older edit and loses to a newer one.
- **When:** on every connection, and a few seconds after any change while connected. It pauses while a question is open, so card reads stay quick.
- **Size:** messages are compressed JSON split into Bluetooth-sized chunks. After the first sync, only changes travel.
- **Code:** `Packages/DashCardsCore/Sources/DashCardsCore/LibrarySync.swift`, with tests.
- **Later:** an optional paid DashCards+ cloud sync could use the same manifests and bundles. Not built.

## Card reader

- **Origin:** a Swift port of the browser version's reader (in git history). The code list is generated into `CodeData.swift` from `src/codes-data.ts` by `scripts/gen-codes.mjs`.
- **Must pass `Packages/DashCardsCore/Tests/DashCardsCoreTests/Vectors/`:** nine frames covering orientations, small blurry cards, perspective, clutter, a dark thumb touching the code, glare and roster filtering.
  - `vectors.json` lists the cards and answers the TypeScript reader returns. The port must return the same set, with corners within about 1.5 px.
  - The frames were generated by the browser version's renderer (`e2e/make-vectors.test.ts` in git history).
- **Capture:** AVFoundation at 4K where available, otherwise 1080p.
  - Read the Y (brightness) plane of the camera buffer directly. It's already grayscale, so no conversion is needed.
  - Process on a background queue. Target 5+ frames per second on recent devices.

## Data

- **Model:** `Library.swift`, stored as JSON.
- **Backups:** `Backup.swift`, encrypted with the teacher's passphrase (PBKDF2-SHA256 + AES-256-GCM).

## Project setup

- **Xcode:** SwiftUI, iOS/iPadOS 17+.
- **App Store name:** "DashCards Scanner".
- **Apple Developer team:** your team, needed for signing.
- **Tests:** XCTest for the detector vectors and the tracker.
- **Distribution:** TestFlight first, for your dad's school.
