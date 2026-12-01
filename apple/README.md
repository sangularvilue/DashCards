# DashCards Scanner (iOS / iPadOS): v1 plan

Status: **planned.** It has to be built in Xcode on a Mac. This folder holds the plan and the test frames the Swift card reader must pass. Confirmed decisions and the v1 data model (courses, classes, students, merging) are in [`docs/v1-spec.md`](../docs/v1-spec.md).

## Two ways to use it

1. **Camera for a laptop.** The iPhone or iPad sits on a stand facing the class; the laptop runs the DashCards teacher app.
   - The laptop shows a QR code.
   - The phone pairs with the **first valid DashCards code it sees, with no tap**. The phone may be out of reach on its stand.
   - After pairing it sends only card numbers and answers.
2. **Whole class from the iPhone or iPad, handheld.**
   - The teacher sweeps the device across the room or points it at the class. The tracker needs a sweep mode for this (see `docs/v1-spec.md`).
   - The teacher's controls stay on the device's own screen.
   - The projector view goes to an external display as a **separate screen**, using a USB-C/Lightning-to-HDMI adapter or AirPlay to an Apple TV. iOS supports this with an external-display scene.
   - Optional extras for a phone left on a stand: a **Bluetooth presentation clicker** (it sends arrow / Page Down keys) or a **teacher control card** held up to the camera.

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
