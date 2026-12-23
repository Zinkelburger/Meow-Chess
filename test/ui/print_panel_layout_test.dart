// The Print panel at the size it has beside the boards on a 1366x768 laptop:
// the sheet gets most of the room, nothing is cut off, and what comes up
// while it is open moves nothing.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/infrastructure/remembered_printing.dart';
import 'package:meow_chess/infrastructure/reports.dart';
import 'package:meow_chess/ui/panels.dart';
import 'package:meow_chess/ui/theme.dart';
import 'package:printing/printing.dart';

import '../support.dart';
import 'dock_host.dart';

Finder k(String key) => find.byKey(ValueKey(key));

void main() {
  late TournamentController c;
  late int closed;
  // The app's own letters: the test font is twice as wide, and here it is
  // the real widths that matter.
  setUpAll(() async {
    final inter = FontLoader('Inter');
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      inter.addFont(rootBundle.load('assets/fonts/Inter-$weight.ttf'));
    }
    await inter.load();
  });
  setUp(() {
    c = fixture(count: 4, format: Format.swiss);
    closed = 0;
  });
  tearDown(() => c.dispose());

  Future<void> open(
    WidgetTester tester, {
    ReportKind kind = ReportKind.packet,
    RememberedPrinting? printing,
    double text = 1,
    double height = 563,
  }) async {
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final sheet = Completer<Uint8List>();
    await tester.pumpWidget(
      MaterialApp(
        theme: meowTheme(Brightness.light),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(text)),
          child: child!,
        ),
        // The workspace's text selection, which takes keys too.
        home: SelectionArea(
          child: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 360,
                height: height,
                child: PrintPanel(
                  event: c.event!,
                  controller: c,
                  kind: kind,
                  onClose: () => closed++,
                  printing: printing,
                  saveFile: (name, _) async => '/tmp/$name',
                  generate: (_) => printing == null
                      ? sheet.future
                      : Future.value(Uint8List(3)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  /// Where everything a director might be reaching for is.
  Map<String, Offset> places(WidgetTester tester) => {
    for (final key in [
      'print-scope',
      'print-paper-size',
      'print-alphabetical',
      'print-preview',
      'save-pdf',
      'print-more',
      'print-sheet',
    ])
      key: tester.getTopLeft(k(key)),
  };

  for (final kind in [
    ReportKind.packet,
    ReportKind.standings,
    ReportKind.prizes,
  ]) {
    testWidgets('${kind.name}: the sheet has most of the panel', (
      tester,
    ) async {
      await open(tester, kind: kind);
      final panel = tester.getRect(k('print-panel'));
      final sheet = tester.getRect(k('print-sheet'));
      expect(sheet.height, greaterThan(panel.height * .55));
      // Print is the one filled button, and every control is whole.
      expect(find.byType(FilledButton), findsOneWidget);
      for (final key in ['print-preview', 'save-pdf', 'print-more']) {
        final at = tester.getRect(k(key));
        expect(at.left, greaterThanOrEqualTo(panel.left), reason: key);
        expect(at.right, lessThanOrEqualTo(panel.right), reason: key);
        expect(at.bottom, lessThanOrEqualTo(sheet.top), reason: key);
      }
      expect(find.text('Letter paper'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('large text still leaves Print whole', (tester) async {
    await open(tester, kind: ReportKind.standings, text: 2);
    expect(tester.takeException(), isNull);
    final panel = tester.getRect(k('print-panel'));
    final print = tester.getRect(k('print-preview'));
    expect(print.bottom, lessThan(panel.bottom));
    await tester.tap(k('print-preview'), warnIfMissed: true);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a low window with large text overflows nowhere', (tester) async {
    c.post((await tester.runAsync(() => c.propose()))!);
    await open(tester, text: 1.5, height: 400);
    await openPrintMore(tester);
    await tester.tap(k('save-pgn'));
    await tester.pump();
    await tester.pump();
    expect(k('print-saved'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a change to the event and a saved file move nothing', (
    tester,
  ) async {
    c.post((await tester.runAsync(() => c.propose()))!);
    await open(tester);
    final before = places(tester);
    await openPrintMore(tester);
    await tester.tap(k('save-pgn'));
    await tester.pump();
    await tester.pump();
    expect(k('print-saved'), findsOneWidget);
    expect(places(tester), before);
    c.change('Rename event', c.event!.copy(name: 'New name'));
    await tester.pump();
    expect(k('print-stale'), findsOneWidget);
    expect(places(tester), before);
    // The way on is in reach, over the sheet it is about.
    await tester.tap(find.text('Refresh preview'));
    await tester.pump();
    expect(k('print-stale'), findsNothing);
    expect(places(tester), before);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('being asked for a printer moves nothing', (tester) async {
    final printing = RememberedPrinting(
      // Never the printer this computer's own user chose.
      preference: PrinterPreference(
        directory: Directory.systemTemp.createTempSync('meow-print-layout-'),
      ),
      info: () async => const PrintingInfo(
        canPrint: true,
        directPrint: true,
        canListPrinters: true,
      ),
      printers: () async => const [Printer(url: 'club', name: 'Club')],
      send: (_, _, _, _) async => true,
    );
    await open(tester, printing: printing);
    final before = places(tester);
    await openPrintMore(tester);
    await tester.tap(k('print-choose-printer'));
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(k('print-printer'), findsOneWidget);
    expect(places(tester), before);
    await tester.tap(k('print-cancel-printer'));
    await tester.pump();
    expect(k('print-printer'), findsNothing);
    expect(places(tester), before);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('More opens on its first choice inside the panel, and Esc closes '
      'the list before the panel', (tester) async {
    await open(tester);
    await openPrintMore(tester);
    await tester.pump();
    final panel = tester.getRect(k('print-panel'));
    final item = tester.getRect(k('print-choose-printer'));
    expect(item.left, greaterThanOrEqualTo(panel.left));
    expect(item.right, lessThanOrEqualTo(panel.right));
    expect(
      tester
          .widget<MenuItemButton>(k('print-choose-printer'))
          .focusNode!
          .hasPrimaryFocus,
      isTrue,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(k('print-choose-printer'), findsNothing);
    expect(closed, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(closed, 1);
    await tester.pumpWidget(const SizedBox());
  });
}
