import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:print_browser/ui/card_colors.dart';

void main() {
  Future<CardColors> colorsIn(WidgetTester tester, ThemeData theme) async {
    late CardColors colors;
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Builder(
          builder: (context) {
            colors = CardColors.of(context);
            return const SizedBox();
          },
        ),
      ),
    );
    return colors;
  }

  testWidgets('falls back to light or dark by brightness', (tester) async {
    expect(await colorsIn(tester, ThemeData()), same(CardColors.light));
    expect(
      await colorsIn(tester, ThemeData(brightness: Brightness.dark)),
      same(CardColors.dark),
    );
  });

  testWidgets('uses the theme extension when present', (tester) async {
    expect(
      await colorsIn(tester, ThemeData(extensions: const [CardColors.dark])),
      same(CardColors.dark),
    );
  });
}
