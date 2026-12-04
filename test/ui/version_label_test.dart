import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:print_browser/ui/version_label.dart';

void main() {
  testWidgets('renders injected text small, outlined, right-aligned', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: VersionLabel(text: 'v1.0.0 (42)')),
      ),
    );
    final finder = find.byKey(const ValueKey('version-label'));
    expect(finder, findsOneWidget);
    final text = tester.widget<Text>(finder);
    expect(text.data, 'v1.0.0 (42)');
    expect(text.style!.fontSize, lessThanOrEqualTo(11));
    final scheme = Theme.of(tester.element(finder)).colorScheme;
    expect(text.style!.color, scheme.outline);
    expect(text.textAlign, TextAlign.right);
  });
}
