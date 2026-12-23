import 'dart:convert';
import '../infrastructure/artifact_save.dart';
import '../infrastructure/scoreboard.dart' show openInBrowser;
import 'package:flutter/material.dart';
import '../infrastructure/diagnostic_log.dart';
import '../application/diagnostics.dart';
import '../application/failures.dart';
import '../application/tournament_controller.dart';
import 'fide_mode.dart';
import 'pane_controls.dart';
import 'rating_settings.dart';
import 'side_panel.dart';
import 'theme.dart';

class HelpArticle {
  const HelpArticle(this.id, this.title, this.summary, this.sections);
  final String id, title, summary;
  final List<(String, String)> sections;

  /// Every word of [query] appears somewhere in the article, in any order.
  /// Directors still say USCF, so an article about US Chess answers to it.
  bool matches(String query) {
    var text =
        '$title $summary ${sections.map((s) => '${s.$1} ${s.$2}').join(' ')}'
            .toLowerCase();
    if (text.contains('us chess')) text = '$text uscf';
    return query
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .every(text.contains);
  }
}

/// Offline, searchable articles. Add an entry here to extend Help.
const helpArticles = [
  HelpArticle(
    'quads',
    'How quads are paired',
    'Four players, three rounds, one game against each opponent.',
    [
      (
        'Making the groups',
        'Make quads sorts active players by their pairing rating, highest first, and groups nearby ratings together. Equal ratings are ordered by name, then entry ID. If the total is not divisible by four, the last five, six or seven players form a Bottom Swiss. Review ratings and section assignments before posting.',
      ),
      (
        'The three-round schedule',
        'Within each quad, players are numbered 1–4 in section order. White is listed first:\n\nRound 1: 1–4 and 2–3\nRound 2: 3–1 and 4–2\nRound 3: 1 versus 2 and 3 versus 4; colors by lot.\n\nEvery player has one White and one Black after rounds 1 and 2. Scores do not change the remaining opponents.',
      ),
      (
        'Why did I get an extra Black?',
        'Three games cannot split evenly between two colors. In the last round, each pairing gets its colors by lot. Everyone finishes with either two Whites and one Black, or one White and two Blacks. A repeated color in round 3 is normal; it is not a penalty for a result or rating.',
      ),
      (
        'When is the color lot decided?',
        'Meow-Chess derives the two final-round color choices from the randomly generated section ID. The choice is stable: previewing again, reopening the event or posting a round does not redraw it. Each posted quad round records the color lot in its notes.',
      ),
      (
        'Edit opponents and colors',
        'Choose Edit quad pairings beside New section (on Pairings, under Sections when room is short), then select the quad. Each round shows White and Black on both boards. Choose a player to exchange places in that round, or choose Flip colors. When changing opponents, adjust the other unplayed round too so everyone meets once. Save pairings updates posted games, future pairings and printed sheets together. Reprint sheets already handed out. Rounds with results, a start marker or pairing assumptions are locked; other rounds remain editable. Undo restores the previous schedule.',
      ),
      (
        'Changing a quad',
        'Before posting, open a player, choose Move… and the destination section, and optionally choose a player to swap with. Confirm the move or swap. A swap keeps both quads at four players. A quad that has a different number of players at its first pairing runs as a small Swiss. Once rounds are posted, a roster swap cannot rewrite them.',
      ),
      (
        'Related reading',
        'SwissSys documents rating-order, random and manual lot numbers for round robins. This article describes Meow-Chess’s quad schedule.\n\nSwissSys: Lot Numbers — Round Robin Tournaments\nhttps://docs.chessroster.com/swisssys/app-docs/user-guide/tournaments/lot-numbers-round-robin-tournaments/',
      ),
    ],
  ),
  HelpArticle(
    'swiss',
    'How Swiss pairings work',
    'Players meet opponents with similar scores, without playing everyone.',
    [
      (
        'A new round each time',
        'Meow-Chess orders available players by score and then pairing rating, and searches for pairings within or near those score groups. It avoids repeat opponents and respects explicit do-not-pair requests. It tries to balance colors first, then alternate them.',
      ),
      (
        'Odd numbers and missing results',
        'An odd field needs an allocated bye. The app tries to avoid giving a player a second allocated bye. Resolve missing results, or record a director-approved temporary pairing treatment, before posting the next round.',
      ),
      (
        'Requested byes and withdrawals',
        'Right-click a player and choose Byes…, or open the player. Under Byes, choose the round in the ½ pt, 0 pt or 1 pt row; choose it again to clear. A player leaving after a later round can take zero-point byes for the rounds they will miss. Withdraw, at the top of the player’s card, takes effect from the next unpaired round; Reinstate brings them back. In a Swiss, while the round just paired has not started, the card also offers to unpair it and give the bye, or to unpair it and reinstate the player; create pairings again afterwards.',
      ),
    ],
  ),
  HelpArticle(
    'fide',
    'FIDE-rated sections',
    'Rate a section by FIDE, alone or with US Chess, and make its FIDE report.',
    [
      (
        'Choose how a section is rated',
        'Open the section\'s settings and set Rated by: US Chess, US Chess and FIDE, FIDE only, or Not rated. FIDE rates Swiss, round-robin and quad sections, and registers each section as its own tournament. The time control decides FIDE\'s list: standard from 60 minutes per player for 60 moves, rapid above 10 and under 60, blitz above 3 up to 10. A delay counts as an increment.',
      ),
      (
        'How a FIDE Swiss is paired',
        'A FIDE-rated Swiss is paired by the FIDE Dutch system (C.04.3, the rules in force since 1 February 2026) using BBP Pairings, the engine SwissSys uses for its FIDE pairings. Pairing numbers come from FIDE ratings, then title, then name; in a dual-rated section a player FIDE has not rated is ranked by their US Chess rating (Pairing rules → Pairing numbers by). Requested byes and do-not-pair requests carry over. The choice is made before round 1, because it changes the pairing system.',
      ),
      (
        'Acceleration and the bye\'s value',
        'Pairing rules offers the Baku acceleration (C.04.7), FIDE\'s only one: the top half of the field, rounded up to an even number, pairs with a virtual point in the first rounds and half a point in the next, so leaders meet sooner. The same group holds after late entries. Pairing-allocated bye scores sets what the odd player out receives: a win (the default), a draw or nothing. Both are announced before round 1 and fixed once the section is paired.',
      ),
      (
        'Unusual results, adjourned games and byes',
        'Correct a result offers ½–0, 0–½ and a played 0–0 in sections US Chess does not rate, and marks a game that lasted less than one move: its result stands, FIDE does not rate it. An adjourned game (Still playing) counts as a draw for the next pairing only; enter its result before pairing the round after. A full-point bye is allowed but FIDE deprecates it, and the player panel says so. Do-not-pair requests from round 3 on are noted in the pairing explanation.',
      ),
      (
        'FIDE identity',
        'Each player in a FIDE-rated section needs a FIDE ID; the player panel\'s FIDE group holds it with the standard, rapid and blitz ratings, title, federation, birth date and sex. Checking a player with US Chess offers the FIDE ID US Chess has on file. Player tools → FIDE ratings downloads FIDE\'s monthly rating list (or uses a list ZIP you already have) and fills ratings, titles, federations and birth years by FIDE ID, reviewed before they apply. Find on the FIDE list in a player\'s FIDE group searches it by name.',
      ),
      (
        'Tie-breaks',
        'FIDE-rated sections rank ties by FIDE tie-breaks (C.07, 2026). C.07 sets no default, so Meow-Chess starts from Buchholz Cut-1, Buchholz, Sonneborn–Berger, direct encounter and wins for a Swiss, and direct encounter, wins, Sonneborn–Berger and Koya for a round robin. Change the order in Event details → Standings → Tie-breaks before round 1. Byes, forfeits and withdrawals count as Article 16 says.',
      ),
      (
        'The FIDE report',
        'Export shows the FIDE rating report below the US Chess one, with what still needs fixing. Generate TRF files writes one TRF-2026 file per FIDE-rated section, the format FIDE\'s rating server reads. Event details → FIDE holds the chief arbiter, deputies and federation. In the United States, US Chess takes FIDE-rated events only as the file of a FIDE-endorsed pairing program, not as TRF. Meow-Chess is not endorsed. SwissSys, for one, can open a TRF file.',
      ),
      (
        'Import a TRF file',
        'Import FIDE report, on the start screen, makes a new event from a TRF file (TRF26, TRF16 or TRF06, as other pairing programs write them): players with their FIDE data, every round with its games, forfeits and byes, the tie-break order, the bye\'s value and the Baku acceleration. Absences announced for later rounds become requested byes, so a tournament begun elsewhere can be paired on here. Anything the file holds that Meow-Chess cannot keep is listed in the event\'s notes.',
      ),
      (
        'Check a tournament, or simulate one',
        'The FIDE tools run from a terminal. meow_chess -check FILE.trf rebuilds the tournament in a TRF, pairs every round again with the FIDE Dutch engine, ranks the standings by the file\'s tie-breaks and lists every difference (--inputs DIR also saves what the engine read for each round). meow_chess -generate --output FILE simulates FIDE Swiss tournaments with results drawn from the FIDE rating table, with options for byes, forfeits, withdrawals, late entries, the Baku acceleration and the bye\'s value. meow_chess -pair FILE pairs the next round of a TRF. meow_chess -help lists every option.',
      ),
    ],
  ),
  HelpArticle(
    'why',
    'Why was I paired this way?',
    'Playing down, playing up, the same color again, or a bye: what to tell a player who asks.',
    [
      (
        'Look it up',
        'Open the player’s card and the group named after the round, such as Round 3 pairing. It shows the score and the colors both players came in with, and anything the pairing recorded about either of them.',
      ),
      (
        'Why am I playing down, or up?',
        'Players meet others on the same score. When a score group has an odd number, or its players have already met each other, one of them plays an opponent from the next group: playing down for one, playing up for the other. The one who goes down is usually the lowest-rated of the group. Doing it once is ordinary, and no score is lost by it.',
      ),
      (
        'Why do I have Black again?',
        'The app first gives everyone as near the same number of Whites as Blacks as it can, and then alternates colors. When both players of a board are due the same color, one of them has to take the other. The player whose Whites and Blacks are more uneven gets the color they are due; if both are as uneven, the last round in which their colors differed is reversed; failing that the higher-ranked player gets it. The app changes the opponent for a better color only within small rating differences, so two Blacks in a row happen; three in a row are avoided whenever they can be, and Check event lists any.',
      ),
      (
        'Why do I have the bye?',
        'With an odd number of players one sits out for a full point: usually the lowest-rated of the lowest score group who has not already had a bye or a forfeit win.',
      ),
      (
        'If the pairing really is wrong',
        'Before the round starts, use Change pairings on the Pairings page: unpair the round, correct what was wrong and create pairings again, or edit the boards by hand.',
      ),
    ],
  ),
  HelpArticle(
    'upload',
    'Send the rating report to US Chess',
    'Upload the three DBF files to the US Chess rating site, or type the results in there.',
    [
      (
        'Make the files',
        'On Export, work through what the US Chess report still needs, then choose Generate DBF files. It makes THEXPORT.DBF, TSEXPORT.DBF and TDEXPORT.DBF, which go together. Meow-Chess has not yet had a report accepted by the US Chess site, so read what the site shows before you pay.',
      ),
      (
        'Upload them',
        'Sign in to the US Chess rating site (MUIR) as the affiliate’s TD. Choose New Event and give it the three DBF files. Under Validation it lists anything it does not accept; correct that here and make the files again, or correct it there. Then go on to Submission and payment. Nothing is rated until that last step.',
      ),
      (
        'If the upload is refused',
        'Choose New Event, then Start Blank, and enter the sections, players and results from the printed crosstable. The rating is the same either way.',
      ),
      (
        'Afterwards',
        'Write the date and the reference number under Submission notes on Export, and keep the event file. Players’ memberships must cover the last day of the event: Check event lists any that have expired or were never checked.',
      ),
    ],
  ),
  HelpArticle(
    'round-robin',
    'How round robins work',
    'A fixed schedule lets every player meet every other player.',
    [
      (
        'Opponents and rounds',
        'Meow-Chess uses a circle schedule for ordinary round robins. With an even number of players there are n−1 rounds; with an odd number there are n rounds and each player sits out once. Quads have their own three-round schedule.',
      ),
      (
        'Why scores do not change opponents',
        'The roster determines the schedule. Winning or losing does not change whom you play next. Moving players or granting an absence after posting can invalidate that schedule, so the app blocks unsafe changes.',
      ),
    ],
  ),
  HelpArticle(
    'website',
    'Import and update a website roster',
    'Keep a local event from a registration link, with changes reviewed first.',
    [
      (
        'First import',
        'On an empty event, choose Players → Add from URL; later, choose Player tools → Refresh from URL. Paste an HTTPS URL and choose Fetch players (or Fetch updates). Boylston accepts either an event page or its entry-list URL. For other clubs, paste the page containing one HTML player table with Name and Rating columns (US Chess ID is optional); the generic importer reads that page without finding links to other pages. The panel says how many players it found and which sections the list names; one button adds them (Add 16 players). Only rows that need a decision are listed, and All new entries opens the rest. The import never asks for rounds: sections the list names are started, with the rounds, time control and play-up rule a Boylston event page announces, and Set up opens next. Fetch ratings from US Chess is checked by default; uncheck it to skip the optional rating review.',
      ),
      (
        'Updating later',
        'Open Refresh from the saved URL again. The saved URL is already filled in. New players are added; a change to an existing player is listed under Changed on the website and needs your tick. Missing players stay in the event. Duplicate IDs and ambiguous names need manual resolution. Empty pages and failed requests do not replace the roster.',
      ),
      (
        'What the website can tell us',
        'After import, review proposed US Chess ratings in the panel at the right and the player table. Changes over 50 points and first ratings are marked beside the number and listed under Large rating changes, and a US Chess name that looks like a different person is flagged and left unticked. Confirm ticked ratings or choose Keep current ratings. Click a player to edit them; the review stays open. Missing IDs or published ratings leave current values intact. The website’s Section column places new players in those sections. Its bye and note column is kept as each player’s registration note and never turned into a bye for you: Set up → Review registration notes lists them with the bye grid, and Dealt with clears each one.',
      ),
    ],
  ),
  HelpArticle(
    'website-results',
    'Take results from the club website',
    'Results players enter online are entered here as they come in.',
    [
      (
        'Turning it on',
        'When an event\u2019s players came from a Boylston Chess Foundation address, Pairings has a Website results button: the tinted one with a cloud on the toolbar. Choose it and the club\u2019s results page (https://beta.boylstonchess.org/results) is read straight away; the button then shows a ticked cloud and a strip above the boards says what is being followed. An event whose players were typed in or imported from a file has no such button, because there is no website to take results from. Change page asks for another address. The page is read about every ten seconds while boards are waiting, whichever page you are on, and again after the event is reopened. Stop, or the button again, turns it off. Nothing is sent to the website.',
      ),
      (
        'What is taken',
        'A result is taken only when the website shows this round\u2019s own pairings: the same section and round, and every board it lists has the same two players with the same colors as a board here. One board that differs means the website is showing other pairings, so nothing is taken from that round and the strip above the boards says which board. Save the SwissSys files again so the website has this round.',
      ),
      (
        'Undo and disagreements',
        'Each result is a step in History like one typed at the board, and a notice names it with Undo. A result you take back is not entered again; it is listed with a button to use it after all. A result you typed is never replaced: when the website says something else, both are shown with a button to use the website\u2019s. A correction the players make on the website to a result that came from the website follows by itself, until the next round is paired. From then on the website changes nothing in that round: a result it shows differently is listed for you to enter yourself, if it is right. A forfeit draw and a disputed game are left for you to enter too. When the page cannot be read, the strip says so; enter results here meanwhile.',
      ),
    ],
  ),
  HelpArticle(
    'ratings',
    'Refresh and verify US Chess ratings',
    'Review US Chess rating changes before applying them.',
    [
      (
        'Find or correct a US Chess ID',
        'Beside a player’s US Chess ID, choose Find by name to search official member records. Check ID warns if the record is missing or the official name differs, and searches for possible corrections. Compare the name, state and rating, select Use, then Save or Add. Ratings stay unchanged. In Event details, type a chief or assistant TD’s name and choose Find by name to select their ID. Service failures mean unverified, not an invalid ID.',
      ),
      (
        'Refresh one or everyone',
        'Use Players → Refresh from US Chess for the whole event, or the refresh arrow beside a player’s US Chess ID for one person. Check the returned official name, ID, category and supplement date. Confirm the rating changes you want in the player table, or keep current ratings. A failed lookup leaves local values intact.',
      ),
      (
        'Switch between the entered and the US Chess rating',
        'After a refresh the Players table keeps both ratings: Entered, and US Chess with the supplement date. The tick box beside the US Chess rating shows which one the player is paired with; click it to switch, either way. The box in the column heading switches everyone listed. Nothing is looked up again and Undo takes it back. Once a section is paired its ratings stay as they are.',
      ),
      (
        'Check US Chess membership expiration',
        'Open a player card to see the saved US Chess membership expiration date. Choose Players → Refresh from US Chess to check everyone directly with US Chess, including unrated players and players in posted sections. Expiration dates save automatically, even if you keep current ratings. Expired dates appear in red with an Expired label. Memberships expiring later this calendar month appear in yellow with Expires this month. Dates before the event ends also receive a warning. Open the player card for provider status and the check time. No date means unknown, not lifetime membership. Failed checks keep the previous observation; changing an ID clears it.',
      ),
      (
        'Monthly versus latest',
        'Refresh uses the newest dated monthly supplement. Which rating it takes by default is set in Help, under Settings for every event.',
      ),
      (
        'Between-round rating estimates',
        'In Players, open Player tools and enable Show rating estimates. Est. regular shows an approximate regular rating and change from completed played games. These optional estimates do not change pairing ratings or exports.',
      ),
      (
        'After pairing',
        'Refresh can display observations, but posted sections retain their pairing ratings. Refreshing never moves players between quads. Before play, remake quads explicitly if you want to regroup by updated ratings.',
      ),
    ],
  ),
  HelpArticle(
    'check',
    'Check the event before the next round',
    'A list of likely mistakes, every check that ran, and how the pairings came out.',
    [
      (
        'Open it',
        'Choose the Check event button in the top bar. With several sections, pick the whole event or one section. The check reads the event as it is now, follows it as you work, and changes nothing. It never stops a round from being paired.',
      ),
      (
        'What it finds',
        'Fix means the event cannot go on as it stands. Look means a probable mistake: two players paired a second time, the same color three games in a row, an active player with no game and no bye, a withdrawn player still on a board, a second full-point bye, half-point byes past the announced limit, a do-not-pair request that was paired, a rating outside the section’s range, a prize nobody entered can win, a player to be rated who has no US Chess ID, an earlier round still missing results, or one person entered in two sections. Note means something allowed that is worth knowing, such as team-mates who had to be paired, players in no section, or a section waiting to be paired while the others have moved on. A forfeit is not a meeting, so two players who forfeited may be paired again.',
      ),
      (
        'What it checked',
        'Under Checked, every check says what it looked at: Clear: 24 pairings checked. A check that did not apply says so and why, such as Not checked: no section limits half-point byes, so a check that never ran is not mistaken for a clean one.',
      ),
      (
        'Pairing quality',
        'Each Swiss section lists, round by round, how many boards stayed inside one score group, how many players got the color they were due, third games in a row with one color, players two colors out of balance, players who left their score group the same way twice running, and repeat pairings. Each figure is a count out of the number it could have been. They are worked out from the posted rounds; the reasons for a pairing are in the round’s own explanations on Pairings. Accelerated rounds pair across scores on purpose.',
      ),
      (
        'Keep a copy',
        'Copy report puts the findings, the checks and the quality figures on the clipboard as plain text, for an appeal or a note to another director.',
      ),
    ],
  ),
  HelpArticle(
    'side-games',
    'Pair a side game',
    'An extra game between two players, outside the rounds.',
    [
      (
        'Pair it',
        'On Players or Pairings, open the menu beside All sections and choose Pair a side game…; where the section buttons are folded into one Sections menu, it is there too. Pick White and Black, then Pair side game. The first one makes a section called Side Games, and later ones go into it.',
      ),
      (
        'Who can play',
        'Any two registered players, from any section. A player still on a board has to finish first: enter the result or the forfeit of that game, then pair the side game.',
      ),
      (
        'What it counts for',
        'Side games never touch the standings, pairings or prizes of the main sections. They have their own section in the US Chess rating report. For games that should not be rated, first choose New section, tick Side games under Players and set Rated by to Not rated; games paired after that go into it.',
      ),
    ],
  ),
  HelpArticle(
    'scoreboard',
    'Show pairings and standings on a second screen',
    'A scoreboard page for a projector, a TV or phones.',
    [
      (
        'Start it',
        'Choose the Scoreboard button in the top bar, then Start scoreboard and Open in browser. Drag the browser window to the projector and press F11 for full screen. The page cycles through each section’s current pairings and its standings, and follows the event: a posted round or a result appears within a few seconds. A round you are still reviewing is not shown until you post it. The scoreboard keeps running while its panel is closed and stops when you close the event. It needs the desktop app.',
      ),
      (
        'TVs and phones',
        'Tick Let TVs and phones on this network open it. The panel then shows an address and a QR code for devices on the same Wi-Fi. Type the address into a smart TV’s browser, or let players scan the code. Anyone on that network can read the board; nobody can change anything through it. If a phone cannot open it, the venue Wi-Fi may keep devices apart: a phone hotspot shared by the laptop and the TV works without it. Your computer’s firewall may ask once whether to allow Meow Chess on the network.',
      ),
      (
        'What it shows',
        'Choose pairings, standings or both, which sections, and how many seconds each screen stays up. A long section is split across screens rather than shrunk. A Swiss shows its latest round; quads and round robins show the first round still being played. Standings appear once a round is complete. The board shows what is posted on the wall: names, boards, results, ratings and scores. IDs, notes and contact details never leave the computer.',
      ),
      (
        'At the screen',
        'The corner shows a clock, so a frozen screen is obvious, and the time of the last change to pairings or results. Space pauses, the left and right arrows step, and A− and A+ change the text size for that screen. On a phone, swipe to step. If the page loses contact with the director’s computer it says so and keeps showing the last board it received.',
      ),
    ],
  ),
  HelpArticle(
    'players',
    'Register, move and remove players',
    'Add a walk-up, change sections, or take out an entry that never played.',
    [
      (
        'Register a player',
        'On Players, choose Add player. Enter the name, rating (or UNR) and optional eight-digit US Chess ID. Choose the section and Add. This registers the player locally; it does not register them on an external website or collect a payment.',
      ),
      (
        'Move a player',
        'Open a player’s card, choose Move… and pick the destination section, then confirm. To move several players, tick them and choose a section under Move to section, or right-click one of the ticked players. Shift-click ticks every row between two players; the box on a section’s header row ticks the whole section. Before play, a move of ticked players happens at once and the panel offers Undo. A Swiss only needs a move. When a quad or round robin is involved and neither section is paired, you can instead exchange places with a player there so both stay full, or tick the two players and choose Swap sections.',
      ),
      (
        'Remove a player',
        'Until a player’s section is paired, Remove from event takes them out entirely, as if they never registered. It is on the player’s card and in the right-click menu, works on ticked players, and Delete on a focused row does the same. Undo brings them back. Once their section is paired the same button reads Withdraw, so their games stay in the record; unpairing the section makes Remove available again.',
      ),
      (
        'After rounds are posted',
        'Moves are restricted to preserve games, scores and schedules. Finish current games first; sections must have compatible round progress. A partial move out of a played quad or round robin is blocked. Accepted transitions go on record with a reason and retain original game attribution.',
      ),
    ],
  ),
  // Last, so a search for a subject opens the article about it first. Its
  // controls stand under their headings: see [_HelpPanelState.controls].
  HelpArticle(
    settingsArticle,
    'Settings for every event',
    'Default rating type, US Chess API key and FIDE features.',
    [
      (
        dataSources,
        'Kept on this computer, not in the event file. The API key is optional: without one, ratings and IDs come from the public US Chess service, which may change.',
      ),
      (
        fideFeatures,
        'Off, only US Chess choices are offered. Sections already FIDE rated keep working.',
      ),
    ],
  ),
];

/// The article that holds the app's own settings, and its headings.
const settingsArticle = 'settings',
    dataSources = 'Data sources',
    fideFeatures = 'FIDE features';

/// Where anyone can report a problem or ask a question.
const issuesPage = 'https://github.com/Zinkelburger/Meow-Chess/issues';

class HelpPanel extends StatefulWidget {
  const HelpPanel({
    required this.controller,
    required this.onClose,
    this.articleId,
    this.open = openInBrowser,
    super.key,
  });
  final TournamentController controller;
  final VoidCallback onClose;
  final String? articleId;

  /// Opens an address in the computer's browser; false when it could not.
  final Future<bool> Function(Uri) open;
  @override
  State<HelpPanel> createState() => _HelpPanelState();
}

class _HelpPanelState extends State<HelpPanel> {
  final search = TextEditingController();
  String? active, logNotice;
  @override
  void initState() {
    super.initState();
    active =
        widget.articleId ??
        widget.controller.workspaceState.read('help-article');
    search.text = widget.controller.workspaceState.read('help-search') ?? '';
  }

  @override
  void didUpdateWidget(HelpPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.articleId != oldWidget.articleId) active = widget.articleId;
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<void> exportLog() async {
    try {
      final log = DiagnosticLog.current;
      if (log == null) {
        setState(
          () => logNotice =
              'No file log is configured in this session. Diagnostics are available in the developer console.',
        );
        return;
      }
      final path = await saveArtifact(
        'meow-chess-diagnostics.log',
        utf8.encode(log.read()),
      );
      if (path == null) return;
      if (mounted) {
        setState(() => logNotice = 'Diagnostic log saved to $path');
      }
    } catch (e, stack) {
      Diagnostics.record(
        'export diagnostic log',
        'failed',
        error: e,
        stack: stack,
      );
      if (mounted) setState(() => logNotice = plainMessage(e));
    }
  }

  /// What is set under a heading of the settings article.
  List<Widget> controls(BuildContext context, String heading) => [
    const SizedBox(height: 12),
    if (heading == dataSources) ...const [
      RatingSettings(),
      SizedBox(height: 16),
      ApiKeyField(),
    ] else if (FideMode.maybeOf(context) case final mode?)
      PlainCheckRow(
        key: const ValueKey('fide-mode'),
        title: const Text('Offer FIDE features'),
        value: mode.on,
        onChanged: mode.onChanged,
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final article = helpArticles.where((a) => a.id == active).firstOrNull;
    // Read again as Enter is pressed: it can come before the next frame.
    List<HelpArticle> found() => [
      for (final a in helpArticles)
        if (a.matches(search.text.trim())) a,
    ];
    final matches = found();
    return SidePanel(
      title: 'Help',
      onClose: widget.onClose,
      children: [
        TextField(
          key: const ValueKey('help-search'),
          controller: search,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Search help',
            prefixIcon: Icon(Icons.search, size: 18),
            prefixIconConstraints: BoxConstraints(minWidth: 36, minHeight: 34),
          ),
          // Enter opens the first article, and the next search can be typed.
          onEditingComplete: keepCursor,
          onSubmitted: (_) {
            if ((active ?? '').isNotEmpty || search.text.trim().isEmpty) return;
            if (found().firstOrNull case final first?) {
              widget.controller.workspaceState.write('help-article', first.id);
              setState(() => active = first.id);
            }
          },
          onChanged: (value) {
            widget.controller.workspaceState.write('help-search', value);
            widget.controller.workspaceState.write('help-article', '');
            setState(() => active = null);
          },
        ),
        const SizedBox(height: 16),
        if (article == null) ...[
          if (matches.isEmpty)
            const Text('No article yet. Try “quads”, “ratings” or “players”.'),
          for (final item in matches)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(item.title),
              subtitle: Text(item.summary),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                widget.controller.workspaceState.write('help-article', item.id);
                setState(() => active = item.id);
              },
            ),
        ] else ...[
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () {
                widget.controller.workspaceState.write('help-article', '');
                setState(() => active = null);
              },
              icon: const Icon(Icons.arrow_back, size: 18),
              label: const Text('All articles'),
            ),
          ),
          const SizedBox(height: 8),
          Text(article.title, style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 8),
          Text(article.summary),
          if (article.id == 'fide')
            if (FideMode.maybeOf(context) case final mode?)
              PlainCheckRow(
                key: const ValueKey('fide-mode'),
                title: const Text('FIDE features'),
                subtitle: const Text(
                  'Off, only US Chess choices are offered. Sections already FIDE rated keep working. Applies to every event on this computer.',
                ),
                value: mode.on,
                onChanged: mode.onChanged,
              ),
          for (final (heading, text) in article.sections) ...[
            const SizedBox(height: 24),
            Text(heading, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            SelectableText(text, style: const TextStyle(height: 1.5)),
            if (article.id == settingsArticle) ...controls(context, heading),
          ],
        ],
        const Divider(height: 40),
        Text(
          'Something wrong, or a question?',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 8,
          children: [
            TextButton.icon(
              key: const ValueKey('help-issues'),
              onPressed: () async {
                if (await widget.open(Uri.parse(issuesPage)) || !mounted) {
                  return;
                }
                setState(
                  () => logNotice =
                      'No browser opened. Copy this address into one: '
                      '$issuesPage',
                );
              },
              icon: const Icon(Icons.open_in_new, size: 18),
              label: const Text('Report a problem'),
            ),
            TextButton.icon(
              onPressed: exportLog,
              icon: const Icon(Icons.download_outlined, size: 18),
              label: const Text('Export diagnostic log'),
            ),
          ],
        ),
        if (logNotice != null) SelectableText(logNotice!),
        if (DiagnosticLog.current case final log?)
          SelectableText(
            'Log file: ${log.file.path}',
            style: TextStyle(
              fontSize: 12,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
      ],
    );
  }
}
