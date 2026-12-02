import 'package:material_ui/material_ui.dart';

/// Fixed colours of the grid's folder, project and file cards ("sand and
/// teal", picked by the user). Selection and drop highlight still use the
/// app's [ColorScheme].
@immutable
class CardColors extends ThemeExtension<CardColors> {
  const CardColors({
    required this.folderBody,
    required this.folderTab,
    required this.folderSlot,
    required this.folderIcon,
    required this.projectEdge,
    required this.projectLayer,
    required this.projectLayerEdge,
    required this.projectBody,
    required this.projectStrip,
    required this.fileBody,
    required this.fileEdge,
    required this.tagBackground,
    required this.tagForeground,
  });

  final Color folderBody, folderTab, folderSlot, folderIcon;
  final Color projectEdge, projectLayer, projectLayerEdge, projectBody;
  final Color projectStrip;
  final Color fileBody, fileEdge, tagBackground, tagForeground;

  static const light = CardColors(
    folderBody: Color(0xFFEDE3D2),
    folderTab: Color(0xFFDCCBB0),
    folderSlot: Color(0xFFE0D3BD),
    folderIcon: Color(0xFF8C7752),
    projectEdge: Color(0xB30D7C7A),
    projectLayer: Color(0xFFD4ECE9),
    projectLayerEdge: Color(0x590D7C7A),
    projectBody: Color(0xFFF4FAF9),
    projectStrip: Color(0x1C0D7C7A),
    fileBody: Color(0xFFFFFFFF),
    fileEdge: Color(0xFFB9C3CF),
    tagBackground: Color(0xFFE3E9F0),
    tagForeground: Color(0xFF334155),
  );

  static const dark = CardColors(
    folderBody: Color(0xFF3B342A),
    folderTab: Color(0xFF4D4333),
    folderSlot: Color(0xFF4A4235),
    folderIcon: Color(0xFFA8977A),
    projectEdge: Color(0xB35FD0CB),
    projectLayer: Color(0xFF183331),
    projectLayerEdge: Color(0x595FD0CB),
    projectBody: Color(0xFF151D1D),
    projectStrip: Color(0x1C5FD0CB),
    fileBody: Color(0xFF1A1D22),
    fileEdge: Color(0xFF3D4654),
    tagBackground: Color(0xFF2B323D),
    tagForeground: Color(0xFFCBD5E1),
  );

  /// The theme's card colours, or the default for its brightness.
  static CardColors of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<CardColors>() ??
        (theme.brightness == Brightness.dark ? dark : light);
  }

  @override
  CardColors copyWith() => this;

  @override
  CardColors lerp(covariant CardColors? other, double t) {
    if (other == null) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return CardColors(
      folderBody: l(folderBody, other.folderBody),
      folderTab: l(folderTab, other.folderTab),
      folderSlot: l(folderSlot, other.folderSlot),
      folderIcon: l(folderIcon, other.folderIcon),
      projectEdge: l(projectEdge, other.projectEdge),
      projectLayer: l(projectLayer, other.projectLayer),
      projectLayerEdge: l(projectLayerEdge, other.projectLayerEdge),
      projectBody: l(projectBody, other.projectBody),
      projectStrip: l(projectStrip, other.projectStrip),
      fileBody: l(fileBody, other.fileBody),
      fileEdge: l(fileEdge, other.fileEdge),
      tagBackground: l(tagBackground, other.tagBackground),
      tagForeground: l(tagForeground, other.tagForeground),
    );
  }
}
