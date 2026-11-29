import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

/// A draggable vertical divider: 6 px hit area with a 1 px line.
class PaneDivider extends StatelessWidget {
  const PaneDivider({super.key, required this.onDrag, this.onDragEnd});

  /// Total horizontal space the divider occupies.
  static const double width = 6.0;

  /// Horizontal drag delta in logical pixels.
  final ValueChanged<double> onDrag;
  final VoidCallback? onDragEnd;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: DragStartBehavior.down,
        onHorizontalDragUpdate: (d) => onDrag(d.delta.dx),
        onHorizontalDragEnd: (_) => onDragEnd?.call(),
        onHorizontalDragCancel: () => onDragEnd?.call(),
        child: SizedBox(
          width: width,
          child: Center(
            child: VerticalDivider(
              width: 1,
              thickness: 1,
              color: Theme.of(context).dividerColor,
            ),
          ),
        ),
      ),
    );
  }
}
