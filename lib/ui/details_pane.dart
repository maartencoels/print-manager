import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../app/app_state.dart';
import '../core/file_kind.dart';
import '../formats/three_mf.dart';
import '../index/records.dart';
import '../library/project_detection.dart';
import '../platform/file_actions.dart';
import '../scad/openscad_renderer.dart';
import '../scad/scad_customizer.dart';
import '../server/server_status.dart';
import 'format.dart';
import 'previews/image_preview.dart';
import 'previews/model_preview.dart';
import 'previews/pdf_preview.dart';
import 'previews/scad_customize_section.dart';
import 'previews/text_preview.dart';
import 'previews/web_preview.dart';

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
    required this.server,
    this.onRetryServer,
    this.previewBuilder = defaultWebPreview,
  });

  final AppState state;
  final FileActions actions;

  final ValueListenable<ServerStatus> server;
  final VoidCallback? onRetryServer;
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
        if (state.selection.length > 1) return _multiSummary(context);
        final path = state.detailsPath;
        var entry = path == null ? null : state.db?.get(path);
        // The indexer never stores a record for the root itself.
        if (entry == null && path != null && path == state.root) {
          entry = EntryRecord(
            path: path,
            parent: p.dirname(path),
            name: p.basename(path),
            kind: FileKind.folder,
            size: 0,
            mtimeMs: 0,
          );
        }
        if (entry == null) {
          return const Center(child: Text('Select a file or folder'));
        }
        final list = ListView(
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
            ..._body(entry),
          ],
        );
        if (entry.kind != FileKind.scad ||
            !isModelEntry(entry) ||
            state.scad?.available != true) {
          return list;
        }
        final scad = entry;
        return _ScadPane(
          key: ValueKey('scad-pane:${entry.path}'),
          customizer: state.customizerFor(entry.path),
          child: LayoutBuilder(
            builder: (context, box) => Column(
              children: [
                Expanded(child: list),
                _controlsBar(scad, maxHeight: box.maxHeight / 2),
              ],
            ),
          ),
        );
      },
    );
  }

  /// The Customize controls for [e], pinned under the scrolling details so
  /// they stay in view with many parameters. Empty until the form has loaded.
  /// At most [maxHeight] tall; the controls scroll inside when they don't fit.
  Widget _controlsBar(EntryRecord e, {required double maxHeight}) {
    final c = state.customizerFor(e.path);
    return ListenableBuilder(
      key: ValueKey('bar:${e.path}'),
      listenable: c,
      builder: (context, _) {
        if (c.params.isEmpty) return const SizedBox.shrink();
        return Column(
          key: const ValueKey('customize-bar'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Divider(height: 1),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: math.max(0, maxHeight - 1),
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                child: ScadCustomizeControls(customizer: c),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _multiSummary(BuildContext context) {
    var bytes = 0;
    for (final path in state.selection) {
      final e = state.db?.get(path);
      if (e != null && e.kind != FileKind.folder) bytes += e.size;
    }
    return Center(
      key: const ValueKey('multi-summary'),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${state.selection.length} items selected',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          Text(formatSize(bytes), style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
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
            onOpen: () => _guard(() => widget.actions.open(e.path)),
            webPreview: widget.previewBuilder,
            allow3d: !(state.viewerOpen && state.viewerPath == e.path),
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
      case FileKind.scad:
        return [_scadPreview(e, server)];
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

  Widget _scadPreview(EntryRecord e, ServerStatus server) {
    final renderer = state.scad;
    final available = renderer != null && renderer.available;
    if (!isModelEntry(e)) {
      return ConstrainedBox(
        key: const ValueKey('scad-source'),
        constraints: const BoxConstraints(minHeight: 120),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.code, size: 64),
            Text(
              available ? 'OpenSCAD source' : openScadMissingMessage,
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
    }
    ModelPreview preview(String? generated) => ModelPreview(
      path: e.path,
      thumbPath: e.thumbPath,
      server: server,
      onRetry: widget.onRetryServer,
      onOpen: () => _guard(() => widget.actions.open(e.path)),
      webPreview: widget.previewBuilder,
      allow3d: !(state.viewerOpen && state.viewerPath == e.path),
      generatedStl: generated,
    );
    if (!available) return preview(null);
    final customizer = state.customizerFor(e.path);
    return ListenableBuilder(
      listenable: customizer,
      builder: (context, _) => preview(customizer.generatedStl),
    );
  }

  // ---- info --------------------------------------------------------------

  List<Widget> _info(EntryRecord e) {
    final lines = <String>[];
    if (e.kind == FileKind.folder) {
      lines.add('${state.fileCount(e.path)} files');
    } else {
      lines.add(formatSize(e.size));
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

  // ---- type specific body ------------------------------------------------

  List<Widget> _body(EntryRecord e) {
    if (e.kind == FileKind.threeMf) return [_threeMfMetadata(e)];
    if (e.kind == FileKind.scad) {
      final renderer = state.scad;
      if (renderer == null || !renderer.available) return const [];
      return [
        _ScadBody(key: ValueKey('scad:${e.path}'), state: state, entry: e),
      ];
    }
    if (e.kind != FileKind.folder) return const [];
    final role = state.roleOf(e.path);
    return [
      const SizedBox(height: 8),
      if (e.path != state.root) _overrideControls(e.path, role),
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
        kinds: {FileKind.stl, FileKind.threeMf, FileKind.scad},
      ))
        if (!isHiddenName(m.name) && isModelEntry(m)) m,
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

/// The Customize fields for the selected `.scad` (only when it is a model,
/// i.e. it rendered to geometry). Loading and cancelling belong to
/// [_ScadPane]: this sits in the lazy list and may be dropped while the
/// pinned controls stay.
class _ScadBody extends StatefulWidget {
  const _ScadBody({super.key, required this.state, required this.entry});

  final AppState state;
  final EntryRecord entry;

  @override
  State<_ScadBody> createState() => _ScadBodyState();
}

class _ScadBodyState extends State<_ScadBody> {
  late final ScadCustomizer _customizer = widget.state.customizerFor(
    widget.entry.path,
  );
  // Reloads if the file or its sidecar (parameter sets) changed since the
  // last load; Export STL also calls ensureLoaded before it writes.
  late final Future<void> _loaded = _customizer.ensureLoaded();
  String? _indexError;

  @override
  void initState() {
    super.initState();
    // Without a thumbnail the index render failed or was empty; show why. If
    // it renders now (an earlier timeout, say), have the index render again.
    if (widget.entry.thumbPath == null) {
      final path = widget.entry.path;
      final state = widget.state;
      state.scad!
          .renderDefault(path, remembered: state.rememberedScadSet(path))
          .then((r) {
            if (r is ScadOk) state.requeueScad(path);
            if (mounted && r is ScadError) setState(() => _indexError = r.log);
          }, onError: (_) {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_indexError != null) _errorBox(theme, _indexError!),
        FutureBuilder<void>(
          future: _loaded,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            return ListenableBuilder(
              listenable: _customizer,
              builder: (context, _) {
                final c = _customizer;
                if (c.params.isNotEmpty) {
                  // A plain "OpenSCAD source" card has no form.
                  return isModelEntry(widget.entry)
                      ? ScadCustomizeFields(customizer: c)
                      : const SizedBox.shrink();
                }
                final loadError = c.status == CustomizeStatus.failed
                    ? c.error
                    : null;
                return loadError == null
                    ? const SizedBox.shrink()
                    : _errorBox(theme, loadError);
              },
            );
          },
        ),
      ],
    );
  }

  /// A selectable monospace box for OpenSCAD logs and load errors.
  static Widget _errorBox(ThemeData theme, String text) => Container(
    margin: const EdgeInsets.only(bottom: 8),
    padding: const EdgeInsets.all(8),
    constraints: const BoxConstraints(maxHeight: 200),
    color: theme.colorScheme.surfaceContainerHighest,
    child: SingleChildScrollView(
      child: SelectableText(
        text,
        style: const TextStyle(fontFamily: 'Menlo', fontSize: 12),
      ),
    ),
  );
}

/// Wraps the details of a customizable `.scad` (list plus pinned controls):
/// loads its form even if the list never builds the fields, and stops its
/// render when the pane stops showing this file.
class _ScadPane extends StatefulWidget {
  const _ScadPane({super.key, required this.customizer, required this.child});

  final ScadCustomizer customizer;
  final Widget child;

  @override
  State<_ScadPane> createState() => _ScadPaneState();
}

class _ScadPaneState extends State<_ScadPane> {
  @override
  void initState() {
    super.initState();
    widget.customizer.ensureLoaded().ignore();
  }

  @override
  void dispose() {
    widget.customizer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
