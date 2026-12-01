# DashCards for iPhone, iPad and Mac

One SwiftUI app (`DashCards/`) for iOS/iPadOS 17+ and macOS 14+, plus a Swift package (`Packages/DashCardsCore/`) with the card reader, data model and statistics. Confirmed decisions and the data model are in [`docs/v1-spec.md`](../docs/v1-spec.md).

## Build and run

```bash
brew install xcodegen      # once
cd apple && xcodegen       # makes DashCards.xcodeproj from project.yml
open DashCards.xcodeproj
```

Pick an iPhone, iPad or "My Mac" and run. Signing uses team 7722S99HXA; the bundle ID is `xyz.grannis.dashcards`.

- **Tests:** `cd apple/Packages/DashCardsCore && swift test` checks the reader against the web app's test frames, plus the data model and tracker. Run `swift test -c release` for realistic speed.
- **App Store build:** archive with `xcodebuild -project DashCards.xcodeproj -scheme DashCards -destination 'generic/platform=iOS' -configuration Release -archivePath build/DashCards-iOS.xcarchive -allowProvisioningUpdates archive`, then export with `xcodebuild -exportArchive -archivePath build/DashCards-iOS.xcarchive -exportOptionsPlist ExportOptions.plist -exportPath build/export-ios -allowProvisioningUpdates`. Set `destination` in `ExportOptions.plist` to `upload` to send it straight to TestFlight once the app exists in App Store Connect.
- **Demo data:** launch with `-seedSample YES -libraryFile demo-library.json` to try the app with sample courses without touching real data.

## What v1 does

- **Courses, classes, students:**
  - Create a course with its first class by pasting names. Add more classes (periods).
  - Add existing students to another class, with "same person?" suggestions; nothing merges automatically.
  - Edit names, card numbers and scoreboard nicknames.
  - Merge any two students, with undo.
- **Questions:** question sets per course. Add questions one at a time or paste them in the same text format as the web app.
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

## Not yet

- **Phone as a camera for a Mac** (Bluetooth pairing by QR code, as planned below).
- **Encrypted backups** compatible with the web app.
- **Sync between devices.**

## Planned: phone as a camera for a Mac (Bluetooth)

## Link between phone and laptop: Bluetooth Low Energy

- **Why:**
  - It works without Wi-Fi. School networks often block devices from talking to each other.
  - It needs no server.
  - It has bandwidth to spare: the data is about 1 KB/s.
- **Roles:** the phone is the Bluetooth peripheral and the laptop is the central.
- **Pairing:**
  1. The laptop's QR encodes `dashcards:pair?v=1&t=<token>&k=<key>`.
  2. The phone advertises the DashCards service with the token.
  3. The laptop connects to the device carrying its token:
     - The Mac app does this automatically.
     - Chrome and Edge do it through Web Bluetooth: one click in the browser's device picker, on the laptop, not the phone.
     - Safari and Firefox have no Web Bluetooth, so they keep the existing Wi-Fi (WebRTC) pairing as a fallback.
- **Security:** messages are encrypted and authenticated with the key from the QR (AES-GCM), so a nearby device can't inject answers.
- **Messages:** the same `hello` / `reads` / `mode` messages as the web link (`src/rtc.ts`).

## Card reader

- **Port:** a Swift port of `src/detector/detect.ts`, plus the matching in `src/family.ts`, the codes in `src/codes-data.ts`, and the steady-answer rule in `src/tracker.ts`.
- **Must pass `Packages/DashCardsCore/Tests/DashCardsCoreTests/Vectors/`:** nine frames covering orientations, small blurry cards, perspective, clutter, a dark thumb touching the code, glare and roster filtering.
  - `vectors.json` lists the cards and answers the TypeScript reader returns. The port must return the same set, with corners within about 1.5 px.
  - Regenerate the frames with `MAKE_VECTORS=apple/Packages/DashCardsCore/Tests/DashCardsCoreTests/Vectors npx vitest run e2e/make-vectors.test.ts`.
- **Capture:** AVFoundation at 4K where available, otherwise 1080p.
  - Read the Y (brightness) plane of the camera buffer directly. It's already grayscale, so no conversion is needed.
  - Process on a background queue. Target 5+ frames per second on recent devices.

## Data

- **Model:** the same data model as the web app (`src/model.ts`), stored as JSON.
- **Backups:** the same encrypted format (`src/backup.ts`: PBKDF2-SHA256 + AES-GCM), so a backup made on the web app restores on an iPad and the other way round.

## Mac

Apple Silicon Macs can run iPad apps. The iPad app's "whole class" mode could double as the Mac app, acting as the Bluetooth central for a phone camera. That's one codebase instead of two.

## Project setup

- **Xcode:** SwiftUI, iOS/iPadOS 17+.
- **App Store name:** "DashCards Scanner".
- **Apple Developer team:** your team, needed for signing.
- **Tests:** XCTest for the detector vectors and the tracker.
- **Distribution:** TestFlight first, for your dad's school.
