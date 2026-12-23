import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Keeps Up and Down working in text fields inside a [SelectionArea].
///
/// Flutter 3.47 throws on those keys there: a text field registers its
/// vertical caret action under [ExtendSelectionVerticallyToAdjacentLineIntent]
/// but typed for [DirectionalCaretMovementIntent], the selection area
/// overrides that intent, and its override casts the field's action to the
/// narrower type. The key is dropped and an error logged, in every field of
/// the workspace. Found by the UI fuzzer; see test/ui/selection_keys_test.dart.
///
/// Placed directly inside the [SelectionArea], this becomes the override
/// the field finds first. It hands a field's key back to the field, typed so
/// the framework's cast succeeds, and passes everything else to the
/// selection area above, so selecting text by keyboard is unchanged. Remove
/// it once Flutter no longer needs it (the test fails without it).
class TextFieldKeysInSelection extends StatelessWidget {
  const TextFieldKeysInSelection({required this.child, super.key});
  final Widget child;

  @override
  Widget build(BuildContext context) => Actions(
    actions: {
      ExtendSelectionVerticallyToAdjacentLineIntent: _Vertical(context),
    },
    child: child,
  );
}

/// Typed as the text field types its own action, so [callingAction] casts.
class _Vertical extends ContextAction<DirectionalCaretMovementIntent> {
  _Vertical(this.outer);

  /// Above this widget's [Actions]: lookups from here reach the selection
  /// area's own action.
  final BuildContext outer;

  Action<Intent>? _region(Intent intent) =>
      Actions.maybeFind<Intent>(outer, intent: intent);

  @override
  bool isEnabled(
    DirectionalCaretMovementIntent intent, [
    BuildContext? context,
  ]) =>
      callingAction?.isEnabled(intent) ??
      (_region(intent)?.isEnabled(intent) ?? false);

  @override
  bool consumesKey(DirectionalCaretMovementIntent intent) =>
      callingAction?.consumesKey(intent) ??
      (_region(intent)?.consumesKey(intent) ?? false);

  @override
  Object? invoke(
    DirectionalCaretMovementIntent intent, [
    BuildContext? context,
  ]) {
    if (callingAction case final field?) return field.invoke(intent);
    return Actions.maybeInvoke(outer, intent);
  }
}

/// The menu a right-click on the page opens (Copy, Select all), put away as
/// any menu is: by a click elsewhere, or by a key. Flutter's own stays up
/// until its selection area is clicked, which a button or a page change
/// never does. The [SelectionArea]'s `contextMenuBuilder`.
class SelectionMenu extends StatefulWidget {
  const SelectionMenu(this.region, {super.key});
  final SelectableRegionState region;

  static Widget build(BuildContext context, SelectableRegionState region) =>
      SelectionMenu(region);

  @override
  State<SelectionMenu> createState() => _SelectionMenuState();
}

class _SelectionMenuState extends State<SelectionMenu> {
  @override
  void initState() {
    super.initState();
    FocusManager.instance.addEarlyKeyEventHandler(_key);
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_key);
    super.dispose();
  }

  /// Esc is spent on the menu, so a panel beside it stays open; any other
  /// key goes on to do its work, Ctrl+C on the selection included.
  KeyEventResult _key(KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    ContextMenuController.removeAny();
    return event.logicalKey == LogicalKeyboardKey.escape
        ? KeyEventResult.handled
        : KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) => TapRegion(
    onTapOutside: (_) => ContextMenuController.removeAny(),
    child: AdaptiveTextSelectionToolbar.selectableRegion(
      selectableRegionState: widget.region,
    ),
  );
}
