# DashCards design bible

How DashCards looks, reads and behaves, on every screen and platform.
This is direction D from the design exploration: the quiet Mac look of A,
with the logo and the black "Answered" card from B.

Code: `apple/DashCards/Design/Theme.swift` holds every token below. Use
the tokens, never raw colors or sizes, in views.

---

## 1. Principles

1. **The teacher is teaching, not using software.** Every screen answers
   "what happens next?" with one obvious action. Everything else is quieter.
2. **One black object.** The printed cards are black shapes on white paper.
   On screen, ink black is reserved for things that *are* cards or answers:
   the logo, answer-letter tiles, card numbers and the Answered card. If
   something else wants to be black, it's wrong.
3. **One accent.** Teal means "do this" (the primary button) or "this is
   selected". Never decoration.
4. **Privacy you can see.** The design shows what stays private:
   - Counts stay hidden until the teacher locks.
   - The projector shows who hasn't answered only if the teacher turns that on, and never what anyone chose.
   - The phone sends no video.
   The copy says so in plain words where it matters.
5. **Calm, then big.** The library is small and dense like any Mac app. The
   live session and projector use big type so they read from across a room.
6. **Build only what exists.** Mockups show direction, not features. Don't
   add an element for something the app doesn't do.

## 2. Brand

### The mark

A black rounded card with four white rounded bars, drawn on a 70-unit grid:

| Part | x | y | w | h | corner radius |
|---|---|---|---|---|---|
| Card (ink) | 0 | 0 | 70 | 70 | 14 |
| Bar | 12 | 12 | 28 | 12 | 6 |
| Bar | 46 | 12 | 12 | 30 | 6 |
| Bar | 12 | 34 | 12 | 12 | 6 |
| Bar | 28 | 46 | 30 | 12 | 6 |

- **Not a code:** the mark is not a readable card code; cameras ignore it.
- **Sizes:** at least 16 pt. 22–26 pt in toolbars and the sidebar, 34 pt
  on the projector.
- **Clear space:** keep a quarter of its width clear on every side.
- **Colors:** ink on light, or white card with ink bars on dark. Never teal,
  never a gradient.
- **App icon:** the mark centred on white at 62% of the icon's width.

### The wordmark

"DashCards": one word, capital D and C, Space Grotesk Bold, tracking −2%.
The iOS App Store name is "DashCards Scanner"; everywhere else it's DashCards.

## 3. Color

| Token | Light | Use |
|---|---|---|
| `ink` | `#141414` | Logo, letter tiles, card numbers, Answered card |
| `inkMuted` | `#8E8B84` | Second half of "17/24" on the Answered card |
| `inkLine` | `#C9C7C1` | Labels on the Answered card |
| `accent` | `#0E7C7B` | Primary button, selection, "answered" mark |
| `accentText` | `#0E6B6A` | Teal text and links on white (5.6:1) |
| `accentSoft` | `#E9F3F3` | Answered tile fill |
| `accentLine` | `#9CCACA` | Answered tile border |
| `text` | `#1B1F1F` | Body text |
| `textMuted` | `#4F5A5B` | Secondary text (7.0:1 on white) |
| `textFaint` | `#5B6566` | Captions, column heads (5.9:1 on white) |
| `window` | `#FFFFFF` | Main content |
| `canvas` | `#F6F7F7` | Live session background, option rows |
| `sidebar` | `#EEF1F1` | Sidebar, search fields, segmented controls |
| `line` | `#E3E7E7` | Card borders, dividers |
| `lineStrong` | `#CBD2D2` | Secondary button borders |
| `right` | `#1F8F5A` | Correct answer (with a ✓, never color alone) |
| `wrong` | `#C86A2E` | Wrong answer: orange, not red, so it's distinct from green in lightness too |

- **Dark mode:** the Mac and iPad app follow the system appearance. Every
  token has a dark value in `Theme.swift`. The Answered card and letter
  tiles stay ink-black (on a near-black window they get a hairline border).
- **Projector:** always light. It's read from across a room through a
  washed-out projector.
- **Contrast:** text is at least 4.5:1 against its background. Colors that
  must be told apart (right/wrong, answered/waiting) also differ in
  lightness or carry a symbol (✓ / … / ✗).

## 4. Type

| Role | Font | Size / weight |
|---|---|---|
| UI body | SF Pro (system) | 13 pt regular |
| UI emphasis | SF Pro | 13 pt semibold |
| Caption, column head | SF Pro | 11–12 pt medium, `textFaint` |
| Section label | SF Pro | 11 pt semibold, +4% tracking, uppercase |
| Page title | SF Pro | 22 pt bold, −1% tracking |
| Question (teacher) | SF Pro | 24 pt bold |
| Wordmark, big numbers, letter tiles | Space Grotesk | Bold; "17/24" at 84 pt, timer 18 pt |
| Projector question | Space Grotesk | 9.4% of screen height, bold |

- **Numbers:** always tabular (`.monospacedDigit()`).
- **Font split:** the mockups use Inter because they're web pages. The app
  uses the system font (SF Pro), which Inter was modelled on, so nothing
  needs bundling except Space Grotesk.
- **Space Grotesk is for numbers and letters only:** the wordmark, letter
  tiles, the Answered count, the timer, and the projector question. Never
  body copy or buttons.

## 5. Shape and space

- **Grid:** 4 pt base. Common gaps: 4, 8, 12, 16, 20, 24.
- **Radii:**
  - 6: sidebar rows, small chips
  - 8: letter tiles (30 pt)
  - 9: tiles, option rows
  - 10: buttons
  - 12: cards
  - 18: the Answered card
  - 999: pills
- **Borders:** 1 pt `line`. Waiting tiles use a dashed `lineStrong` border,
  which reads as "not yet".
- **Shadows:** none, except the selected segment of a segmented control.
- **Window:** 1100 × 720 pt minimum on the Mac.

## 6. Components

**Letter tile.** A rounded square in ink with a white Space Grotesk letter
(A–D). It shows which card edge goes up for an option. On a true/false
question the tiles read A and C.

**Card number chip.** A small ink rounded rectangle with the card number in
white, semibold. It's used wherever a student's card is named (roster,
"still to answer").

**Answered card.** The one black object on the live screen:
- "Answered" label, with the countdown on the right
- the count, e.g. "17/24", with the total muted
- a dot grid, one dot per student: white = counted, ink with a hairline
  ring = waiting

It never shows answers before the lock.

**Primary button.** Teal fill, white semibold text, 10 pt radius. At most
one per screen. Its label says exactly what happens ("Lock answers",
"Start", "Reveal answer").

**Secondary button.** White fill, `lineStrong` border, `text` color.

**Student tile.** Name, card number, and a mark:
- **Answered:** `accentSoft` fill, `accentLine` border, teal ✓.
- **Waiting:** white fill, dashed border, "…".
- **After lock:** the letter, with * if it was entered by hand.
- **After reveal:** green or orange fill, plus ✓ or ✗.

**Status row (phone).** A phone glyph in teal, one bold line ("iPhone is
the camera"), one muted line (cards in view, fps, "No video comes to this
Mac."). It sits at the bottom of the sidebar.

**Section label.** 11 pt semibold uppercase `textFaint`, e.g. "NEXT UP",
"PROJECTOR".

## 7. Screens

### Mac: library

- **Sidebar:** in order:
  1. the mark and wordmark
  2. All students, History, Print cards
  3. one group per course, listing its classes (with student counts) and
     its quizzes
  4. a "New course" button
  5. the phone status row, at the bottom
- **Class page:** a title ("3rd Period", with "Latin II · 24 students" under
  it) and the roster table (card chip, name, "also in…").
- **Inspector:** on the right, "Next up":
  1. the quiz picker
  2. that quiz's questions
  3. options (countdown, game, speed bonus, camera)
  4. one teal Start button, with the shortcut and "or the button on the
     phone" under it

### Live session (all platforms)

The session takes over the window.
- **Header:** the mark, the class and quiz, question pills (done / current
  / next), the projector status, the phone menu, and End session.
- **Phone menu:** a dot and one line: "iPhone · camera" (green), "iPhone ·
  reconnecting…" (orange) or "No phone · Pair…". It opens the pairing code
  (to pair a phone, or pair again) and "Use this device's camera". Pairing
  never interrupts the session: the phone becomes the camera and its reads
  go into the open question. On the Mac, View ▸ Pair a Phone… (⇧⌘K) shows
  the code any time.
- **Projector status:** a green dot and "Projecting on LG TV (full screen)"
  (or "Projector window open on this screen"), or an empty dot and "Not
  projecting" with "Show on …". On iPad and iPhone: "Showing on the TV" or
  "No TV". Clicking the projector preview offers the same choices.
- **Camera:** "Use this device's camera" starts it at once (or says why it
  can't). The choice holds for the session: if the phone comes back, the card
  says "The phone is back · Use the phone".
- **Left:** the question card with its letter tiles and the Lock button,
  then the projector preview.
- **Right:** the Answered card and the phone card ("Still to answer" with
  card chips), then the class grid.
- **Shortcuts:** Space, → and Page Down advance, so a clicker or the
  phone's volume button works. C calls on someone (again: another).
- **Call on someone:** after the lock, a card under the button suggests a
  student to explain: someone who got it right, someone with the most
  common wrong answer, someone who changed their answer, or anyone. Random
  but fair across the class's year: each student's chance is weighted by how
  often they've been called on in this class (w = 1 − 0.5·(c − cmin)/(cmax −
  cmin)), so the most-called is about half as likely as the least-called.
  Their name is big, with their answer's letter tile and "Called on 3 times
  this year". "Another" passes them over (not counted, and not suggested
  again for this question). A call counts when the name was shown and the
  teacher didn't press Another: Done, moving on, or ending the session.
  "Reset call-on counts…" is in the class's ⋯ menu. Only the teacher sees it, unless they press "Show name on
  projector" (the name, never the answer, in an "Explain your thinking"
  card at the bottom right).
- **Quick checks:** a question with a right answer can have "Counts toward
  scores" off. The answer is still revealed, but it isn't in game scores,
  team scores or anyone's percentage, and a game skips the scoreboard after it.

### Presentations: resume or start fresh

A presentation is a deck with questions in it (sidebar "Presentations").
Each class has one run of each presentation.
- **End presentation** partway keeps the run and where it stopped.
- **Second time with the same class:** the Present sheet says "3rd Period
  has seen this presentation" and offers two choices:
  - **Resume** (the teal button, the default), with "Slide 12 of 40 · 3 of 6
    questions answered · last Tuesday" under it. It opens at that step.
    Questions already asked show their results and never re-open, the
    rest open as usual, and game scores carry on. A run that reached the
    end resumes from the first slide, with its answers still showing.
  - **Start fresh (clears previous answers)…**, in orange text on a
    secondary button. A confirmation says it deletes the class's earlier
    answers to it from history, so they don't count twice, and can't be
    undone.
- **Presenter header:** a resumed run shows "Resumed · Start fresh…" in
  small type, with the same confirmation.

### Phone teacher view

With a phone as the camera and clicker, a white card under its camera
view shows the question number and phase, "14 of 24 answered" (counts
hidden until the lock), then a bar per letter with the right one green and
✓ after Reveal, and "Call on" with a name and "Another". Back sits beside
the big button in a presentation. The ••• menu can hide it.

On a slide the card shows the slide's name, NEXT and the slide's notes
instead. A row of big tools sits above the clicker:
- **Hide camera:** the picture goes away but the camera keeps reading. The
  screen turns black and dims, showing one calm line ("Reading cards · 18 of
  26 answered") with a teal dot that pulses each time a card counts. The
  choice is remembered.
- **Laser:** hold it and move the phone, and a red dot moves on the
  projector. Each press carries on from where the dot was last. Letting go
  hides it. You can also point by dragging, and pick a pointer speed, in •••.
- **Blank:** blacks out the projector. The button turns teal ("Show
  screen") and the phone shows a PROJECTOR BLANK tag. The Mac's preview
  says so, with "Show it again". The projector comes back on its own when the
  session ends or the phone disconnects.
- The countdown shows top right. The phone gives a light tap for each card
  that counts and when the step changes.
Older Macs and iPads don't send these extras, so the phone shows only what
they send.

### Projector

White. The mark and "Question 2 of 3" top left, the timer top right. The
question in huge Space Grotesk, the options with big letter tiles, and a
progress bar with "17 of 24 answered" at the bottom. Counts and bars appear
only after the lock; the right answer turns green only after Reveal.
Scores show nicknames or first names only.

### Still to answer (optional)

If the teacher turns on "Show who hasn't answered on the projector", the
open question gets a "Still to answer" row under the options:
- **Chips:** one ink chip per student who hasn't answered yet, showing
  their card number and first name (or nickname), in card order.
- **When a card counts:** that student's chip turns green, then shrinks
  away. When everyone is in, the row reads "Everyone has answered".
- **Never what anyone chose:** chips only ever show *whether* a student
  has answered.
- **Everyone fits:** the list takes whatever room is left under the
  options and picks the biggest chip size at which every student shows,
  down to a full class of 64. With a long list the question and options
  shrink a little to make room.

### Projector themes

The class view comes in six looks, so it can match a classroom's slides.
Palettes are plain RGB in core (`ProjectorThemes.swift`, contrast-tested:
text 4.5:1, big numbers, tiles and bars 3:1); the app maps them in
`Design/ProjectorTheme.swift` and passes the theme down the environment.
- **Classic:** the look above. The default.
- **Chalkboard:** green board with chalk dust drawn in code, chalk-white
  text, Chalkboard SE (SF Rounded where it's missing), chalk-yellow accent.
- **Night:** near-black, bright text, teal bars and amber warnings. For TVs
  and dim rooms.
- **Paper:** warm cream with faint fibres, New York serif, ink-brown text.
- **Bold:** each answer a coloured card (A red, B blue, C ochre, D green,
  white text at 4.5:1 or better), chunky Space Grotesk, soft shapes behind.
- **High contrast:** black on white, heavy SF, thick outlines on answers,
  tiles and bars, labels 20% bigger.

In every theme the right answer carries a ✓ badge on its tile, and the others
dim. Colour is never the only sign. Choosing a theme: the Run options for a quiz
session, the editor's top bar or inspector or the Present sheet for a presentation
(kept with the presentation, synced), and Settings for the defaults. The lesson
stage draws in the presentation's theme. Slides keep their own look, on the
theme's letterbox colour.

### Settings

Mac: DashCards ▸ Settings… (⌘,), one tab per pane. iPad: Settings in the
sidebar. iPhone: the gear on the Run tab. Teaching defaults (themes, quiz
options, presentation and grading defaults) are one `TeachingSettings` record
in the synced library. Device choices (camera, display, pointer, haptics,
backups, print settings) stay in UserDefaults. A session's or presentation's
own choice always wins.

### The projector window (Mac)

Nothing but the class view: no title bar and no window buttons. Starting a
session or presenting a presentation puts it on the second display by itself (the
one without the main window), like Keynote's Play. "Full screen" is a
borderless window covering that display, above its menu bar and in every
Space, never macOS's own full screen (whose Space can be swiped away, and on
an AirPlay display never shows). The teacher's window keeps the keyboard.
Without a second display nothing is taken over; "Show on…" offers a window
or full screen on this screen (Esc leaves it).

### Projector in game mode

Same white page, same ink, same type. The game adds energy, not new colours:

- **Countdown:** a thick bar under the top line that drains as time runs
  out, with the seconds in big Space Grotesk beside it. Both turn `wrong`
  orange for the last five seconds. The "answered" count drops its bar so
  the two don't look alike.
- **Game tag:** a small ink "GAME" pill next to the question number, on
  every game screen, but never on a question that can't score (opinion
  questions, quick checks) or a slide.
- **Presentations:** game mode is the presentation's own choice, off until turned on,
  remembered per presentation. Scores add up over every scored question in the
  deck. "Show the scoreboard": after each question, at the end of each quiz
  (the default) or only at the end. A presentation that doesn't end with a quiz
  gets a final "Leaderboard" step (the podium).
- **Ready screen:** says how points work ("Right answers score points, and
  faster answers score more").
- **Reveal:** under the options, "16 people got it right" with the right
  letter in a green tile.
- **Leaderboard:** after each question, the top five. Each row has:
  - a rank tile (first place in teal, the rest ink)
  - the student's name
  - their movement since the last question (▲ 2 in green, ▼ 1 in orange,
    NEW in a teal pill)
  - the points they won this round (+940 in teal)
  - a score bar, scaled to first place
  - the total, on the right
- **Final scores:** a podium. Second, first and third stand as ink blocks
  (first is teal and tallest) with the name and score above each; fourth
  and fifth sit in a row beneath.
- **Names:** nicknames or first names only, as everywhere on the projector.
- **Teal is first place** in game mode. It's still the only accent.

### Team games

Every student still answers every question with their own card. Teams only
change how points add up.
- **Where teams come from:** chosen when you start.
  - **Random for this game:** shuffled into N teams on the spot; not saved.
  - **This class's teams:** saved with the class.
  - **Houses:** saved on each student, so they're the same in every class.
- **Scoring:**
  - **Average points:** fair when team sizes differ. This is the default.
  - **Total points.**
  - **Win the round:** each question goes to the team with the largest
    share of right answers.
- **Projector:** the same game screens, with "TEAM GAME" in the tag. The
  title reads "Team standings", rows are teams, and "Win the round" scores
  read "2 rounds".
- **Teacher's screen:** each student tile shows their team after the card
  number.

### When a countdown ends

When a countdown runs out, answers lock by themselves. Every screen says
so, so it never looks like reading stopped:
- **Mac and iPad:** a "Time's up · locked" pill in the Answered card.
- **Projector:** a "TIME'S UP" tag in the top bar.
- **Phone:** the caption adds "time's up, answers locked".
- **Setup:** the countdown option says it locks answers.

### Phone (accessory)

When paired, the phone is a camera and a clicker for the Mac, and nothing
else. It uses the same pieces as the Mac:
- the black Answered card on top during a session ("14/24"), with the
  white mark and the session caption
- a white card with the mark for pairing and connection states
- the teal primary button at the bottom, "or press a volume button" under it
- a round white ••• button for the rest

On screen:
- the camera view, with counted cards outlined green and the rest yellow
- the progress line
- one big button for the Mac's next step
- the volume buttons click it too

### iPad

The iPad uses the Mac's layout (sidebar, class page, "Next up" panel) and
the same live session. Its projector is the connected display (HDMI or
AirPlay), so the "Next up" panel says how to connect one instead of
offering a window.

### Check the room

Before class, from the class page:
- **Tiles:** a tile per student. It's dashed until their card is seen,
  orange "seen" until it has read a few times, and green ✓ once it reads
  reliably. A black card counts how many read reliably ("21/24").
- **Wrong cards:** cards seen that aren't on the class are listed as
  probably borrowed or wrong.
- **Tips:** short, practical fixes for cards that don't read: glare,
  distance, fingers on the pattern, cards that look very small.
- **With the phone as the camera:** its view outlines cards that already
  read reliably in green.

### Attendance

The same sweep takes the register ("Take attendance" on the class page):
- **Present:** anyone whose card reads twice is marked present.
- **Changing it:** tap a tile to cycle present → late → absent. Hand-set
  tiles say "set by hand".
- **Colours:**
  - present: green, solid
  - late: teal
  - absent: orange, dashed
- **Records:** saved days live under "Attendance history…", where each day
  can be edited and everything exports as one CSV (a row per student, a
  column per day). A student's history lists the days they were late or
  absent.

### Paper tests

- **Printing:** one copy per student, with their name in the header. Every
  page has a QR code in each corner and registration marks along the
  edges. Bubbles are circles with the option letter inside, in Space
  Grotesk; written answers get ruled boxes. Each copy is padded to an even
  page count, so double-sided printing never mixes students.
- **Scanning:** one session takes a whole stack for the course, any test
  and any class: every page says whose it is. It auto-captures each page
  once it reads the same way twice, with a short sound, a haptic and
  "Ada Lovelace · Chapter 4 Test · page 2 ✓", and keeps a big count and a
  log. "Missing" lists who's short which pages ("Will Grannis — page 4 not
  scanned", "Not handed in: 3 students"). Only the answer boxes are kept,
  never the whole photo.
- **Importing scans:** "Import scans…" (File ▸ Import Scans…, ⇧⌘I on the
  Mac) reads PDFs from a copier and photos of pages the same way, with
  "Reading page 12 of 96", Stop, and a summary of what was saved and which
  pages couldn't be read, and why.
- **Grading (Mac first):**
  - The test is graded across its whole course (every class taking it,
    a hundred students or more) by default, or one class ("All classes ⌄"
    in the header).
  - Anonymous by default: "Student 7 of 100", in a shuffled order that's
    the same on every device. Classes stay hidden with the names.
  - One switch for names: the "Names hidden / Names shown" chip in the
    header, for every tab.
  - One question at a time across the course, keyboard-driven.
  - Handwriting is read in the background as pages come in, fill-ins
    first, so grading never waits on it.
  - Essays show the rubric, by criterion and level, with the model answer
    beside them.
  - Written answers are marked up like a shared document. Select words
    and a round "Add comment" button appears in the margin, level with
    them (⌥⌘M). Comments sit in the margin beside their words, which are
    highlighted soft yellow (stronger when active). Three modes above the
    text: Fix text (silent fixes of misreads), Suggest (the default:
    typing strikes words in orange and adds new ones underlined in teal,
    each with a margin card like "Replace “cant” with “can't”") and View.
    Esc or Return hands the keys back to scoring; ⌘Z undoes.
  - A reusable comment bank, and flags for a second look.
- **Curves:** the Curv-o-matic curves the whole course or one class. A
  class's own curve comes before the course's; a new course-wide curve
  replaces the classes' own. Results say which: "Curved with the whole
  course on 3 Dec".
- **Results:** a CSV for the gradebook, and a results sheet per student
  in their print style, in a friendly order: what they got right, the
  teacher's comments, then points by section. Misses are points in ink,
  never a red pen.
- **Show the paper:** a student's own copy (their layout, large print or
  OpenDyslexic) with their answers on it: chosen bubbles filled green ✓ or
  orange ✗ with the right one ringed, scanned answers back in their boxes,
  and points, rubric scores and comments in a column beside the page. The
  score and points per section head page 1. No corner codes. Print… and
  Share PDF, for parent meetings.

### Sharing with other teachers

One kind of file, `.dashcards`, for everything teachers share: quizzes,
tests, presentations, or a pack of them ("Logic chapter 4: the quizzes, the
test and the presentation").
- **Share…** sits on every quiz, test and presentation (the ⋯ menu or right-click,
  and the editor's toolbar). The sheet ticks that one thing, with "Add more
  from <course>" for the rest, then title, summary, subject, level and author,
  "Include speaker notes" for presentations, and the CC BY 4.0 note. One teal
  "Save the file" button; its arrow has Share… (AirDrop, Mail, Messages).
- **Never students:** names, answers, results and history are never in the file.
- **Opening one:** double-click or Open With on a Mac, tap in Files, Mail or
  AirDrop on iPad and iPhone, drop it on the window, "Open a shared file…" on
  the Presentations page, or "Open a file…" on Modules. One sheet shows what's
  inside (a slide strip for presentations, questions with letter tiles for
  quizzes and tests), a switch for each thing, the course, and Add. Quizzes the
  course already has are used, not copied, and the sheet says so. Something made
  by a newer DashCards is listed with "Update DashCards to add it".

### Diagnostics

During a question, the camera card shows "Read so far: 20 cards seen ·
14 counted":
- **Seen but not counted:** points at steadiness or timing.
- **Not seen at all:** points at the camera, distance or light.

### iPhone (full app)

The Mac's pieces at phone size: Panel cards on the canvas instead of grey
grouped forms, so it reads as the same app. (`Design/PhoneKit.swift`.)
- **Tint:** teal everywhere. Navigation titles are Space Grotesk.
- **Tab pages** (Run, Courses, Students, History) draw their own header: a
  Space Grotesk title (30 pt, scales with Dynamic Type) with a muted line
  under it, and round 44 pt buttons on the right (teal "+" for the one way
  to add, white "⋯" for the rest). Pushed pages keep a small bar with Back.
- **Run:** the wordmark at the top, then "Connect to a Mac or iPad" (the
  phone's other job) with the phone-camera row under it. Then the **Next
  up** card: the class in big Space Grotesk (tap for every class), the quiz
  with its first questions, Edit quiz / New quiz, the options folded under
  one summary line ("Hold and sweep · 20 s countdown · game"), and the teal
  Start, named for the quiz. Where the class view will show sits under it,
  then **Recent**: the last sessions, each with the class's share right.
- **Courses:** a card per course: its name, count pills (classes, students,
  quizzes, tests, presentations), its classes (student count, card range),
  quizzes, tests and presentations as rows, "+ Quiz" and "+ Presentation",
  then "Open a DashCards file…" and "Course settings and tests".
- **Class page:** the course as a label, the class as the title, "24
  students · cards 1–24"; action tiles (Take attendance, Check the room,
  Print cards, Teams, Attendance history, Scan paper tests); the roster as
  rows with card chips (tap to edit, touch and hold to remove).
- **Students and History:** rows with card chips, a sparkline (share right
  per session, teal) and a score chip ("72%", teal on soft teal, never
  coloured by how good it is). History opens with the class's share right in
  big Space Grotesk and its trend; most-common-wrong answers are letter tiles.
- **Live session:** the same view as the Mac's, stacked: a two-line header
  (mark, class and quiz, End; question pills that scroll, the phone menu),
  the Answered card first, and the next-step button pinned at the bottom.
- **Touch:** every row and button is at least 44 pt tall. Text uses text
  styles, so Dynamic Type works.

## 8. Words

- **Teacher's words:** class, quiz, question, card, answer, lock, reveal,
  scores. Never "poll", "item", "respondent" or "submission".
- **Plain sentences in sentence case.** No exclamation marks.
- **Buttons say what happens:** "Start", "Lock answers", "Print cards
  (one per page)".
- **Numbers as numerals:** "17 of 24 answered".
- **Privacy in plain words:** "No video comes to this Mac." "Counts stay
  hidden until you lock."

## 9. Accessibility

- **Real controls:** every control is a real button, toggle or picker with
  a label. Icon-only buttons have an accessibility label.
- **Never color alone:** right/wrong and answered/waiting always pair color
  with a symbol or text.
- **Keyboard:** every live action has a keyboard shortcut.
- **Dynamic Type** works on iPhone and iPad. Live type scales with the
  window.
