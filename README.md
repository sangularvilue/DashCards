# DashCards

**Download: https://dashcards.grannis.xyz**

Phone-free classroom checks for understanding. Each student has a printed card. To answer, they turn it so their letter (A–D) is on top and hold it up. The teacher's iPhone reads every card in the room at once, and the Mac or iPad shows the results on the projector.

**Free, and nothing leaves your devices.** No accounts, servers, analytics or ads. The camera reads cards on the device and never saves or sends video. A paired iPhone and Mac talk directly over Bluetooth, and backups are encrypted with the teacher's passphrase.

## What's here

| Folder | What it is |
|---|---|
| [`apple/`](apple/) | The app for Mac, iPhone and iPad (SwiftUI), and `DashCardsCore`, the Swift package with the card reader, data model, sync, scoring and backups. Start with [`apple/README.md`](apple/README.md). |
| `index.html`, `privacy.html`, `support.html`, `src/site/` | The download page at dashcards.grannis.xyz, with a step-through demo. It draws the real cards using `src/card-*.ts` and the code list in `src/codes-data.ts`. |
| [`docs/`](docs/) | The [design bible](docs/design-bible.md), the [v1 spec](docs/v1-spec.md), and the [App Store listing](docs/app-store.md) with screenshots. |
| [`DESIGN.md`](DESIGN.md) | How the printed cards were designed and why. |
| `scripts/` | `release.sh` ships a build everywhere (TestFlight, the notarized Mac download, Homebrew); `copy-listing.mjs` copies the App Store fields one at a time. |

## Get it

- **Mac:** download from the site, or `brew tap sangularvilue/tap && brew trust sangularvilue/tap && brew install --cask dashcards`.
- **iPhone and iPad:** TestFlight now; App Store soon.
- **From source:** see [`apple/README.md`](apple/README.md).

## The download page

```bash
npm install
npm run dev     # http://localhost:5173
npm test        # checks the card codes
npm run build   # dist/, deployed to Vercel with `vercel deploy --prod`
```

An earlier version of DashCards ran in the browser; it's been replaced by the apps.

## License

AGPL-3.0-or-later. See [LICENSE](LICENSE).
