# DashCards v1: decisions and spec

Decisions confirmed with the product owner. The iOS-specific plan is in `apple/README.md`.

## Confirmed

- **iOS app:** "DashCards Scanner", iOS/iPadOS 17+. Built in Xcode and signed with the owner's Apple Developer account. Distributed through TestFlight first.
- **Phone-to-laptop link:** Bluetooth Low Energy.
  - The laptop shows a QR code, and the phone pairs with the first valid DashCards code it sees, with no tap.
  - The existing Wi-Fi/WebRTC pairing stays as the fallback for browsers without Web Bluetooth (Safari, Firefox).
- **License:** AGPL-3.0-or-later.

## Two ways to scan

1. **Fixed stand, paired to a laptop.**
   - The phone or iPad sits on a stand facing the class and may be out of reach.
   - The laptop (web app, or the iPad app running on a Mac) is the teacher's screen and drives the projector.
   - The current tracker rule applies: an answer must be held steady for half a second.
2. **Handheld, all on the phone.**
   - The teacher holds the iPhone or iPad and either sweeps it across the room or points it at the class.
   - The device screen shows the teacher's controls. The projector view goes to an external display (HDMI adapter or AirPlay) as a separate screen.
   - **The tracker needs a sweep mode.** While sweeping, each card is only in view for a moment, so the half-second rule would miss cards. Accept an answer after a few agreeing frames (e.g. 3 frames within 400 ms), and keep the last steady answer per card.

## Projector privacy

- **Answers:** the projector never shows what any student answered, before or after the lock. It shows totals only after the lock, and the right answer only after Reveal.
- **Who's answered:** an option, off by default, shows which students have and haven't answered as name tiles (nicknames or first names). The teacher's own screen always shows it.

## Data model: courses, classes, students

The current model (`src/model.ts`) has one level: a class with students. v1 replaces it with:

| Entity | What it is | Key fields |
|---|---|---|
| **Course** | A subject, e.g. "Latin II". Owns the material. | name, question sets, topic list |
| **Class** | One period or section of a course, e.g. "3rd Period Latin II". | courseId, name (e.g. "3rd Period"), enrollments |
| **Student** | One real person, across all their classes. | id, preferred name |
| **Enrollment** | A student in a class. | classId, studentId, **name as written in this class**, card number (unique within the class), optional scoreboard nickname |

Rules:

- **Names don't have to match across classes.** Each enrollment keeps the name the teacher typed for that class ("Will Thomas" in 3rd Period Latin II, "William C. Thomas" in 4th Period Greek I).
- **A student can be in several courses and classes**, through one enrollment per class.
- **Adding students is easy:**
  - When creating a course or a class, the teacher can paste a list of names (one per line) to create the first class's roster.
  - Any class has an "Add student" box that searches all existing students, with "new student" as the fallback.
  - When pasted names look like existing students (same last name, first name a prefix or common nickname), suggest linking them. **Never merge automatically.**
- **Merging:**
  - Any two students can be merged into one person.
  - Their enrollments all move to the surviving student.
  - Each enrollment keeps its own class name and card number.
  - Keep a merge log so a merge can be undone.
  - If both students are enrolled in the same class, ask which card number to keep before merging.
- **Answers point to the enrollment**, not the person. Merging then rewrites no history. Per-person views (portfolios, the year-over-year handoff) collect answers across all of a student's enrollments.
- **Question sets belong to a course.** Every class of that course can use them, and question statistics can be compared across a course's classes.
- **Migration from v0:**
  - Each v0 class becomes a course with one class.
  - Each v0 student becomes a student plus an enrollment.
  - Existing sessions point to enrollments.

## Data on iOS

- The iOS app uses the same model, stored as JSON.
- Backups use the same encrypted format as the web app, so a backup moves between devices.
- v1 does not sync between devices.
