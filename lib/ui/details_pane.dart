import 'dart:io';
import 'dart:isolate';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../app/app_state.dart';
import '../core/file_kind.dart';
import '../formats/three_mf.dart';
import '../index/records.dart';
import '../library/project_detection.dart';
import '../platform/file_actions.dart';
import '../server/server_status.dart';
import 'previews/image_preview.dart';
import 'previews/model_preview.dart';
import 'previews/pdf_preview.dart';
import 'previews/text_preview.dart';
import 'previews/web_preview.dart';

typedef CopyToPasteboard = Future<void> Function(List<String> paths);
typedef DestinationPicker = Future<String?> Function();

/// Asks for a folder, starting at the user's Desktop.
Future<String?> pickDesktopDirectory() => getDirectoryPath(
  initialDirectory: p.join(Platform.environment['HOME'] ?? '/', 'Desktop'),
);

Future<ThreeMfInfo?> _readThreeMfOffThread(String path) async {
  try {
    return await Isolate.run(() => readThreeMf(File(path).readAsBytesSync()));
  } catch (_) {
    return null; // no metadata section
  }
}

class DetailsPane extends StatefulWidget {
  const DetailsPane({
    super.key,
    required this.state,
    required this.actions,
    required this.copyToPasteboard,
    required this.server,
    this.onRetryServer,
    this.pickDirectory = pickDesktopDirectory,
    this.previewBuilder = defaultWebPreview,
  });

  final AppState state;
  final FileActions actions;
  final CopyToPasteboard copyToPasteboard;

  final ValueListenable<ServerStatus> server;
  final VoidCallback? onRetryServer;
  final DestinationPicker pickDirectory;
  final WebPreviewBuilder previewBuilder;

  @override
  State<DetailsPane> createState() => _DetailsPaneState();
}

class _DetailsPaneState extends State<DetailsPane> {
  final Map<String, Future<ThreeMfInfo?>> _meta = {};

  AppState get state => widget.state;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([state, widget.server]),
      builder: (context, _) {
        final path = state.selectedPath;
        final entry = path == null ? null : state.db?.get(path);
        if (entry == null) {
          return const Center(child: Text('Select a file or folder'));
        }
        return ListView(
          key: const ValueKey('details-list'),
          padding: const EdgeInsets.all(12),
          children: [
            ..._preview(entry),
            const SizedBox(height: 8),
            SelectableText(
              entry.name,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            ..._info(entry),
            const SizedBox(height: 8),
            _actions(entry),
            ..._body(entry),
          ],
        );
      },
    );
  }

  // ---- preview -----------------------------------------------------------

  List<Widget> _preview(EntryRecord e) {
    final server = widget.server.value;
    switch (e.kind) {
      case FileKind.stl:
      case FileKind.threeMf:
        return [
          ModelPreview(
            path: e.path,
            thumbPath: e.thumbPath,
            server: server,
            onRetry: widget.onRetryServer,
            webPreview: widget.previewBuilder,
          ),
        ];
      case FileKind.pdf:
        return [
          PdfPreview(
            path: e.path,
            server: server,
            onRetry: widget.onRetryServer,
            webPreview: widget.previewBuilder,
          ),
        ];
      case FileKind.image:
        return [ImagePreview(path: e.path)];
      case FileKind.text:
      case FileKind.markdown:
        return [
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 360),
            child: SingleChildScrollView(
              child: TextPreview(
                key: ValueKey('text:${e.path}'),
                path: e.path,
                markdown: e.kind == FileKind.markdown,
              ),
            ),
          ),
        ];
      case FileKind.folder:
        final thumb = e.thumbPath;
        return [
          SizedBox(
            height: 200,
            child: thumb == null
                ? const Center(child: Icon(Icons.folder, size: 64))
                : Image.file(
                    File(thumb),
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) =>
                        const Center(child: Icon(Icons.folder, size: 64)),
                  ),
          ),
        ];
      case FileKind.other:
        return [
          const SizedBox(
            key: ValueKey('generic-icon'),
            height: 120,
            child: Center(child: Icon(Icons.insert_drive_file, size: 64)),
          ),
        ];
    }
  }

  // ---- info --------------------------------------------------------------

  List<Widget> _info(EntryRecord e) {
    final lines = <String>[];
    if (e.kind == FileKind.folder) {
      lines.add('${state.fileCount(e.path)} files');
    } else {
      lines.add(_formatSize(e.size));
    }
    if (e.mtimeMs > 0) {
      lines.add(
        'Modified ${DateTime.fromMillisecondsSinceEpoch(e.mtimeMs).toString().split('.').first}',
      );
    }
    return [
      for (final l in lines)
        Text(l, style: Theme.of(context).textTheme.bodySmall),
      Text(
        e.path,
        style: Theme.of(context).textTheme.bodySmall,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
      ),
    ];
  }

  static String _formatSize(int b) {
    if (b < 1024) return '$b B';
    if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(1)} kB';
    if (b < 1024 * 1024 * 1024) {
      return '${(b / 1024 / 1024).toStringAsFixed(1)} MB';
    }
    return '${(b / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
  }

  // ---- actions -----------------------------------------------------------

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _guard(Future<void> Function() body) async {
    try {
      await body();
    } on FileActionException catch (e) {
      _snack(e.message);
    } catch (e) {
      _snack('$e');
    }
  }

  Widget _actions(EntryRecord e) {
    final isFolder = e.kind == FileKind.folder;
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        FilledButton(
          key: const ValueKey('action-open'),
          onPressed: () => _guard(() => widget.actions.open(e.path)),
          child: const Text('Open'),
        ),
        OutlinedButton(
          key: const ValueKey('action-reveal'),
          onPressed: () => _guard(() => widget.actions.reveal(e.path)),
          child: const Text('Show in Finder'),
        ),
        OutlinedButton(
          key: const ValueKey('action-copy'),
          onPressed: () => _guard(() => widget.copyToPasteboard([e.path])),
          child: const Text('Copy'),
        ),
        if (isFolder)
          OutlinedButton(
            key: const ValueKey('action-zip'),
            onPressed: _zipping ? null : () => _zip(e.path),
            child: _zipping
                ? const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      SizedBox(width: 8),
                      Text('Zipping…'),
                    ],
                  )
                : const Text('Zip'),
          ),
      ],
    );
  }

  bool _zipping = false;

  Future<void> _zip(String folder) => _guard(() async {
    final dest = await widget.pickDirectory();
    if (dest == null) return;
    if (mounted) setState(() => _zipping = true);
    try {
      final zip = await widget.actions.zipFolder(folder, dest);
      _snack('Created $zip');
    } finally {
      if (mounted) setState(() => _zipping = false);
    }
  });

  // ---- type specific body ------------------------------------------------

  List<Widget> _body(EntryRecord e) {
    if (e.kind == FileKind.threeMf) return [_threeMfMetadata(e)];
    if (e.kind != FileKind.folder) return const [];
    final role = state.roleOf(e.path);
    return [
      const SizedBox(height: 8),
      _overrideControls(e.path, role),
      if (role == FolderRole.project) ..._projectBody(e),
    ];
  }

  Widget _threeMfMetadata(EntryRecord e) {
    final future = _meta.putIfAbsent(
      '${e.path}|${e.mtimeMs}',
      () => _readThreeMfOffThread(e.path),
    );
    return FutureBuilder<ThreeMfInfo?>(
      future: future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Padding(
            padding: EdgeInsets.only(top: 12),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        final info = snap.data;
        if (info == null) return const SizedBox.shrink();
        final entries = info.metadata.entries.where((m) => m.value.isNotEmpty);
        if (entries.isEmpty && info.objectNames.isEmpty) {
          return const SizedBox.shrink();
        }
        return Padding(
          key: const ValueKey('threemf-metadata'),
          padding: const EdgeInsets.only(top: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final m in entries)
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: '${m.key}: ',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        TextSpan(text: m.value),
                      ],
                    ),
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              if (info.objectNames.isNotEmpty)
                Text('Objects: ${info.objectNames.join(', ')}'),
            ],
          ),
        );
      },
    );
  }

  String _projectName(String folder) {
    var d = p.dirname(folder);
    while (d != p.dirname(d)) {
      if (state.roleOf(d) == FolderRole.project) return p.basename(d);
      d = p.dirname(d);
    }
    return p.basename(p.dirname(folder));
  }

  Widget _overrideControls(String folder, FolderRole role) {
    final hasOverride = state.settings.projectOverrides.containsKey(folder);
    Future<void> set(bool? v) async {
      await state.setProjectOverride(folder, v);
      if (mounted) setState(() {});
    }

    return Wrap(
      spacing: 8,
      children: [
        if (role == FolderRole.project)
          TextButton(
            key: const ValueKey('override-not-project'),
            onPressed: () => set(false),
            child: const Text('Not a project'),
          )
        else if (role == FolderRole.part)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              'Part of ${_projectName(folder)}',
              key: const ValueKey('part-of-note'),
            ),
          )
        else
          TextButton(
            key: const ValueKey('override-treat-project'),
            onPressed: () => set(true),
            child: const Text('Treat as project'),
          ),
        if (hasOverride)
          TextButton(
            key: const ValueKey('override-reset'),
            onPressed: () => set(null),
            child: const Text('Reset to automatic'),
          ),
      ],
    );
  }

  List<Widget> _projectBody(EntryRecord project) {
    final db = state.db;
    if (db == null) return const [];
    final children = db
        .children(project.path)
        .where((c) => !isHiddenName(c.name))
        .toList();
    EntryRecord? readme;
    for (final c in children) {
      final lower = c.name.toLowerCase();
      if (lower == 'readme.md') {
        readme = c;
        break;
      }
      if (lower == 'readme.txt') readme ??= c;
    }
    final docs = [
      for (final c in children)
        if (c.kind == FileKind.text || c.kind == FileKind.markdown) c,
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final models = [
      for (final m in db.descendants(
        project.path,
        kinds: {FileKind.stl, FileKind.threeMf},
      ))
        if (!isHiddenName(m.name)) m,
    ]..sort((a, b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()));
    final theme = Theme.of(context);
    return [
      const Divider(),
      if (readme != null)
        TextPreview(
          key: ValueKey('readme:${readme.path}'),
          path: readme.path,
          markdown: readme.name.toLowerCase().endsWith('.md'),
        )
      else if (docs.isNotEmpty) ...[
        Text('Documents', style: theme.textTheme.titleSmall),
        for (final d in docs)
          ListTile(
            key: ValueKey('doc:${d.path}'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.description_outlined),
            title: Text(d.name),
            onTap: () => state.select(d.path),
          ),
      ],
      if (models.isNotEmpty) ...[
        const SizedBox(height: 8),
        Text('Model files', style: theme.textTheme.titleSmall),
        for (final m in models)
          ListTile(
            key: ValueKey('model:${m.path}'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.view_in_ar),
            title: Text(
              p.relative(m.path, from: project.path),
              overflow: TextOverflow.ellipsis,
            ),
            onTap: () => state.select(m.path),
            trailing: TextButton(
              key: ValueKey('open:${m.path}'),
              onPressed: () => _guard(() => widget.actions.open(m.path)),
              child: const Text('Open'),
            ),
          ),
      ],
    ];
  }
}
