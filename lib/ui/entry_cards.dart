import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../core/file_kind.dart';
import '../index/folder_info.dart';
import '../index/records.dart';
import '../library/project_detection.dart';
import 'entry_thumbnail.dart';

/// The three visually distinct kinds of grid card.
enum CardKind { folder, project, file }

/// Project folders are projects, every other folder (category, plain, part)
/// is a folder; anything else is a file.
CardKind cardKindOf(EntryRecord e, FolderRole role) {
  if (e.kind != FileKind.folder) return CardKind.file;
  return role == FolderRole.project ? CardKind.project : CardKind.folder;
}

String projectCountLabel(int n) => n == 1 ? '1 project' : '$n projects';

/// Upper-cased extension without the dot (`STL`, `3MF`), or null when [name]
/// has none.
String? typeTag(String name) {
  final dot = name.lastIndexOf('.');
  if (dot <= 0 || dot == name.length - 1) return null;
  return name.substring(dot + 1).toUpperCase();
}

/// The look of one grid card: a folder silhouette with a thumbnail mosaic, a
/// stacked project card, or a flat file card. Stateless; the caller supplies
/// [title] (the name or a rename field) and handles all interaction.
///
/// [compact] is the small version used as drag feedback: smaller icons and
/// no [subtitle].
/// Key of the name/count strip, so tests can tell it from a drop highlight.
const nameStripKey = ValueKey('card:name-strip');

class EntryCardFace extends StatelessWidget {
  const EntryCardFace({
    super.key,
    required this.kind,
    required this.entry,
    this.info,
    required this.title,
    this.subtitle,
    this.selected = false,
    this.highlighted = false,
    this.compact = false,
  });

  final CardKind kind;
  final EntryRecord entry;

  /// Folder info; only folders use it.
  final FolderInfo? info;
  final Widget title;

  /// Count or size line under [title].
  final String? subtitle;
  final bool selected;

  /// Drop-target highlight while dragging.
  final bool highlighted;
  final bool compact;

  double get _iconSize => compact ? 32 : 48;

  @override
  Widget build(BuildContext context) => switch (kind) {
    CardKind.folder => _folder(context),
    CardKind.project => _project(context),
    CardKind.file => _file(context),
  };

  // ---- shared parts --------------------------------------------------------

  /// Name and count line; `primaryContainer` when selected, else [tint].
  Widget _nameStrip(BuildContext context, {Color? tint}) {
    final scheme = Theme.of(context).colorScheme;
    return ColoredBox(
      key: nameStripKey,
      color: selected
          ? scheme.primaryContainer
          : (tint ?? const Color(0x00000000)),
      child: Padding(
        padding: EdgeInsets.all(compact ? 4 : 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            title,
            if (!compact && subtitle != null)
              Text(
                subtitle!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
          ],
        ),
      ),
    );
  }

  /// [child] clipped to [radius], with the 3 px selection ring painted on top
  /// when selected. The ring is a trailing overlay so toggling selection
  /// keeps [child]'s state (e.g. an open rename field).
  Widget _withRing(BuildContext context, BorderRadius radius, Widget child) {
    final scheme = Theme.of(context).colorScheme;
    return Stack(
      fit: StackFit.expand,
      children: [
        ClipRRect(borderRadius: radius, child: child),
        if (selected)
          IgnorePointer(
            child: DecoratedBox(
              key: const ValueKey('selection-ring'),
              decoration: BoxDecoration(
                borderRadius: radius,
                border: Border.all(color: scheme.primary, width: 3),
              ),
            ),
          ),
      ],
    );
  }

  // ---- folder --------------------------------------------------------------

  Widget _folder(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final body = highlighted
        ? scheme.primaryContainer
        : scheme.tertiaryContainer;
    final tabHeight = compact ? 6.0 : 10.0;
    final radius = BorderRadius.only(
      topRight: Radius.circular(compact ? 6 : 10),
      bottomLeft: Radius.circular(compact ? 6 : 10),
      bottomRight: Radius.circular(compact ? 6 : 10),
    );
    return Column(
      key: const ValueKey('face:folder'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FractionallySizedBox(
          widthFactor: 0.4,
          child: Container(
            height: tabHeight,
            decoration: BoxDecoration(
              color: selected ? scheme.primary : body,
              borderRadius: BorderRadius.vertical(
                top: Radius.circular(tabHeight / 2 + 2),
              ),
            ),
          ),
        ),
        Expanded(
          child: _withRing(
            context,
            radius,
            ColoredBox(
              color: body,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        compact ? 4 : 8,
                        compact ? 4 : 8,
                        compact ? 4 : 8,
                        0,
                      ),
                      child: _mosaic(context),
                    ),
                  ),
                  _nameStrip(context),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _mosaic(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final thumbs = info?.mosaic ?? const <String>[];
    final icon = Center(
      child: Icon(
        Icons.folder,
        size: _iconSize,
        color: scheme.onTertiaryContainer,
      ),
    );
    if (thumbs.isEmpty) return icon;
    final empty = Color.alphaBlend(
      scheme.onTertiaryContainer.withValues(alpha: 0.08),
      scheme.tertiaryContainer,
    );
    final slotRadius = BorderRadius.circular(compact ? 3 : 4);
    Widget slot(int i) {
      if (i >= thumbs.length) {
        return DecoratedBox(
          decoration: BoxDecoration(color: empty, borderRadius: slotRadius),
        );
      }
      return ClipRRect(
        key: const ValueKey('mosaic-slot'),
        borderRadius: slotRadius,
        child: ColoredBox(
          color: empty,
          child: Image.file(
            File(thumbs[i]),
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => const SizedBox.expand(),
          ),
        ),
      );
    }

    if (thumbs.length == 1) return SizedBox.expand(child: slot(0));
    final gap = compact ? 2.0 : 3.0;
    Widget row(int first) => Expanded(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: slot(first)),
          SizedBox(width: gap),
          Expanded(child: slot(first + 1)),
        ],
      ),
    );
    return Column(
      children: [
        row(0),
        SizedBox(height: gap),
        row(2),
      ],
    );
  }

  // ---- project -------------------------------------------------------------

  Widget _project(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final step = compact ? 3.0 : 5.0;
    final radius = BorderRadius.circular(compact ? 6 : 10);
    final edge = scheme.primary.withValues(alpha: 0.45);
    Widget layer(double offset, double alpha) => Positioned(
      left: offset,
      top: 2 * step - offset,
      right: 2 * step - offset,
      bottom: offset,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Color.alphaBlend(
            scheme.primary.withValues(alpha: alpha),
            scheme.surfaceContainerHigh,
          ),
          borderRadius: radius,
          border: Border.all(color: edge),
        ),
      ),
    );
    return Stack(
      key: const ValueKey('face:project'),
      children: [
        layer(2 * step, 0.10),
        layer(step, 0.06),
        Positioned(
          left: 0,
          top: 2 * step,
          right: 2 * step,
          bottom: 0,
          child: _withRing(
            context,
            radius,
            DecoratedBox(
              decoration: BoxDecoration(
                color: highlighted
                    ? scheme.primaryContainer
                    : scheme.surfaceContainerLow,
                borderRadius: radius,
                border: Border.all(color: edge, width: 1.5),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: EntryThumbnail(
                      entry: entry,
                      role: FolderRole.project,
                      iconSize: _iconSize,
                    ),
                  ),
                  _nameStrip(
                    context,
                    tint: scheme.primary.withValues(alpha: 0.08),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ---- file ----------------------------------------------------------------

  Widget _file(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(4);
    final tag = typeTag(entry.name);
    return KeyedSubtree(
      key: const ValueKey('face:file'),
      child: _withRing(
        context,
        radius,
        DecoratedBox(
          decoration: BoxDecoration(
            color: highlighted
                ? scheme.primaryContainer
                : scheme.surfaceContainerLow,
            borderRadius: radius,
            border: Border.all(color: scheme.outlineVariant),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    EntryThumbnail(entry: entry, iconSize: _iconSize),
                    if (tag != null)
                      Positioned(
                        right: compact ? 3 : 6,
                        bottom: compact ? 3 : 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: scheme.secondaryContainer,
                            borderRadius: BorderRadius.circular(3),
                          ),
                          child: Text(
                            tag,
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(
                                  color: scheme.onSecondaryContainer,
                                  fontWeight: FontWeight.w600,
                                ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              _nameStrip(context),
            ],
          ),
        ),
      ),
    );
  }
}
