# Card design (v1)

How the printed answer cards look, and how the camera reads them. Every choice below was compared against alternatives in a simulator; the numbers are from those runs. (The simulator lived in `study/` with the browser version of DashCards, and is in the git history before the apps replaced it.)

## The card

| Part | Choice | Why |
|---|---|---|
| Code layout | 7×7 grid: a 1-cell black border around 5×5 pattern cells | Best balance of read distance, distinct patterns and false reads (see "Rejected alternatives") |
| Patterns | 64 codes. Any two differ in at least 8 cells, in every rotation. Most distinct first: cards 1–12 differ by ≥10 cells, 1–24 by ≥9, 1–36 by ≥8 | A class using cards 1–24 gets a bigger safety margin than the full set |
| Pattern shape | At most one isolated single square per code ("calmer" patterns) | Looks less like static, reads farther under blur, fewest false reads of any set tested |
| Drawing | Rounded corners (radius 0.38 of a cell), drawn as one seamless outline | Friendlier look, no cost in read distance |
| Margin | At least 2.5 cm of blank paper on every side of the code | Keeps a thumb holding the edge off the code. This matters most for darker skin, which looks like ink to the camera |
| Answer letters | Small, light grey, centred in each margin, facing outward | The holder can read them; neighbours across the aisle can't. The camera ignores them |
| Card number / name | Small and light, in a corner | Doesn't hint at the answer |
| Sizes | Standard: 5.25 in (13.3 cm) square, two per US Letter page, code 8.3 cm. Large: 8 in (20.3 cm) square, one per page, code 15.3 cm | Large reads about 1.8× farther |
| Paper | Matte card stock, black ink, not laminated | Glare is the main cause of lost reads |

## How the camera reads a card

1. **Ink vs. paper**: compare each pixel with the darkest and brightest pixels nearby, so uneven lighting doesn't matter.
2. **Outline the code against the paper around it.** Each dark region's outline is grouped by which light region it borders, then split into separate connected outlines. The code's edge borders the card's paper, so a dark shirt, hand or desk behind the card doesn't get mixed in.
3. **Find the square.** The quick path fits a quadrilateral to the outline. If something dark is touching the code (a thumb), it instead looks for the straight sides and ignores the bump.
4. **Read the cells.** Each cell is sampled at five points. The ink level is taken from the darkest 40% of cells and the paper level from a ring just outside the code.
5. **Match against the class roster only.** A reading is accepted if it has at most 3 mismatched cells *and* beats the next-best reading clearly (soft margin ≥ 1.5).
6. **Answer**: the letter on the edge that's pointing up.
7. **Over time**: an answer only counts once it's been held steady for half a second (`AnswerTracker.swift` in the apps).

## Evidence (simulation)

Read rate per frame, cards in random positions, ±30° tilt, perspective, uneven lighting, background clutter. Wrong answers in brackets.

**Read distance.** Smallest code size that reads reliably, in camera pixels across the code:

| Design | Mild blur | Heavy blur |
|---|---|---|
| Original patterns, square cells | 94% at 13 px (0) | 91% at 18 px (0) |
| **Chosen: calmer patterns, rounded** | **98% at 13 px (0)** | **98% at 18 px (0)** |

Rough distances this implies, assuming a typical phone's main camera (about 69° wide). Real cameras add compression, motion and focus problems, so treat these as upper bounds until measured:

| Card | 1920-px frames | 2560-px frames |
|---|---|---|
| Standard (code 8.3 cm) | 6–9 m | 8–12 m |
| Large (code 15.3 cm) | 12–16 m | 16–21 m |

**False reads** in cluttered scenes with no cards. The clutter includes random printed grids, stripes, text and solid shapes. Count per 400 frames, roster of 24:

| Pattern set | Accept ≤3 mismatches (chosen) | Accept ≤2 |
|---|---|---|
| Original | 4 | 0 |
| **Calmer (≤1 speck), chosen** | **3** | **0** |
| ≤2 specks | 7 | 0 |
| No specks at all | 11 | 3 |

A false read also has to repeat for half a second before it counts, which a one-frame fluke won't.

**Strictness.** Accepting up to 3 mismatches with a clear winner read about 20% farther than a plain 2-mismatch limit, with no wrong answers.

**Thumbs**, by skin tone in grayscale (ink is 30, paper is 225):

- With the thumb *not* touching the code, every tone reads 100%. This holds for a 2.5 cm margin when the thumb is up to 2 cm deep at the edge middle, or up to 3 cm deep near a corner.
- With the thumb *touching* the code and the hand attached beyond the card:
  - Lighter tones (135, 175): 100%.
  - Tone 95: 90–98%.
  - Tone 60 (darkest): 75–88%.

  The fallback in step 3 raised the darkest tone from 0%. All of these had zero wrong answers.

**Other conditions** (code 24–40 px):

- **Glare:** large, strong glare (2 cells across) dropped reads to 67%, with no wrong answers. Small glare spots had no effect.
- **Bent card:** a bow of up to 0.8 cells in the middle still read 100%.
- **Faded printing in a dim room:** ink at 120 on paper at 175 still read 96%.

## Rejected alternatives

- **4×4 pattern cells:** reads only about 6% farther per card, but its patterns are too similar. It misread cards near the distance limit and produced 13–27 false reads per 150 cluttered frames.
- **"Notched" 6×6 codes** (only the four corners fixed black): more distinct patterns, but the irregular outline needed about 25% more pixels to read.
- **Speck-free patterns:** the chunkiest look, but nearly 3× the false reads of the chosen set.
- **Dots:** attractive, but about 10% less read distance.

## Known gaps, to test with real cards

1. **Dark thumbs touching the code** still read less often per frame than lighter ones (75–88% vs 100%). The 2.5 cm margin, holding by a corner, and the half-second rule should cover most of this. It needs testing with real students across skin tones.
2. **Strong glare** loses reads: use matte paper and avoid lamination.
3. **The simulator isn't a camera.** Real read distance will be lower. Next step: print a test sheet and measure with a phone at increasing distances.
4. **Speed on phones** hasn't been measured. The desktop runs about 90 ms for a 1280×720 frame with 30 cards.

## Reproducing the study

The studies were removed with the browser version; see the git history (before the apps) to rerun them.
