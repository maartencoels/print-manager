import 'package:material_ui/material_ui.dart';

import '../../server/server_status.dart';

/// Shown by WebView-based previews when the local server failed to start.
class ViewerUnavailable extends StatelessWidget {
  const ViewerUnavailable({super.key, required this.failure, this.onRetry});
  final ServerFailed failure;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Viewer unavailable: ${failure.error}',
          key: const ValueKey('viewer-unavailable'),
          textAlign: TextAlign.center,
        ),
        if (onRetry != null)
          TextButton(
            key: const ValueKey('viewer-retry'),
            onPressed: onRetry,
            child: const Text('Retry'),
          ),
      ],
    ),
  );
}
