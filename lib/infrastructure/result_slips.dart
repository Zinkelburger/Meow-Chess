import 'dart:math';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../domain/model.dart';
import 'reports.dart';

/// One board's result slip: the game, and where it is played.
typedef SlipBoard = ({Section section, Round round, Game game});

/// The boards a slip is printed for: every game of the chosen rounds still
/// without a result. [rounds] gives the round of each section, by id, as the
/// pairing sheets take it; a fixed schedule gives all its rounds, as its
/// sheet does. Ordered by round, then as the sections and boards stand, so
/// one round's slips come off the printer together.
List<SlipBoard> resultSlipBoards(
  Event event, {
  Iterable<Section>? sections,
  Map<String, int?> rounds = const {},
}) {
  final boards = <SlipBoard>[
    for (final s in sections ?? event.sections)
      for (final r in reportPairingRounds(
        s,
        roundNumber: rounds[s.id],
        event: event,
      ))
        for (final g in r.games)
          if (!g.outcome.resolved) (section: s, round: r, game: g),
  ];
  final numbers = {for (final b in boards) b.round.number}.toList()..sort();
  return [for (final n in numbers) ...boards.where((b) => b.round.number == n)];
}

/// Result slips for the players to fill in, sign and hand in: ten to a page,
/// cut along the dashed lines. Each names the event, section, round and
/// board, both players, and the three results to mark.
Future<Uint8List> resultSlipsPdf(
  Event event,
  List<SlipBoard> boards, {
  bool a4 = false,
  pw.Font? font,
  pw.Font? bold,
}) {
  const columns = 2, rows = 5;
  const perPage = columns * rows;
  final format = a4 ? PdfPageFormat.a4 : PdfPageFormat.letter;
  const margin = 18.0;
  final width = (format.width - 2 * margin) / columns;
  final height = (format.height - 2 * margin) / rows;
  final doc = pw.Document();
  final theme = font == null
      ? null
      : pw.ThemeData.withFont(base: font, bold: bold ?? font);
  const cut = pw.BorderSide(
    width: 0.6,
    color: PdfColors.grey600,
    style: pw.BorderStyle.dashed,
  );
  for (var from = 0; from < boards.length; from += perPage) {
    final page = boards.sublist(from, min(from + perPage, boards.length));
    doc.addPage(
      pw.Page(
        pageFormat: format,
        margin: const pw.EdgeInsets.all(margin),
        theme: theme,
        build: (_) => pw.Align(
          alignment: pw.Alignment.topLeft,
          child: pw.Column(
            mainAxisSize: pw.MainAxisSize.min,
            children: [
              for (var row = 0; row * columns < page.length; row++)
                pw.Row(
                  mainAxisSize: pw.MainAxisSize.min,
                  children: [
                    for (var column = 0; column < columns; column++)
                      pw.Container(
                        width: width,
                        height: height,
                        // Only between slips: a line at the paper's edge is
                        // nothing to cut.
                        decoration: pw.BoxDecoration(
                          border: pw.Border(
                            left: column > 0 ? cut : pw.BorderSide.none,
                            top: row > 0 ? cut : pw.BorderSide.none,
                          ),
                        ),
                        padding: const pw.EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        child: row * columns + column < page.length
                            ? _slip(event, page[row * columns + column])
                            : pw.SizedBox(),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
  return doc.save();
}

pw.Widget _slip(Event event, SlipBoard at) {
  final (:section, :round, :game) = at;
  const small = pw.TextStyle(fontSize: 9);
  // One line whatever the length: a slip has no room to grow.
  pw.Widget line(String text, pw.TextStyle style) => pw.Text(
    text,
    maxLines: 1,
    overflow: pw.TextOverflow.clip,
    softWrap: false,
    style: style,
  );
  String side(String id, String partner) =>
      [id, if (partner.isNotEmpty) partner]
          .map((id) {
            final p = event.player(id);
            return '${reportName(p.name)} (${chartRating(event, section, p)})';
          })
          .join(' / ');
  // A long name shrinks to its line rather than losing its end.
  pw.Widget player(String color, String name) => pw.Row(
    children: [
      pw.SizedBox(width: 36, child: pw.Text(color, style: small)),
      pw.Expanded(
        child: pw.SizedBox(
          height: 16,
          child: pw.FittedBox(
            fit: pw.BoxFit.scaleDown,
            alignment: pw.Alignment.centerLeft,
            child: pw.Text(
              name,
              style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
            ),
          ),
        ),
      ),
    ],
  );
  pw.Widget choice(String text) => pw.Row(
    mainAxisSize: pw.MainAxisSize.min,
    children: [
      pw.Container(
        width: 11,
        height: 11,
        decoration: pw.BoxDecoration(border: pw.Border.all(width: 0.8)),
      ),
      pw.SizedBox(width: 5),
      pw.Text(text, style: const pw.TextStyle(fontSize: 11)),
    ],
  );
  pw.Widget signature(String who) => pw.Expanded(
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Container(height: 0.6, color: PdfColors.black),
        pw.SizedBox(height: 2),
        pw.Text(who, style: const pw.TextStyle(fontSize: 8)),
      ],
    ),
  );
  return pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.stretch,
    children: [
      pw.Row(
        children: [
          pw.Expanded(
            child: line(
              '${reportName(event.name)}${event.practice ? ' · PRACTICE COPY' : ''}',
              small,
            ),
          ),
          pw.SizedBox(width: 8),
          pw.Text(event.date, style: small),
        ],
      ),
      pw.SizedBox(height: 2),
      pw.Row(
        children: [
          pw.Expanded(
            child: line(
              reportName(section.name),
              const pw.TextStyle(fontSize: 11),
            ),
          ),
          pw.SizedBox(width: 8),
          pw.Text(
            'Round ${round.number} · Board ${game.board}'
            '${section.doubleGames ? ' · Game ${game.leg}' : ''}',
            style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold),
          ),
        ],
      ),
      pw.SizedBox(height: 7),
      player('White', side(game.white, game.whitePartner)),
      pw.SizedBox(height: 2),
      player('Black', side(game.black, game.blackPartner)),
      pw.SizedBox(height: 8),
      pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [choice('White won'), choice('Draw'), choice('Black won')],
      ),
      pw.Spacer(),
      pw.Row(
        children: [
          signature('White signs'),
          pw.SizedBox(width: 16),
          signature('Black signs'),
        ],
      ),
    ],
  );
}
