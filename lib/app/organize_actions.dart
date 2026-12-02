part of 'app_state.dart';

/// Organizer entry points (paste, move, trash, rename, new folder). They run
/// through [AppState.operations], never throw, and report failures in
/// [AppState.lastError]. Without a root they do nothing.
extension OrganizeActions on AppState {
  /// Pastes into the open folder; see [pasteInto].
  Future<void> paste({bool move = false}) async {
    final dest = currentFolder;
    if (dest == null) return;
    await pasteInto(dest, move: move);
  }

  /// Pastes the pasteboard's files into [dest] (hidden top-level items are
  /// skipped). With [move], sources inside the root are moved; sources outside
  /// it are always copied.
  Future<void> pasteInto(String dest, {bool move = false}) async {
    final read = readPasteboard;
    if (_fileOps == null || read == null) return;
    final List<String> paths;
    try {
      paths = [
        for (final s in await read())
          if (!isHiddenName(p.basename(s))) s,
      ];
    } catch (e) {
      _fail('Couldn’t paste: $e');
      return;
    }
    if (paths.isEmpty) return;
    await moveOrCopy(paths, dest, copy: !move);
  }

  /// Puts the explicit selection on the pasteboard (nothing when empty;
  /// never the open folder).
  Future<void> copySelection() => copyPaths(selection.toList());

  /// Puts [paths] on the pasteboard; the root is never copied.
  Future<void> copyPaths(List<String> paths) async {
    final r = root;
    final write = writePasteboard;
    if (r == null || write == null) return;
    final targets = [
      for (final s in paths)
        if (!p.equals(s, r)) s,
    ];
    if (targets.isEmpty) return;
    try {
      await write(targets);
      await refreshPasteboard();
    } catch (e) {
      _fail('Couldn’t copy: $e');
    }
  }

  /// Drag and drop: moves (or copies) [sources] into [destDir].
  Future<void> moveOrCopy(
    List<String> sources,
    String destDir, {
    required bool copy,
  }) async {
    final r = root;
    if (r == null || sources.isEmpty) return;
    final verb = copy ? 'copy' : 'move';
    if (!_within(r, destDir)) {
      _reportErrors(
        verb,
        sources.length,
        'The destination is outside the '
        'root folder',
      );
      return;
    }
    // Cancel only matters for items that are copied: all of a copy, and
    // the outside-root items of a move (those are copied, never moved).
    final copies = copy || sources.any((s) => !_within(r, p.normalize(s)));
    await _runOp(
      verb,
      copy ? 'Copying' : 'Moving',
      sources.length,
      cancellable: copies,
      (ops, cancel, onProgress) => (copy ? ops.copy : ops.move)(
        sources,
        destDir,
        onClash: _resolveClash,
        cancel: cancel,
        onProgress: onProgress,
      ),
    );
  }

  /// Moves the explicit selection to the Trash. Never falls back to the open
  /// folder, never trashes the root.
  Future<void> trashSelection() => trashPaths(selection.toList());

  /// Moves [paths] to the Trash; the root is never trashed.
  Future<void> trashPaths(List<String> paths) async {
    final r = root;
    if (r == null) return;
    final targets = [
      for (final s in paths)
        if (!p.equals(s, r)) s,
    ];
    if (targets.isEmpty) return;
    await _runOp(
      'trash',
      'Moving to Trash',
      targets.length,
      (ops, _, _) => ops.trashItems(targets),
    );
  }

  /// Renames [path]; returns the error message (for the inline field, not
  /// [lastError]), or null on success (or when there is no root).
  Future<String?> renameItem(String path, String newName) async {
    final res = await _runOp(
      'rename',
      'Renaming',
      1,
      (ops, _, _) => ops.rename(path, newName),
      report: false,
    );
    if (res == null) return _lastOpError;
    return res.ok ? null : res.errors.first.message;
  }

  /// Creates `untitled folder` (or `… N`) in [inFolder] (default the open
  /// folder) and selects it if visible; returns its path, or null on failure.
  Future<String?> newFolder({String? inFolder}) async {
    final dir = inFolder ?? currentFolder;
    if (dir == null) return null;
    final res = await _runOp(
      'create',
      'New folder',
      1,
      (ops, _, _) => ops.newFolder(dir),
    );
    return res == null || res.created.isEmpty ? null : res.created.first;
  }

  /// ⇧⌘N / New Folder: creates the folder, then opens inline rename on it
  /// if its card is in the grid. Otherwise (another folder, or the flat
  /// "Include subfolders" grid, which shows no folders) it is just created.
  Future<void> newFolderAndRename({String? inFolder}) async {
    final path = await newFolder(inFolder: inFolder);
    if (path == null) return;
    if (!gridEntries.any((e) => p.equals(e.path, path))) return;
    // The card is hidden behind the viewer: close it first so the rename
    // field is visible, and select the new folder as it is without a viewer.
    if (viewerOpen) {
      closeViewer();
      select(path);
    }
    startRename(path);
  }

  Future<({ClashAction action, bool applyToAll})> _resolveClash(
    String name, {
    required bool isFolder,
    required bool more,
  }) {
    final r = clashResolver;
    if (r == null) {
      return Future.value((action: ClashAction.keepBoth, applyToAll: true));
    }
    return r(name, isFolder: isFolder, more: more);
  }

  static bool _within(String root, String path) =>
      p.equals(root, path) || p.isWithin(root, path);

  /// Runs [job] through the queue (tracked as activity), then syncs the
  /// index, overrides, open folder and selection. Returns null if nothing ran
  /// (no root) or the job threw.
  Future<OpResult?> _runOp(
    String verb,
    String label,
    int count,
    Future<OpResult> Function(
      FileOperations ops,
      CancelToken cancel,
      void Function(OpProgress) onProgress,
    )
    job, {
    bool report = true,
    bool cancellable = false,
  }) async {
    final ops = _fileOps;
    final r = root;
    _lastOpError = null;
    if (ops == null || r == null || currentFolder == null) return null;
    OpResult? res;
    await _track(() async {
      try {
        res = await operations.run(
          label,
          (c, onP) => job(ops, c, onP),
          cancellable: cancellable,
        );
      } catch (e) {
        _lastOpError = _describe(e);
      }
    }());
    if (_disposed) return res;
    final result = res;
    if (result == null) {
      if (report) _reportErrors(verb, count, _lastOpError ?? 'Unknown error');
      return null;
    }
    if (root == r && identical(_fileOps, ops)) await _afterOp(result, r);
    if (!result.ok && report) {
      _reportErrors(verb, result.errors.length, result.errors.first.message);
    }
    return result;
  }

  Future<void> _afterOp(OpResult res, String r) async {
    // The open folder follows a move; if trashed, go to the nearest
    // ancestor that still exists. Done before any await so a following
    // queued operation never sees a stale open folder.
    final open = currentFolder;
    if (open != null) {
      var cf = open;
      for (final m in res.moved.entries) {
        if (p.equals(cf, m.key) || p.isWithin(m.key, cf)) {
          cf = p.normalize(p.join(m.value, p.relative(cf, from: m.key)));
          break;
        }
      }
      if (res.trashed.any((t) => p.equals(t, cf) || p.isWithin(t, cf))) {
        while (!p.equals(cf, r) && !Directory(cf).existsSync()) {
          cf = p.dirname(cf);
        }
      }
      if (cf != open) {
        currentFolder = cf;
        _gridCache = null;
      }
    }

    // Project overrides follow moved folders; trashed ones are dropped.
    if (res.moved.isNotEmpty || res.trashed.isNotEmpty) {
      final next = rekeyOverrides(
        settings.projectOverrides,
        res.moved,
        res.trashed,
      );
      if (!mapEquals(next, settings.projectOverrides)) {
        settings.projectOverrides = next;
        try {
          await settings.save(settingsFile);
        } catch (e) {
          _fail(e);
        }
        _indexer?.setOverrides(Map.of(next));
      }
    }

    final indexer = _indexer;
    if (indexer != null) {
      await Future.wait([
        for (final f in res.touched)
          if (_within(r, f))
            _track(Future.sync(() => indexer.refreshFolder(f))),
      ]);
    }

    // Select the results that are visible in the open folder.
    if (res.created.isNotEmpty ||
        res.moved.isNotEmpty ||
        res.trashed.isNotEmpty) {
      final folder = currentFolder;
      bool visible(String path) =>
          folder != null &&
          (p.equals(p.dirname(path), folder) ||
              (includeSubfolders && p.isWithin(folder, path)));
      _clearSel();
      for (final path in [...res.created, ...res.moved.values]) {
        if (visible(path)) {
          _selection.add(path);
          _anchor = path;
        }
      }
    }
    _keepViewerSelected();
    _changed();
  }

  void _reportErrors(String verb, int n, String first) =>
      _fail('Couldn’t $verb $n item${n == 1 ? '' : 's'}: $first');

  static String _describe(Object e) {
    if (e is FileSystemException) {
      final os = e.osError?.message;
      return os == null || os.isEmpty ? e.message : os;
    }
    if (e is ArgumentError) return '${e.message}';
    return '$e';
  }
}
