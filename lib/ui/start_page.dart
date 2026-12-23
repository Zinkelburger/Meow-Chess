import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'brand.dart';
import 'theme.dart';

/// What the start screen's form is open for: a new event, or a duplicate of
/// the one at [source]. [opened] counts the times a button opened it.
typedef OpenForm = ({int opened, String? source});

/// The start screen of the desktop and the browser version: the logo and
/// wordmark, what to do beside them, and the events underneath.
class StartPage extends StatelessWidget {
  const StartPage({
    required this.logoKey,
    required this.showLogo,
    required this.light,
    required this.onTheme,
    required this.scroll,
    required this.actions,
    required this.children,
    super.key,
  });
  final GlobalKey logoKey;
  final bool showLogo, light;
  final VoidCallback onTheme;
  final ScrollController scroll;

  /// The [StartActions].
  final Widget actions;

  /// The list of events and its heading.
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SelectionArea(
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1120),
            child: ListView(
              controller: scroll,
              padding: const EdgeInsets.all(40),
              children: [
                WelcomeBrandHeader(
                  logoKey: logoKey,
                  showLogo: showLogo,
                  light: light,
                  onTheme: onTheme,
                  actions: actions,
                ),
                const SizedBox(height: 12),
                ...children,
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// The start screen's buttons and the form that takes their place, in room
/// kept for the taller of the two, so opening the form moves nothing. What
/// went wrong is said in the same room, under the buttons: the list below
/// must not jump from under the click that failed to open an event.
class StartActions extends StatelessWidget {
  const StartActions({
    required this.form,
    required this.openForm,
    required this.buttons,
    this.error,
    this.recover,
    super.key,
  });

  /// Null while the buttons show. Only this corner of the screen listens, so
  /// opening the form does not redraw the rest.
  final ValueListenable<OpenForm?> form;
  final Widget Function(BuildContext context, OpenForm open) openForm;
  final List<Widget> buttons;
  final String? error;

  /// Offered after [buttons] when the event [error] is about can still be
  /// got out of its file: beside them, it leaves the room to the message.
  final Widget? recover;

  /// The form with its folder and set-up lines, at normal text size, and with
  /// its fields one under the other.
  static const height = 160.0, tallHeight = 210.0;

  /// As wide as the wordmark with its theme button, at normal text size.
  static const width = 620.0;

  /// The narrowest room, at normal text size, for the form with its fields
  /// and buttons side by side.
  static const oneRow = 400.0;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    return LayoutBuilder(
      builder: (context, constraints) => ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: scaler.scale(
            constraints.maxWidth < scaler.scale(oneRow) ? tallHeight : height,
          ),
        ),
        child: Align(
          alignment: Alignment.topLeft,
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: scaler.scale(width)),
            child: ValueListenableBuilder(
              valueListenable: form,
              builder: (context, open, _) => open != null
                  ? openForm(context, open)
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 12,
                          runSpacing: 12,
                          children: [...buttons, ?recover],
                        ),
                        if (error case final error?)
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Text(
                              error,
                              key: const ValueKey('start-error'),
                              style: TextStyle(
                                fontSize: 13,
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The events the duplicate form offers, as path and name. Events of the same
/// name also say what the list says to tell them apart.
List<(String, String)> eventChoices(
  Iterable<({String path, String name, String? about})> events,
) {
  final seen = <String>{}, shared = <String>{};
  for (final e in events) {
    final name = e.name.toLowerCase();
    if (!seen.add(name)) shared.add(name);
  }
  return [
    for (final (:path, :name, :about) in events)
      (
        path,
        about == null || !shared.contains(name.toLowerCase())
            ? name
            // "Quads 2" says all that "Quads · Quads 2" would.
            : about.startsWith(name)
            ? about
            : '$name · $about',
      ),
  ];
}

/// The events on the start screen as one ruled sheet of [EventRow]s.
class EventList extends StatelessWidget {
  const EventList({required this.rows, super.key});
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    clipBehavior: Clip.antiAlias,
    child: Column(
      children: [
        for (final (i, row) in rows.indexed) ...[
          if (i > 0) const Divider(height: 1),
          row,
        ],
      ],
    ),
  );
}

/// One event: its name, one line about it, and what can be done with it.
/// Neither line wraps, so every row is as tall as the next and a row that
/// changes what it says moves nothing.
class EventRow extends StatelessWidget {
  const EventRow({
    required this.title,
    required this.line,
    required this.actions,
    this.wrong = false,
    this.details,
    this.onTap,
    super.key,
  });
  final String title, line;

  /// Whether [line] says something is wrong with the event.
  final bool wrong;

  /// What hovering [line] shows: the whole of what it had to leave out.
  final String? details;
  final List<Widget> actions;
  final VoidCallback? onTap;

  static const height = 52.0;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Text(
      line,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 13,
        color: wrong ? colors.error : colors.onSurfaceVariant,
      ),
    );
    return ListTile(
      minTileHeight: height,
      minVerticalPadding: 4,
      contentPadding: const EdgeInsets.only(left: 16, right: 8),
      title: Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ),
      subtitle: details == null
          ? text
          : Align(
              alignment: Alignment.centerLeft,
              heightFactor: 1,
              child: Tooltip(message: details, child: text),
            ),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: actions),
      onTap: onTap,
    );
  }
}

/// A row's button: an icon, with its name in the tooltip.
class EventAction extends StatelessWidget {
  const EventAction({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    super.key,
  });
  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    icon: Icon(icon, size: 18),
    constraints: const BoxConstraints.tightFor(
      width: controlHeight,
      height: controlHeight,
    ),
    padding: EdgeInsets.zero,
    onPressed: onPressed,
  );
}
