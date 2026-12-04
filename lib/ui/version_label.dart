import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// `dev` in debug/profile builds, `v<version> (<build>)` in release builds.
Future<String> versionLabelText() async {
  if (!kReleaseMode) return 'dev';
  final info = await PackageInfo.fromPlatform();
  return 'v${info.version} (${info.buildNumber})';
}

/// Small version/build label shown under the folder tree.
class VersionLabel extends StatelessWidget {
  const VersionLabel({super.key, this.text});

  /// Injected in tests; resolved via [versionLabelText] when null.
  final String? text;

  @override
  Widget build(BuildContext context) {
    final injected = text;
    if (injected != null) return _label(context, injected);
    return FutureBuilder<String>(
      future: versionLabelText(),
      builder: (context, snap) => snap.hasData
          ? _label(context, snap.data!)
          : const SizedBox.shrink(),
    );
  }

  Widget _label(BuildContext context, String value) => SizedBox(
    width: double.infinity,
    child: Padding(
      padding: const EdgeInsets.all(4),
      child: Text(
        value,
        key: const ValueKey('version-label'),
        textAlign: TextAlign.right,
        style: TextStyle(
          fontSize: 11,
          color: Theme.of(context).colorScheme.outline,
        ),
      ),
    ),
  );
}
