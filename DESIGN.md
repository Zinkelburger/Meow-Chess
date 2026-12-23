---
name: Meow-Chess
description: An offline TD workspace for US Chess club events, built like a wall sheet on warm paper.
colors:
  primary: "#1f4e8c"
  primary-dark: "#8fb4e8"
  on-primary: "#ffffff"
  on-primary-dark: "#0f2340"
  paper: "#f4f3ef"
  paper-dark: "#1c1c1b"
  sheet: "#ffffff"
  sheet-dark: "#242423"
  shelf: "#ebe9e2"
  shelf-dark: "#2a2a28"
  step: "#e5e3dd"
  step-dark: "#343430"
  rule: "#7f7b6a"
  rule-dark: "#858278"
  hairline: "#d9d6cc"
  hairline-dark: "#3d3c38"
  ink-inverse: "#1d1d1b"
  ink-inverse-dark: "#0c0c0b"
  practice-amber: "#f8e4b8"
  practice-amber-ink: "#4a3000"
  practice-amber-dark: "#3d2e10"
  practice-amber-ink-dark: "#f6dfa9"
typography:
  headline:
    fontFamily: "Inter"
    fontSize: "26px"
    fontWeight: 600
    lineHeight: 1.2
  headline-facts:
    fontFamily: "Inter"
    fontSize: "18px"
    fontWeight: 400
    fontFeature: "tnum"
  lookup-answer:
    fontFamily: "Inter"
    fontSize: "24px"
    fontWeight: 400
    lineHeight: 1.25
  score-mark:
    fontFamily: "Inter"
    fontSize: "20px"
    fontWeight: 600
    lineHeight: 1.15
  board-number:
    fontFamily: "Inter"
    fontSize: "19px"
    fontWeight: 600
    fontFeature: "tnum"
  title:
    fontFamily: "Inter"
    fontSize: "15px"
    fontWeight: 600
  body:
    fontFamily: "Inter"
    fontSize: "14px"
    fontWeight: 400
  body-small:
    fontFamily: "Inter"
    fontSize: "13px"
    fontWeight: 400
  label:
    fontFamily: "Inter"
    fontSize: "14px"
    fontWeight: 500
  caption:
    fontFamily: "Inter"
    fontSize: "12px"
    fontWeight: 400
  mono:
    fontFamily: "SourceCodePro, monospace"
    fontSize: "14px"
    fontWeight: 400
rounded:
  sm: "4px"
  md: "6px"
spacing:
  xs: "4px"
  sm: "8px"
  md: "12px"
  lg: "16px"
  xl: "24px"
  2xl: "32px"
  3xl: "40px"
  4xl: "48px"
components:
  button-filled:
    backgroundColor: "{colors.primary}"
    textColor: "{colors.on-primary}"
    typography: "{typography.label}"
    rounded: "{rounded.sm}"
    padding: "0 12px"
    height: "36px"
  button-outlined:
    backgroundColor: "{colors.sheet}"
    textColor: "{colors.primary}"
    typography: "{typography.label}"
    rounded: "{rounded.sm}"
    padding: "0 12px"
    height: "36px"
  button-text:
    textColor: "{colors.primary}"
    typography: "{typography.label}"
    rounded: "{rounded.sm}"
    padding: "0 12px"
    height: "36px"
  chip:
    backgroundColor: "{colors.paper}"
    typography: "{typography.label}"
    rounded: "{rounded.sm}"
    padding: "0 4px"
  chip-selected:
    backgroundColor: "{colors.step}"
  segmented:
    backgroundColor: "{colors.paper}"
    rounded: "{rounded.sm}"
    height: "36px"
  segmented-selected:
    backgroundColor: "{colors.step}"
  input:
    backgroundColor: "{colors.sheet}"
    typography: "{typography.body}"
    rounded: "{rounded.md}"
    padding: "8px 12px"
  section-rail-item-selected:
    backgroundColor: "{colors.step}"
    rounded: "{rounded.md}"
    padding: "4px 12px"
  board-row:
    height: "52px"
    padding: "4px 16px"
  score-box:
    backgroundColor: "{colors.paper}"
    typography: "{typography.score-mark}"
    rounded: "{rounded.sm}"
    width: "64px"
    height: "44px"
  score-box-locked:
    backgroundColor: "{colors.shelf}"
  table-header:
    backgroundColor: "{colors.shelf}"
    typography: "{typography.caption}"
  side-panel:
    backgroundColor: "{colors.sheet}"
    width: "360px"
  dock-panel-wide:
    backgroundColor: "{colors.sheet}"
    width: "480px"
  toolbar:
    backgroundColor: "{colors.shelf}"
    padding: "4px 12px"
    height: "48px"
  status-pill:
    backgroundColor: "{colors.step}"
    typography: "{typography.caption}"
    rounded: "{rounded.sm}"
    padding: "4px 8px"
  practice-banner:
    backgroundColor: "{colors.practice-amber}"
    textColor: "{colors.practice-amber-ink}"
    padding: "8px 24px"
---

# Design System: Meow-Chess

## Overview

**Creative North Star: "The Wall Sheet"**

Meow-Chess looks like the paper a tournament director tapes to the wall, set on a warm desk. The page is a warm off-white paper (dark: a near-black warm charcoal), tables sit on white sheets, and everything that matters during a round (board numbers, scores, the round line) is set big enough to read from standing height. Chrome is quiet: a pale shelf toolbar, a horizontal section tab strip, a status bar that states what was saved. One deep blue carries action; everything else is warm grey.

The system is an Operate tool, dense where a TD scans and large where a TD or a player has to read at a glance. Change is instant: no ripples, no fades, no slide-ins. Depth comes from borders and surface steps, never shadows. Work happens in place, in the table or in one docked panel on the right, and every edit applies immediately with undo behind it. Paper is a real output, so the screen borrows paper's habits: tabular figures, ruled rows, plain headings.

Cat personality stops at the welcome-screen logo, desktop app icon and the `.meow` file extension. Nothing inside a workflow is themed.

**Key Characteristics:**
- Warm-paper neutrals with one deep-blue accent; amber reserved for practice mode.
- Instant state changes: zero animation durations, no splash, no chip or checkbox animation.
- Flat: borders and three surface steps carry all depth.
- Big, tabular wall-sheet type on the Rounds view; compact 14px Inter everywhere else; nothing under 12px.
- One right-hand docked panel at a time; the import window is the only modal.
- A 36px control height shared by every button, field and toggle so rows line up.

## Colors

Warm, low-chroma paper greys with a single deep ink-blue for action, defined as explicit light and dark pairs over a seed-derived Material scheme.

### Primary
- **Ledger Blue** (light `primary`, dark `primary-dark`): filled buttons ("Create pairings", Save), text button labels, link text in the status bar, checked checkboxes, and the 2px focused border on text fields and score boxes. It is the seed of the whole scheme. On it, `on-primary` / `on-primary-dark`.

### Secondary
- **Seed Secondary Container** (Material `secondaryContainer`, seed-derived, no override): the "good" StatusPill, the withdrawn-player notice and results from the website. Always with a text label.

### Tertiary
- **Practice Amber** (`practice-amber` on `practice-amber-ink`; dark `practice-amber-dark` on `practice-amber-ink-dark`): only the full-width "Practice copy" banner under the toolbar. It means "this is not a real event" and is used nowhere else.

### Neutral
- **Warm Paper** (`paper` / `paper-dark`): the page and scaffold, unselected chips and segments, editable score boxes.
- **White Sheet** (`sheet` / `sheet-dark`): tables, cards, side and dock panels, input fills, outlined-button fills. The surface things are written on.
- **Shelf** (`shelf` / `shelf-dark`): toolbar, sticky table column header, locked (read-only) score boxes.
- **Step** (`step` / `step-dark`): selection (section rail item, selected chip and segment, the open tool in the top bar), the strip that explains Edit pairings, post notes, neutral StatusPill.
- **Ruling Grey** (`rule` / `rule-dark`): outlines of fields, outlined buttons, chips, segments, checkboxes, score boxes. Chosen for at least 3:1 against every surface.
- **Hairline** (`hairline` / `hairline-dark`): decorative dividers, card and panel borders, board-row rules (at 50%), toolbar and status-bar edges. Never the only edge of an interactive control.
- **Ink Inverse** (`ink-inverse` / `ink-inverse-dark`): inverse surfaces.
- Text uses the seed-derived `onSurface` and `onSurfaceVariant` (muted facts, captions, subtitles). Errors use the seed-derived `error` / `errorContainer`.

### Named Rules
**The One Ink Rule.** Ledger Blue means "act here" or "focus is here". Neutral states are carried by surface steps, not by tinting things blue.

**The Three-to-One Edge Rule.** Every interactive control's edge is Ruling Grey (3:1). Hairline is for decoration only.

**The Amber Means Practice Rule.** Practice Amber is exclusive to the practice-copy banner; never use it for warnings or emphasis.

## Typography

**Body Font:** Inter 4.1 (Regular 400, Medium 500, SemiBold 600, Bold 700), bundled.
**Mono Font:** Source Code Pro Regular, bundled, for US Chess IDs, ratings and key hints.

**Character:** One neutral grotesque at two scales: compact for operating the tool, oversized for the wall sheet. Figures that line up in columns (board numbers, scores, round facts, standings) use tabular figures.

### Hierarchy
- **Headline** (600, 26px, 1.2): the Rounds wall-sheet title ("Round 1 of 3") and the player name in the lookup panel.
- **Headline facts** (400, 18px, tabular, muted): the facts run beside the round title ("All 2 in").
- **Lookup answer** (400, 24px, 1.25): "Board 2 · White vs Jamie Patel", readable by a player facing the screen.
- **Score mark** (600, 20px, 1.15): ½ / 1 / 0 inside score boxes.
- **Board number** (600, 19px, tabular): the first column of every board row.
- **Title** (600, 15px): panel titles, section heads, card heads.
- **Body** (400, 14px): tables, list items, forms. Player names in board rows run at 18px.
- **Body small** (400, 13px, muted): secondary lines, descriptions in panels.
- **Label** (500, 14px): buttons, chips, segments.
- **Caption** (400, 12px): score-box captions (playing / disputed / assumed), status bar, StatusPill, table column headers, rail subtitles.

### Named Rules
**The Twelve Floor Rule.** No text below 12px, anywhere.

**The Tabular Column Rule.** Any number read down a column (board, score, rank, rating) uses tabular figures or Source Code Pro.

## Layout

A desktop workspace: a 48px-minimum top bar holding the editable event name, the page tabs (Players / Pairings / Export) and the tools (Rulings, Check event, Scoreboard, Help, Keyboard, Undo / Redo / History, Theme, Close event). As the window narrows, what gives way first is the words beside Rulings, Check event and Scoreboard, then the words "Close event", then the width kept for the event name; last, the page tabs take a second line. The event name uses up to two lines, with the whole name in its tooltip, and the tabs' start depends only on window and text size, never on the name. A legacy practice banner appears only in existing practice files.

The section strip holds a permanently pinned All sections tab, horizontally scrolling 15px section labels with 12px status subtitles, the outlined set-up actions, and the page's next step (Create pairings or why it waits, or Finish & export) in a place that is always kept between the tabs and the set-up actions, so no tab moves when it changes and those actions keep the right-hand corner. On Players the set-up actions are full buttons, and Create pairings stands beside them, exactly as on Pairings, while round 1 of the section shown (of any section, under All sections) can be paired. The section tabs come first there: it shows only where every tab fits beside it, so it takes no room from them and nothing moves as it comes and goes. On Pairings the set-up actions fold into one **Sections** menu when room is short. When the tabs would get under 400px, the next step takes a reserved line of its own under the strip. Export has no strip. Selected tabs use a neutral surface and bottom rule. Right-click a section tab for printing, rename/settings, combine, and delete (unplayed sections only); player actions live on the player. Right-click a player (or press the Menu key or Shift+F10 on a focused row) for Byes…, Move… and the status action; right-clicking one of several ticked players offers "Move N players to" with each section listed, and the status action for all of them. The status action is one slot decided by state, never a disabled button: **Remove from event** until the player's section is paired (also the Delete key on a focused row), **Withdraw** after, and **Reinstate** for withdrawn players. It applies at once on the card, the row menu and the selection panel alike. There is one Move action: moving in or out of a full, unpaired quad asks which player in the destination exchanges places, so a quad always keeps four; a round robin may optionally exchange; a Swiss simply moves. Context menus open instantly; tabs have no visible Actions button. **New section** (outlined, beside the tabs; also a "New section…" chip among the Move to section chips for ticked players) is the only way to make sections. It opens the New section panel in the Players view's right-hand column: **Format** (Quads / Swiss / Round robin), name, rounds and time control, **Who goes in** (a ruled radio group with counts: Ticked players, Everyone not in a section, Everyone not yet paired, No one yet; defaulting to ticked, then unassigned, then empty), Games per round and Rated by, the closed groups of rarer settings, then **Goes in**, which lists every player under the section they will land in, with "from Quad 2" for anyone moving. Ticking rows while it is open updates the list; players in sections that have started are never taken. Sections emptied by it are removed. The filled button names the outcome ("Create section with 4 players", "Create 3 sections", "Create empty section"). Create pairings is one global action for all ready sections; side-game sections offer Pair a side game there. The main view, optional right-hand dock, and saved-status bar complete the workspace.

Spacing snaps to 4 / 8 / 12 / 16 / 24, with 32 / 40 / 48 for larger separations. The page gutter is 16px (`pageGutter`), and words inside tabs, buttons and tables start 12px further in; the round header pads 16px top and 8px bottom inside it. Board rows are 52px minimum with 16px horizontal padding; score boxes 64px wide. Side panels end at the gutter.

When the window is narrower than the table plus a panel, the content scrolls horizontally rather than squeezing columns. The toolbar grows with large text instead of clipping.

### Named Rules
**The One Dock Rule.** At most one contextual panel is open on the right at a time, including player details, history, event details, lookup and print. Every tool uses the same reserved 360px column, capped at 48% of available workspace width. The column stays reserved when closed, so opening, closing or replacing a panel does not move the table. Opening another replaces it; asking for the same one again closes it; Esc closes it.

## Elevation & Depth

The system is flat. There are no shadows: cards and dialogs set elevation 0, and panels are bordered sheets. Depth is three surface steps (paper, shelf, step) plus the white sheet, separated by hairline or ruling-grey borders. Selection is a surface step; focus is a ring.

### Named Rules
**The Border, Not Shadow Rule.** If something needs to stand apart, give it a sheet surface and a hairline border. Never a shadow.

## Shapes

Small, tight corners. Buttons, chips, segmented buttons, score boxes, StatusPill, banners and cards use 4px; text fields and section rail items use 6px; the checkbox's inner box is 2px. Side panels are square-cornered bordered rectangles. Rows are ruled, not boxed.

## Components

### Buttons
Plain and immediate.
- **Shape:** gently squared (4px), 36px tall, 12px horizontal padding, Inter Medium 14px.
- **Filled:** Ledger Blue with white label. At most one per region, and only for the action that commits or moves the day forward: Create pairings / Pair a side game, Finish & export and Generate DBF files on a page; Save, Add, Move, Import N players, Create section, Print in a panel or window. The Players page itself has no filled button; Create pairings in the section strip above it is the strip's.
- **Outlined:** white sheet fill, Ruling Grey border, ink (`onSurface`) label. Everything else: toolbar actions (Add player, Refresh from USCF, Player tools, New section), Cancel, and acknowledgements (Done, Done correcting, Done editing, Refresh preview), which never take the blue.
- **Text / Icon:** no fill; toolbar icons and inline actions.
- **Tinted:** an outlined button on the seed `secondaryContainer` with an ink label and a leading 18px icon. One use: **Website results** on the Pairings toolbar, shown only when the event's players came from a club website (a Boylston address) and results are not yet being taken, because missing it means typing a round the website already has. Once on, it takes the Step surface and a ticked cloud (a crossed cloud while the page cannot be read) and the strip above the boards carries the tint. The label never changes, so nothing beside it moves. Not a second filled button, and not for anything that is merely useful.
- **Hover / Focus:** colour changes instantly (zero animation, no ripple). Keyboard focus draws a 2px ring in `onSurface` (dark on light paper, light on dark), so it shows on filled buttons too.

### View tabs
Player lookup opens anywhere with Ctrl+L; Players has only its search box, so the two are not confused. Shortcut reference lives behind the keyboard icon. Pairings shows only the result keys, in the one line under the boards. Undo and Redo use straight arrows with action names in accessible tooltips.
The toolbar's Players / Rounds / Reports switch. The selected tab inverts: `onSurface` fill with `surface` text. Unselected tabs are plain text.

### Chips and Segmented buttons
- **Style:** paper fill, Ruling Grey border, 4px corners, no checkmark (so picking one never shifts its neighbours).
- **State:** selected is the Step surface; focus is the 2px `onSurface` ring. No animation.

### Menus and selects
Every choice list is a **PlainSelect**: a labelled field (36px, the same outline as a text field) whose list opens instantly directly below it, at least as wide as the field, on a white sheet with a Ruling Grey border and no shadow. Rows are 32px with a check beside the current choice; the highlighted row (Step) is the keyboard focus. Enter, Space or Down opens it, arrows move, Enter picks, Esc closes. The field never disappears under its own list. Toolbar menus (Player tools) and right-click menus use the same flat sheet and open at once. Material's animated dropdown is not used.

### Import window
Importing a file or pasted rows is the one task that opens a window over the workspace, because it needs the full width and nothing else should change while it is open. It opens instantly over a 32% black scrim: a white sheet, Ruling Grey border, 4px corners, no shadow, up to 1120 by 780. A Shelf band holds one line when the separator was detected: First row is column names, then "Separated by tab · Change". Change opens the text-import options under that line (Separated by: Comma, Tab, Semicolon, Space, Other with any characters; Text in quotes: Double / Single / None; Merge repeated separators), with the detected separator noted. With none detected they are open from the start. Below, every row of the file sits in a grid: a compact select above each column chooses the field it fills (choosing a field already used moves it; Name and First/Last name replace each other), unused columns sit on Paper in muted text, and a Status column says New player, Already in the event, or the problem in `error` with an icon. A filter shows only rows that need attention. The footer states the counts, the explicit "Leave out those rows" checkbox, Cancel and Import N players. Esc or Close cancels without changing anything. In a short window everything above the footer scrolls together.

### Inputs / Fields
- Empty fields have labels and no example placeholders. Saved values and drafts are restored. Searches use one shared field labelled **Search**: 200px wide (220px on the roster), as tall as the buttons beside it (36px, more only where larger text needs it), with the clear button's slot always reserved so typing never resizes the box or nudges its neighbours.
- **Style:** white sheet fill, Ruling Grey border, 6px corners, 8px by 12px padding, dense.
- **Focus:** 2px Ledger Blue border.
- **Error:** the problem stays beside the field in the panel, never in a dialog.

### Checkbox (PlainCheckbox)
24px target, 18px box with 2px corners. Unchecked is a Ruling Grey outline; checked or mixed is a Ledger Blue fill with a white check or dash. Flips instantly; focus is a 2px `onSurface` ring with 4px corners.

### Score box (signature)
The heart of the Rounds wall sheet: a 64px by 44px box at each end of a board row holding the result mark (20px SemiBold). Editable boxes are paper with a Ruling Grey border; read-only boxes are Shelf. Focus is a 2px Ledger Blue border. A 12px caption appears for playing, disputed or assumed; disputed marks and captions turn `error`, assumed marks go muted. Unplayed games use the US Chess letters: X for a forfeit win and F for a forfeit (no-show); F typed on a player marks them absent, and F on both players is a double forfeit. Crosstable byes read B--- (full), H--- (half) and U--- (zero). Keys commit immediately and advance.

A waiting box is Paper with a Ruling Grey edge and its board number in SemiBold ink; an entered box has no fill and a hairline edge, with the number muted, so what is missing stands out. That hairline is the one exception to the Three-to-One Edge Rule, because the mark itself identifies the box.

### Board row and table
52px ruled rows (hairline at 50%), 19px tabular board number, white on the left and black on the right, row menu at the end. The column header is sticky, on Shelf, 12px. Standings mark shared ranks "T-2". A crosstable short of room keeps # and drops Rank, because its cells name opponents by number.

Under the last board is one line on Shelf: the result keys while results can be typed, **All results entered** in their place once every result is in, and nothing in a read-only round or before pairing. It keeps one height, so typing moves nothing. The cursor rests on that status after the last result and, as the one exception to the focus ring, draws none: there is nothing to press. Which box is being entered is shown by its ring and said in words to screen readers only. Where the boards and the crosstable share one scrolling page, the line stays in sight at the foot of the page while there are boards below it and leaves with them, so it never lies over the crosstable.

### Attention marks
Something in a table row worth a second look is one 16px circled-exclamation icon in the attention colour, in a 20px box directly after what it flags: the end of the name cell for a player outside the section's rating range, after the change for a rating that moved more than 50 points or is a first rating. No words sit beside the icon, because a row's words truncate; and no cell is filled for emphasis, because a filled cell reads as a ticked row. Hovering the mark tints its box and shows the reason at once, with no tooltip delay. The reason is always on screen in words as well: the review panel lists **Large rating changes (N)** under a line stating the 50-point rule, and the player's card states a range problem with its Move and Allow actions.

Until a section is paired, the entrants its rating range or the play-up rule puts elsewhere are listed last, under a bar: Shelf surface, Ruling Grey top edge, the icon, **Outside the rating range (N)**, then the rule in muted words ("Playing up into Open takes 1600 or more. Unrated players may enter."). Its tick box selects them all, so one Move puts them in the right section. An unrated player the rule admits stays above the bar; an allowed exception returns to the list. The bar wraps and never truncates. Once the section is paired the rows keep pairing order and only the marks remain.

### Round header
Round title with muted tabular facts and, when there is more than one round, the round chips (1, 2, 3, All) all on one line. The title, the read-only status and the chips each occupy a band one control tall, so the title stays level with the Crosstable title even when the chips wrap. Pane headings are at least one control tall, so a section with round chips and one without (a quad beside a Swiss) start their tables at the same height. Each heading's first line is pinned to a top band one control tall, so when round chips wrap on a narrow pane, the Crosstable title and the round title still share one horizontal axis. Before round 1 the heading reads "Round 1 of N · Not paired yet" and the toolbar stays in place with its filters disabled. The nav row reserves the Create pairings button's height whether or not it is shown.

### Unpaired board sheet
Before pairings exist, the boards pane shows the empty sheet itself rather than an empty-state message: the column header and one blank row per board the section will need (plus a blank Bye row for an odd count), with inert Shelf score boxes. Posting fills the same rows, so nothing moves.

Byes are listed after the boards. The score column carries the points; a pairing-allocated bye shows only the name, and other byes add a short muted reason ("requested bye", "withdrawn").

### Banners
Strips with an icon and words, 4px corners, for states that need a sentence: editing pairings (Step with ordinary ink, swap icon; over the boards toolbar, whose room it takes), quad schedule problems (errorContainer), post notes (Step, info icon). On Pairings they sit inside the boards pane above the boards table, never in the heading or toolbar rows the two panes share, so the crosstable beside them never moves. An earlier round is not a banner: the round heading carries a lock icon and "Read-only" (bold "Read-only · choose Correct a result to change it" after a key is typed into a locked box; "Correcting · review each change before saving" in `error` while correcting), and the boards toolbar swaps Edit pairings for **Correct a result** / **Done correcting**. The round chips are the way back to the current round.

### Side panel and Dock
White sheet, hairline border, square corners, title row (15px SemiBold) with a close button; Esc closes. The title starts with the kind of panel ("Prizes · Open"), so a long section name never hides it. A panel whose changes save at once says so in its footer and has only Done, never Save. Print holds what is on the sheet and its paper, then Print, Save PDF and More, then the preview; notices lie over the preview and saved paths under it. 360px for details and short forms; 480px for print and the player lookup, whose answer runs at 26px / 24px so it reads from standing height.

### Player card
The player panel leads with what TDs decide mid-event: a muted facts line (section · rating, plus a Withdrawn StatusPill) and outlined status (**Remove from event** before the section is paired, then **Withdraw after round N**; **Reinstate** when withdrawn) and **Move…** buttons. Move… opens the move form in place under those buttons on a Shelf inset (Move to, Swap with when a quad needs it, Reason once play has started, then Move / Cancel); there is no Section group. Identity fields (Full name, US Chess ID, Rating, State) stay open, all the same 36px-class field height; the ID field carries no inline icon, and Find by name / Check ID sit under it as outlined buttons. Check ID never saves anything: it shows the US Chess record on a Shelf inset, a bold verdict line ("ID 12345678 is Alex Chen", or in `error` "…belongs to Someone Else, not Alex Chen" with name matches offered below) over a label/value table of State, Regular, Quick, Blitz, Expires and Supplement. Status lines in this area never end in a period. Everything else is a DisclosureGroup: a hairline-ruled header row with a chevron, the 15px title and, when closed, its value as a 13px muted summary at the right edge ("R3 ½", "Not checked", "Lee / Patel"). Groups open and close instantly; a TD's choice is remembered across players. Byes opens by default in a Swiss; US Chess opens itself for a membership warning or a lookup; a report fix opens the group holding its field. Groups: Byes (hidden for a withdrawn player), US Chess, Pairing requests, Team, Notes. Groups carry no explanatory sentences; labels do the work. US Chess is a label/value table at one 13px size (Expires, coloured only when it needs attention, with its warning word; Checked; Supplement or Registration rating, then the rating not in use: Entered, or US Chess with its date), an outlined Refresh from US Chess button, and the Name on rating report field. Save and Discard draft sit in the panel footer whenever a field is edited. Adding a player shows only Name, US Chess ID, Rating and Section, with the rest under More details.

### Bye grid
A compact table: a 12px muted "Round" header row with the unpaired round numbers across, then rows 0 pt, ½ pt, 1 pt (in that order) of 32px cells. Empty cells are outlined; a chosen cell fills with `onSurface` and shows its points in `surface` (13px SemiBold); choosing it again clears it. Hover is the Step surface; focus is the 2px ring outside the cell. Cells grow with text scale and the table scrolls sideways if rounds run past the panel.

### History
The History dock is a single timeline rail, newest first. Each row leads with what happened in TD words (a result reads "Alex Chen – Jamie Patel  0–1", with section, round and board beneath in 12px muted); the time shows only where it changes. The current state carries a **Now** StatusPill and a ringed dot; undone steps carry **Undone** and a hollow dot; undone work that was replaced hangs on a second rail in a collapsible group. Selection is the Step surface. Selecting a row expands it inline: any warning first, then the actions, then the details, with "At this point" folded. The whole step scrolls into view, so the button to press is in sight. No transaction numbers or graph vocabulary appear.

### Result correction
A docked panel, never a dialog. Results are a ruled radio group named for the players, with key hints at the right edge and the recorded result marked by a StatusPill. The score change sits on a Paper inset in tabular figures. Later paired rounds get a second radio group. The note is optional. Save explains in words why it is unavailable. After saving, the panel confirms the change with Undo and Done.

### Selectable text
The workspace and welcome screen sit in one selection area: any name, ID, score or message can be dragged over and copied (Ctrl+C), the same as on paper. Buttons, rows and score boxes keep their own clicks and keys.

### Status bar and messages
The bottom bar states the save in words ("Event saved 23:39"), at 12px muted. A failed backup or a moved, unreachable or overwritten file shows there as a filled `error` strip with its buttons, for as long as it lasts, so the page never moves. Successful actions use quiet inline text beside the affected content or control, without overlays or timeouts. File confirmations include a selectable path; report status distinguishes the exported revision from newer changes. New things appear in the right-hand column, never above a table: the USCF rating review, bulk actions for ticked players (ticked rows sit on the Step surface; Shift-click ticks a range; destination chips show each section's player count), and confirmations of imports, rating updates, moves, removals and withdrawals, with a note when an unpaired quad is left with other than four players (a check line with Undo and Done, as in result correction). Undo is offered only while the confirmed change is still the latest; otherwise the panel points to History. Skip redundant confirmations when the updated content is sufficient. Withdrawal actions belong beside forfeiting players and remain available while relevant. Undo stays in the toolbar and History. SnackBars are reserved for errors: persistent red, with an icon, copy action and close button, and no timeout. All changes appear without animation.

### StatusPill and EmptyState
StatusPill: 12px text, 4px by 8px padding, 4px corners, Step (neutral) or secondaryContainer (good), always a word, never a dot. EmptyState: centred 40px muted icon, title, body, optional action, max 440px wide. An event with nobody in it is not centred: Players ("Add your players") and Pairings ("No players yet") both start at the page gutter, 16px down, with the 20px SemiBold title.

## Do's and Don'ts

### Do:
- **Do** put edits inline or in the single right-hand docked panel, apply them immediately, and offer Undo instead of a confirmation.
- **Do** keep every control at the 36px control height with a 3:1 Ruling Grey edge.
- **Do** show keyboard focus with the 2px ring (`onSurface` on buttons, chips and checkboxes; Ledger Blue on text fields and score boxes).
- **Do** pair every status colour with a word or icon: banners name their state, pills carry text, disputed scores carry a caption.
- **Do** use tabular figures for anything read down a column, and Source Code Pro for IDs and ratings.
- **Do** use the TD's words: Post a round, wall sheet, pairing number, house player, bye, withdraw; Share online for the network action.
- **Do** separate surfaces with borders and surface steps (paper, shelf, step, white sheet).

### Don't:
- **Don't** open modal dialogs or pop-ups for edits, confirmations or previews. The import window, native OS file pickers and persistent error SnackBars are the only exceptions.
- **Don't** fill a button blue unless it commits the panel's work or is the day's next step; never for Done or other acknowledgements.
- **Don't** put information only in a hover or tooltip; it must be on screen or reachable by keyboard.
- **Don't** convey status by colour alone.
- **Don't** say "publish"; a round is Posted.
- **Don't** add cat personality to workflows, results, pairings, errors or empty states; the logo and `.meow` are the brand's cat moments.
- **Don't** animate: no ripples, fades, slides, scale-ins or confetti. State changes are instant.
- **Don't** use shadows or elevation.
- **Don't** set text below 12px.
- **Don't** use Practice Amber for anything but the practice-copy banner.

The older "V2 dark tokens" in `docs/TD_EXPERIENCE.md` are superseded by this file.

### Interrupted work and output scope

Forms keep partial and invalid input as local drafts, separate from audited event revisions. Save/Add applies the form; Close/Escape preserves it; Discard draft restores the committed record. A failed draft write is visible and retryable. The event save indicator never promises draft durability. Results restore the last board, side, search and scroll per section; historical rounds reopen read-only and newly posted rounds reset the view.

Print previews name their sections and rounds (per section when they differ), never internal revision numbers. They retain their scope while refreshed; event changes disable printing until the TD refreshes or explicitly chooses the older revision. Prize-class filters carry into printed standings. Report blockers link to their repair fields, and the finish-event checklist distinguishes exported revisions, backups and manually recorded submission notes from external acceptance.

### Reviewed external changes

Website imports, rating updates and player transfers once play has started use explicit confirmation in the dock or the selection panel: a website import states its counts and takes one press, and a change to an existing player is ticked by the TD. Existing-player website changes start unchecked; missing website entries stay local. Registration ratings are labelled self-reported. Help opens searchable offline articles in the same dock, with contextual pairing explanations. These deliberate confirmation steps supersede the general immediate-edit guidance for these workflows.

### Import, Set up and notes (November 21 update)

The day runs in one order: import, set up, notes and byes, Create pairings,
then changes. Each step is one docked panel and hands on to the next.

**Add from URL / Refresh from URL** shows the URL field and Fetch players,
then a count ("16 players" at 22px, tabular), the sections the list names
with their sizes, and one filled button in the footer named for what it does
("Add 16 players", "Add 3 and update 2", "Update 2 players"). An import never
asks for rounds and never lists every player with a checkbox. Only rows that
need a decision appear, under plain bold headings: Left out, Not added,
Added without a section, Changed on the website (PlainCheckbox rows, unticked
by default, with the difference beneath in 13px muted) and No longer on the
website. **All N new entries** is a closed DisclosureGroup of one-line rows.
Fetch ratings from US Chess is a checkbox above the button.

**Set up** (outlined, beside New section; opens by itself after an import
that started sections) is the tournament in one panel, read top to bottom in
a fixed order so nothing moves when something is resolved.

First the three things every section shares, in the order an event page
states them: Time control with **Rounds** beside it, then **Play up within**
(suffix "points") with what it comes to in 13px muted beside it ("Open:
1600 and over"), dropping beneath when several sections or long names would
not fit. The event's Rounds field fills every section as it is
typed, shows their number while they agree and reads "Varies" when they
differ; it is absent when only one section takes rounds. Under the fields
one muted line with a check says "Matches the event page"; when the fields
differ it names the page's values in ink ("Event page: 4 rounds · G/60 d5 ·
play up within 200", breaking only between facts) over an outlined Use these.

**Sections** is a table whose heading is its header row: the 15px title at
the left, 12px muted Format and Rounds captions over their columns (132px
and 76px, the same Rounds column as the event's field, so the numbers stack).
Each section is a hairline-ruled row: its name (SemiBold) against a
label-less Format select and Rounds field (a name that would need more than
two lines there, or break a word, takes the line above and the fields keep
their columns), then one 13px muted line with its
size and rating range ("8 players · under 1800"). Fields in the table carry
no floating label; the caption names them once. Combine belongs to no one
row, so its entry here is a single 13px **Combine sections…** text button
under the table, its label starting on the column edge, shown whenever there
are two or more sections. A small section is not marked in the table: before
round 1 the line beside Create pairings leads with an 18px caution triangle
in the attention colour and the reason in ink ("U1800 has 4 players for 5
rounds, so some will meet twice."), left-aligned from the mark, two lines at
most with the whole text on hover. It shares the slot already reserved for
why pairings are held back, so nothing moves, and it never disables the
button.
A bad value is named in `error` directly under the row's fields. At large
text (above 130%) the fixed columns would clip, so the captions go and each
section stacks: its name, then labelled Format and Rounds fields beneath. "A section is not paired until its
rounds are set." is said once under the table, never per row.

**Players to check** comes last: each entrant a rating cap or the play-up
rule puts elsewhere is a ruled item with the name, the reason in 13px muted,
and two outlined buttons that apply at once (Move to U1800, Keep in Open).
Because the list sits below the table, the section's own row counts them
after its facts, with an icon and words in attention colour ("1 to check"),
on the same line while it fits and on its own line when it does not.

"Not saved yet" sits in the footer above Save, not at the top of the form,
so the first keystroke never pushes the fields down. The footer holds Save
and Discard draft while edited; otherwise the next step (Review N
registration notes, filled) and Done.

A section whose rounds are not known is never paired. Create pairings says
"Open has no rounds set." and offers **Set up sections** in its place
(filled when nothing else can be paired, outlined beside Create pairings).

**Registration notes** lists each waiting note under the player's name,
section and rating, with the bye grid and an outlined **Dealt with**. Notes
are never interpreted. Dealt-with notes fold into a closed group with Reopen.

**Combine** ("Combine sections", never "Combine U1800") belongs to no one
section: the tab or row it is opened from is one of the sections to combine,
not the one that moves. With two sections the panel is a single choice under
a 12px muted **Which way** caption: one radio per outcome, titled as the
whole sentence ("U1800 into Open", "Open into U1800"), with a muted line
under it giving what everyone then plays under ("Open has 12 players · Swiss
· 4 rounds · any rating") and, when it applies, how many fall outside that
range. The way whose rating range takes the most players is selected to
start with, then the larger section. With three or more sections a
**Sections to combine** checklist comes first (the opening section ticked);
until two are ticked a muted line asks for another and no direction is
shown. Muted sentences then say what will happen. The Reason field appears
only once games have been played, and its draft note sits above the button
so typing never pushes the form down. The filled button names the outcome
("Combine into Open · 16 players"). Pairings nobody has played are discarded
and made again.

### Players and Pairings workflow (October 3 update)

The top navigation separates **Players**, **Pairings**, and **Reports**, retaining
the selected section. Players is the roster setup view: names, ratings, USCF
expiry, registration edits, and section assignment. An empty roster leads with
**Add from URL**, then file import, paste, and one player. Once players exist, the
toolbar shows **Add player** and **Refresh from USCF** (ratings and membership
expiry in one pass); the compact **Player tools** menu holds Refresh from URL,
import/paste, and optional rating estimates and IDs. These actions do not live in the global
toolbar. **Print player list** is in Player tools and in each tab's menu. Players has no round columns, scores or standings.

Pairings owns creating rounds, editing boards, entering results, and the
two always-visible tables. Both tables use the Players table's compact
14px type, 32px minimum rows, and 24px score fields. From 1240px of page width, equal compact panes
share heading and toolbar rows so their table headers align even when controls
wrap. The panes sit either side of a 32px gap with a centred hairline (64px between the tables; 48px on a laptop), and the right-hand editor column stays reserved.
From 980px, as on a 1366px laptop, the boards take 57% and the crosstable the
rest, showing the latest rounds and Pts with arrows to the others. Narrower pages
stack boards above the crosstable in one vertically scrolling page, with column
heads and the result keys kept in sight. Only a typed result scrolls ahead to
the next boards; anything else scrolls only to bring a cut-off box into view.
There are no view-toggle chips. Missing only is an event-wide saved preference
that carries across sections. Print packet always opens the preview. Selected
sections omit redundant in-table section summaries; All sections keeps names only.
On Players too a selected section has no group row, and the box that ticks its
players is in the column heads; All sections keeps its group rows.
Result counts explicitly say “1 of 2 results in”.
The crosstable shows rank, rounds, and points;
prize filters, BH/SB columns, and a permanent result-key legend are omitted.
Membership and optional rating estimates remain in Players. The roster keeps
Name, Rating and USCF expiry in a compact, content-width table instead of
stretching the name column across the window. Optional columns extend the table;
both tables scroll when necessary. The same right-hand details column remains
reserved while closed so opening a player card never reflows the table; it does
not hold a duplicate pairings list.

Pairings are created in one step for all ready sections; waiting sections keep
their games. Setup quad previews are read-only. Move and Withdraw remain
explicit roster actions. Result entry is typing only: 1/W wins, 0/L loses, and D
draws. Score cells display 1, 0 or ½ and update the opponent atomically. Crosstable
rows stay in place during entry. Corrections to dependent rounds retain their
review. Printer icons use the last selected printer, with a picker on first use
and preview/settings still available.

### Export view (October 5 update)

Export is only the US Chess rating report, which always covers every
section, so the section strip is hidden there. The header states readiness
("6 problems to fix before generating" or "Ready to generate · 2 sections")
beside the one filled action, Generate DBF files, with the saved path and
revision below it. A Problem / Fix table lists blocking checks with their
repair links in the Fix column (per-player links wrap under the problem). The
heading and the link name the place, so the words say only what is wrong ("City
is empty"), and what one action settles for everybody has one link;
optional advice folds into an "Optional" group row with its bulk state
actions. An overview stays above the page: one outlined button per job with its status,
which goes to it. Problems are grouped under the place that fixes them, and each
link names its field. Report details is a label/value table holding the event facts
(Edit event details opens the dock) and the inline site and event-type
fields. "Sections in the report" is a table of players, reported rounds,
time control and rating system. Backup state and submission notes close the
page. Standings, crosstables and their CSV/text copies live in the standings
print panel (Standings / Crosstable switch), not on Export.

### Start screen (December 23 update)

The start actions sit under the wordmark, beside the logo, in room that is
always kept (160px, or 210px when the form's fields stack), so recent events
begin on the first screen of a laptop. The new-event form, the duplicate form
and any error use that same room; nothing else on the page moves. With less
than about 400px beside the logo, scaled with the text, the actions go under it.
Recent events are one bordered sheet with hairline rules and rows about 51px
tall: the name at 15px SemiBold over one 13px muted line that never wraps.
