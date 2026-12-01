# App Store listing: DashCards Scanner

Everything App Store Connect asks for, ready to paste. Character limits are
Apple's; counts are checked by `scripts/check-listing.mjs`.

## App information

| Field | Value |
|---|---|
| Name (30) | DashCards Scanner |
| Subtitle (30) | Every student answers at once |
| Category | Education (secondary: Productivity) |
| Content rights | Does not contain third-party content |
| Age rating | 4+ (answer "None" to every question) |
| Support URL | https://dashcards.grannis.xyz/support |
| Marketing URL | https://dashcards.grannis.xyz |
| Privacy policy URL | https://dashcards.grannis.xyz/privacy |
| Copyright | 2026 William Grannis |

## App Privacy ("nutrition label")

Choose **Data Not Collected**. DashCards has no server, accounts, analytics or
ads; everything stays on the teacher's devices, and devices talk directly over
Bluetooth.

## Encryption (export compliance)

The app uses only standard encryption built into iOS (CryptoKit AES-GCM and
ChaChaPoly; PBKDF2 from CommonCrypto) to protect the teacher's own data: the
Bluetooth link and backup files. That's exempt, and `ITSAppUsesNonExemptEncryption`
is already `false` in the app, so App Store Connect won't ask each upload.

## Promotional text (170)

Students hold up printed cards; your iPhone reads the whole room in seconds. Free, private, and no student devices needed. New: team games, houses and quiz import.

## Description (4000)

DashCards lets every student answer every question, without phones, clickers or logins.

Each student gets a printed card. When you ask a question, they turn the card so their answer's letter is on top and hold it up. Sweep your iPhone across the room and DashCards reads every card at once, then shows the results on your projector when you're ready.

HOW IT WORKS
• Make a course, paste in your students' names, and print their cards: one page each, with their name on it.
• Write a quiz, or paste one in. A built-in prompt gets an AI chatbot to write questions in the right format.
• Ask a question. The projector shows it; students hold up their cards; the camera counts each card in moments.
• Lock the answers to show the totals, then reveal the right one.

YOUR IPHONE IS THE CAMERA
Pair your iPhone with DashCards on your Mac or iPad by scanning a code. The phone becomes the camera and a clicker: its volume button moves to the next step, so your eyes stay on the class. Courses, quizzes and results sync between your devices over Bluetooth, with no internet needed.

GAMES AND TEAMS
• Countdowns, points for speed, a leaderboard after each question and a podium at the end.
• Play as individuals, random teams, saved class teams or school houses.
• Every student still answers every question with their own card.

ANSWERS YOU CAN USE
• Each student's history across all your classes.
• Questions that confused your strongest students are flagged, so you can check the wording or the answer key.
• Export everything as a spreadsheet.

PRIVATE BY DESIGN
• Video never leaves the camera and is never saved. DashCards reads card patterns, not faces.
• No accounts, no servers, no analytics, no ads.
• Your classes stay on your own devices. Backups are encrypted with a passphrase only you know.

FREE, FOR GOOD
DashCards is free and open source. There's no premium tier holding back the basics.

Works with iPhone and iPad (iOS 17 or later). DashCards for Mac is a free download at dashcards.grannis.xyz.

## Keywords (100)

classroom,response,quiz,formative,assessment,teacher,clicker,cards,poll,students,exit ticket,review

## What's new (first version)

First release.

## App Review notes

DashCards reads printed answer cards with the camera. To test without printing:
1. On the first screen, tap "On its own", then "Try it with sample data instead".
2. Go to Cards and open the PDF. Show a card on another screen (or print one) and point the camera at it during a session (Run, then Start, then Show first question).
3. Every card can be entered by hand too: tap a student's name during a question.

No account or login is needed. Bluetooth is only used to connect a teacher's own iPhone and Mac/iPad.

## Screenshots

`docs/app-store-screenshots/`:
- iPhone 6.9" (1320 × 2868): taken on an iPhone 18 Pro Max with the sample data.
- iPad 13" (2064 × 2752): designed images built from the app's own views, since there's no iPad here yet.
