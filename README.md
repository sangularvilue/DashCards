# DashCards (v0)

**Live app: https://sangularvilue.github.io/DashCards/** (teacher laptop: `#/teacher`, camera phone: `#/camera`)

Phone-free classroom checks for understanding. Each student has a printed card. To answer, they turn it so their letter (A–D) is on top and hold it up. A phone or iPad on a stand reads every card at once, and the teacher's laptop shows who has answered and the results.

**Free, and nothing leaves your devices.** There are no accounts, servers or tracking. The camera device reads cards and sends only card numbers and answers to the laptop. Video never leaves it, and it never looks for faces. Data lives in the teacher's browser, with encrypted backups to a folder the teacher picks.

## What's in v0

- **Printable cards:** 64 codes, two sizes. The design and the evidence behind it are in [DESIGN.md](DESIGN.md).
- **Camera:**
  - A phone or iPad on a stand, paired with the laptop over Wi-Fi using QR codes, with no server involved.
  - Or the laptop's own webcam.
- **Teacher laptop** (runs in the browser):
  - **Classes:** paste in names, and each student gets a card number. Every class uses cards 1, 2, 3…
  - **Questions:** 2–4 answers each, or true/false, or opinion questions with no right answer. Questions can be pasted in as text.
  - **Run:** live "who hasn't answered" (teacher only), lock (by hand or with a countdown), results, then the answer revealed as a separate click. Answers can be typed in by hand.
  - **Game mode:** top-5 scoreboard, nicknames, and an optional bonus for answering fast.
- **Projector window:** question, countdown, how many have answered, results, and the scoreboard. It never shows names.
- **History:** per student (answered, correct, time to answer), per question (with a flag for confusing questions or a likely wrong answer key), per topic, and CSV export.
- **Backups:** encrypted with a passphrase, automatic to a folder in Chrome or Edge, plus download and restore.

## Running it

```bash
npm install
npm run dev        # http://localhost:5173/#/teacher
```

Open `#/teacher` on the laptop. To use a phone as the camera, the app must be served over **https**: browsers only give a page camera access on https or localhost. The simplest way is to deploy the built files to any static host:

```bash
npm run build      # creates dist/, a static site with no server code
```

This repository publishes `dist/` to GitHub Pages automatically on every push to `main` (`.github/workflows/pages.yml`). Any static host works too, such as Netlify or Cloudflare Pages. The host only serves the app's files; no classroom data ever goes to it.

### In the classroom

1. **Laptop:** open the hosted page and choose **Teacher laptop**. Create a class, add questions, and print the cards from **Print cards**.
2. **Camera:**
   1. On the laptop, open **Camera → A phone or iPad on a stand**. The laptop shows a QR code.
   2. Scan it with the phone's Camera app and tap **Start camera**.
   3. Hold the phone's screen up to the laptop's webcam to finish pairing.
   4. Put the phone on a stand facing the class and plug it in.
3. **Projector:** click **Projector view**, drag that window to the projector and press F for full screen.
4. **Run:** pick the class and questions and press **Start**. Space or → moves to the next step.

If the school Wi-Fi blocks devices from talking to each other, turn on the phone's Personal Hotspot and join it from the laptop.

## Tests

```bash
npm test             # unit tests: reader, tracker, statistics, codes
npm run e2e:video    # once: makes e2e/cards.y4m, a fake classroom webcam feed
npm run build && npm run e2e
```

The end-to-end test drives the real app in Chromium with the fake webcam:

1. Create a class and questions.
2. Read 5 of 6 cards.
3. Run a session and check the projector counts.
4. Enter an answer by hand.
5. Check history.
6. Pair a second page as the phone over WebRTC and run a session through it.

`npm run study` re-runs the card design experiments. They're slow.

## Code map

| | |
|---|---|
| `src/detector/detect.ts` | Card reader (runs in a Web Worker: `src/detector/worker.ts`) |
| `src/family.ts`, `src/family-gen.ts`, `src/codes-data.ts` | Code patterns and matching |
| `src/card-art.ts`, `src/card-layout.ts` | Printable card drawing |
| `src/tracker.ts` | Steady-answer rule: half a second, counted only after the question opens |
| `src/camera.ts`, `src/camera-hub.ts`, `src/rtc.ts` | Camera capture, laptop's view of the camera, serverless pairing |
| `src/session.ts` | One class session: open, lock, results, reveal, scores |
| `src/store.ts`, `src/db.ts`, `src/backup.ts` | Data in IndexedDB, encrypted backups |
| `src/stats.ts` | History and question flags |
| `src/ui/` | Screens (Preact) |

## Known limits of v0

- **Not yet tried on a real iPhone.** This is the biggest open question: Safari's camera resolution, and whether pairing works on school Wi-Fi.
- **Pairing works only on the same network**, with no relay server. If the link drops mid-question, that question's reads from the gap are lost; pair again and re-ask.
- **The projector window must be opened from the teacher page** in the same browser.
- **Data lives in one browser on one computer.** Moving it means backup and restore.
- **Reading speed on phones hasn't been measured.** Frames are processed at up to 2560 px.

## License

DashCards is free software: you can redistribute it and/or modify it under the terms of the [GNU Affero General Public License](LICENSE), version 3 or (at your option) any later version. If you run a modified version for others over a network, you must offer them its source code.
