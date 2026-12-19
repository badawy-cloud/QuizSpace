# كلمة السر (secret word)

A word-search ladder inside the arcade. The board holds the stage's words; the
cells no word uses are the password's letters. Drag to find every word, and only
when the last one falls do the riddle and the password's slots open.

## The ladder

Thirty stages, played in order. Stage 1 is open, and a stage opens once the one
before it is cleared. The lock is enforced twice: the stages list shows a lock
and refuses the tap, and `secret_word_clear_stage` refuses a clear for any stage
beyond the member's highest cleared plus one.

A member's place belongs to the account, not the browser. `secret_word_progress`
returns the cleared stages, the highest one, the stage that opens next and how
many stages have gone by since the last ad, so the game opens where they left off
on any device.

## The stages are data

`src/lib/secretWordStages.ts` is the whole ladder: for each stage its id, title,
type (كلاسيك or أمثال), difficulty, grid size, the line that describes the
password, the password, the words, the grid, where each word sits and which cells
are the password's. It is plain data with no React or DOM types, so a Flutter
port reads the same file.

Every row closes the arithmetic: the words' letters fill the grid except for the
password's own cells, so the leftovers always spell the password. A test builds
all thirty boards and holds them to it: one straight line per word, no shared
cell, leftovers exactly the password.

A new stage is a row. The offline generator (`gen_layout2.mjs` in the build
notes, not shipped) lays the words out by tiling the board into strips and
packing each strip end to end, which is why the boards read like printed puzzles
rather than a random scatter.

## Rules as constants

`src/lib/secretWordRules.ts` holds the numbers and the pure functions: stage
count, `AD_INTERVAL_STAGES` (three), `stageUnlocked`, `nextStageAfter`, `adDue`.
The game, the tests and a port all apply the same ones.

## Play

- No clock, no daily limit. A member plays straight through.
- One hint per tap reveals one word and costs 20 points.
- Each found word is marked with one flat, solid stroke in its own colour, kept
  away from the site's teal; the word list carries the same colour.
- When the last word is found the spare cells light up, then the password slots
  and the leftover tray arrive, and the password is spelled from those letters.
- The answer checks itself once the last slot fills, and it is forgiving: a wrong
  order shakes, marks the letters that are out of place red and the rest green,
  keeps every letter where it is, and costs nothing but a star. Tapping a slot
  takes that one letter out and the letters after it slide one slot toward the
  end, so the marks follow the letters as they move.

## How a word is selected

The board is played the way the reference game is played: you pull a finger (or
the mouse) across the letters, and the whole path lights up as you go.

- `pointerdown` on a cell starts the selection: one cell, lit, with the drag line
  behind it.
- `pointermove` rebuilds the path from that first cell to the cell under the
  finger, every time. It does not demand a perfect line: a drag that leans mostly
  sideways walks the row, one that leans mostly down walks the column, and
  anything in between walks the diagonal (`dragPath` in
  `src/lib/secretWordSelection.ts`, the same rule as the reference file). A thumb
  that slips a row while dragging a horizontal word still finds the word, which is
  the whole reason the rule exists.
- The letters under the finger show in a live chip under the board, so the player
  sees the word forming before letting go.
- `pointerup` reads the path: two cells or more is a word. It is matched in both
  directions, so a word laid right to left is the same word, and every cell in the
  path has to be unused, so a found word cannot be re-found through its own
  letters. A match draws a translucent highlighter stroke between the word's two
  end cells, under the letters, and marks the cells found.
- One cell is not a selection. On the board it means one letter of the password,
  and only once every word is found: tapping a glowing leftover cell puts that
  letter in the next empty slot. The tray still works the same way.

Grid columns count from the right: the board is `direction: rtl`, so cell `0,0` is
the top right corner, as it is in the reference.

## The rules a stage keeps

`src/lib/secretWordStageValidator.ts` checks every stage in the ladder, and
`src/lib/secretWordStages.rules.test.ts` fails the build if one breaks a rule:

- every word sits on one straight run of cells (row, column or diagonal, either
  direction) that spells it;
- no cell belongs to two words, so no word starts, ends or passes through a cell
  another word already uses. Two words on one cell would make the second one
  impossible to find, because a selection only counts when all its cells are
  unused;
- a drag across a word's own cells really finds that word, run through the game's
  own drag and matching code;
- the cells no word uses are exactly the cells the stage calls the password's, and
  they hold the password's letters.

The validator also reports how those leftover letters read, and the test holds them
to shuffled. This is deliberate, do not "fix" it. The reference file deals the
leftovers so that reading the empty cells spells the password, which hands the
answer over the moment the last word falls and makes the password phase a
formality. This ladder deals the same letters in a different order, so the slots
and the wrong-place marks are the puzzle: the player arranges the letters they were
left with. A stage whose leftovers read as the password, in the tray's order or in
the board's right-to-left order, fails the test. The letters themselves are still
exactly the password's, repeats counted, and that is checked too.

## The board in both themes

The game is designed for the theme it is drawn in, not laid on top of it.

- Light: a pale page, white cards, and a paper board with a hairline edge.
- Dark: the arcade's own dark family (canvas `#031717`, card `#072424`), with the
  board a sheet lifted one step above the cards (`#0C3232`), a hairline edge and a
  soft shadow, so it reads as paper lying in the dark rather than as a hole.

Every surface the game paints comes from `src/lib/secretWordSurface.ts`, one set
per theme: cards, board, cells, spare letters, password slots, tray, clue,
progress bar, stage list, victory panel and toast. The component publishes those
tokens as CSS custom properties and paints itself from them, so the stage list and
the victory panel cannot drift away from the board.

Which theme it draws is the app's, not the game's: the board follows the theme
context the game is mounted under, so the arcade passes nothing and the app's own
switch reaches the board. The `theme` prop is only an override for a harness or a
test. Outside the app, where there is no provider, the game reads and watches the
document's own `dark` class. There is deliberately no default board: a default is
what let the paper board win over the app's switch before.

The word colours have a variant per theme with the same hue order, plus a second
signal: each chip sits on one of two lightness steps, chosen by hue so the pair
whose hues are closest never shares a step. A test holds every stage to it: any
two chips are either 14 degrees apart in hue or 6 points apart in lightness.

Contrast is measured, not assumed (`src/lib/colorContrast.ts`): chip text against
its chip, the letter against the stroke over the board, the stroke against the
board, body, secondary and quiet text on the cards, filled and wrong slots, tray,
spare cells, toast, the accent as text and as a button, stars and coins. The dark
sheet has to stand off the page; the light sheet is white on pale and relies on
its edge and shadow.

## Rewards

A cleared stage pays once, on the first clear: coins = score x 0.25 and XP =
score x 0.4, with the same floors the arcade has always used (10 coins, 15 XP).
Replaying a cleared stage pays nothing.

Stars follow how the stage was played: three for a clean solve, two with one hint
or one wrong password, one with more. A wrong password costs what a hint costs,
so a guessed answer is never worth more than an honest one. The database works
the stars out from the hint and wrong-password counts the game sends
(`secret_word_clear_stage`), so the page cannot raise them. They then go through
`award_game_stars`, so the per-stage and per-day star rules are unchanged, and
`exchange_stars_for_coins` still trades a star for twenty coins.

There is no attempt cap any more. The old per-play daily cap
(`claim_mini_game_play`) still governs the other games and is not used here.

## Ads

After every three cleared stages one ad plays, then play carries on. The count is
`stages_since_ad` from the database and the interval is one constant. The ad sits
behind `src/lib/ads/rewardedAd.ts`: a provider implements `isConfigured` and
`showRewardedAd`, and the build ships a stub that reports no provider. With no
provider configured no ad plays, nothing waits, and the game never blocks. An ad
pays nothing: it paces the ladder, it is not a currency.

## Database

`supabase/migrations/20261211140000_secret_word_stages.sql` adds
`secret_word_stage_clears` (one row per member per stage, read-only to the
member) and `secret_word_ad_state` (the ad cursor), plus three functions:
`secret_word_progress`, `secret_word_clear_stage` and `secret_word_ack_ad`.
`20261211150000_secret_word_stars_from_attempts.sql` adds a clear function that
computes the stars from the attempt counts rather than taking them from the page.

That migration also leaves the older three-argument form in place as a thin
wrapper, so a page built before it keeps working while it is still cached. **The
wrapper is temporary: drop it once the new page has been live for a day.**

Everyone starts at stage 1: the stage content is new, so an old level number
would point at a stage that did not exist under it. Coin and star balances are
untouched.
