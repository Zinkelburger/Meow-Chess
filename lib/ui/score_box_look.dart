import 'package:flutter/material.dart';

import 'theme.dart';

/// A score box on the boards or in the crosstable. One still [waiting] for a
/// result is a framed slot to write in; once the result is in, the mark says
/// so and the frame falls back to a hairline, so the boxes left to fill are
/// the ones that stand out. The box under the cursor is ringed either way,
/// and a [locked] one is on the shelf.
BoxDecoration scoreBoxLook(
  ColorScheme colors, {
  required bool waiting,
  required bool focused,
  bool locked = false,
}) => BoxDecoration(
  color: locked
      ? colors.surfaceContainerLow
      : waiting || focused
      ? colors.surface
      : null,
  border: focused
      ? Border.all(color: colors.primary, width: 2)
      : Border.all(color: waiting ? colors.outline : colors.outlineVariant),
  borderRadius: BorderRadius.circular(4),
);

/// The chips of a table's toolbar: as tall as the buttons and fields beside
/// them, on the same white.
class ToolbarChips extends StatelessWidget {
  const ToolbarChips({required this.child, super.key});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // A chip is its words and this much round them, inside a frame.
    final words = MediaQuery.textScalerOf(context).scale(17);
    final around = (controlHeight - 2 - words) / 2;
    return ChipTheme(
      data: ChipTheme.of(context).copyWith(
        backgroundColor: Theme.of(context).colorScheme.surfaceContainerLowest,
        padding: EdgeInsets.symmetric(
          horizontal: 4,
          vertical: around < 4 ? 4 : around,
        ),
      ),
      child: child,
    );
  }
}
