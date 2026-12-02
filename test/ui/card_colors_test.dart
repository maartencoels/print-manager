import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:print_browser/ui/card_colors.dart';

void main() {
  Future<Color> folderBodyIn(WidgetTester tester, ThemeData theme) async {
    late Color colors;
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Builder(
          builder: (context) {
            colors = CardColors.of(context).folderBody;
            return const SizedBox();
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    return colors;
  }

  testWidgets('falls back to light or dark by brightness', (tester) async {
    expect(
      await folderBodyIn(tester, ThemeData()),
      CardColors.light.folderBody,
    );
    expect(
      await folderBodyIn(tester, ThemeData(brightness: Brightness.dark)),
      CardColors.dark.folderBody,
    );
  });

  testWidgets('uses the theme extension when present', (tester) async {
    expect(
      await folderBodyIn(
        tester,
        ThemeData(extensions: const [CardColors.dark]),
      ),
      CardColors.dark.folderBody,
    );
  });
}
