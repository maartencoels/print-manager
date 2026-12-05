/// Runs the bundled OpenSCAD binary as a child process.
///
/// Verified CLI (Task 2, snapshot 2026.12.04), used exactly:
///   [exe, '--backend=manifold', '--export-format=binstl',
///    ('-p', json, '-P', set)?, '-o', out, scadPath]
/// The render log goes to stderr, stdout is empty, exit 0 on success. An
/// unknown `-P` set is silently ignored.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:print_browser/scad/param_sets.dart';
import 'package:print_browser/scad/param_sets.dart' as sets show sidecarStamp;

sealed class ScadResult {}

class ScadOk extends ScadResult {
  ScadOk(this.stlPath);
  final String stlPath;
}

class ScadEmpty extends ScadResult {
  ScadEmpty(this.log);
  final String log;
}

/// Includes timeouts ("Timed out after Ns").
class ScadError extends ScadResult {
  ScadError(this.log);
  final String log;
}

class ScadCancelled extends ScadResult {}

class ScadUnavailable extends ScadResult {}

/// Shown wherever a scad cannot render because the app has no OpenSCAD.
/// Release builds always bundle it (scripts/release.sh fetches it first), so
/// this is a development-build message.
const openScadMissingMessage =
    'OpenSCAD is missing from this build. Download it with '
    'scripts/fetch-deps.sh, then rebuild the app.';

class RenderCancel {
  final _completer = Completer<void>();
  void cancel() {
    if (!_completer.isCompleted) _completer.complete();
  }

  bool get isCancelled => _completer.isCompleted;
  Future<void> get whenCancelled => _completer.future;
}

abstract interface class ScadRenderService {
  bool get available;

  /// Renders with the effective set (the [remembered] one if the sidecar has
  /// it, else the first), or file values if there is none. Cached.
  Future<ScadResult> renderDefault(
    String scadPath, {
    String? remembered,
    Duration timeout = const Duration(seconds: 120),
  });

  /// Renders [values] (all as encoded strings) to a fresh file under the
  /// generated dir.
  Future<ScadResult> renderValues(
    String scadPath,
    Map<String, String> values, {
    RenderCancel? cancel,
  });

  /// Cache key part for a scad's sidecar; see [sets.sidecarStamp].
  int sidecarStamp(String scadPath, {String? remembered});
}

/// Env PRINT_MANAGER_OPENSCAD, else the copy bundled in the app's Resources.
/// Null if that is not a file.
String? locateBundledOpenScad() {
  final env = Platform.environment['PRINT_MANAGER_OPENSCAD'];
  final path = (env != null && env.isNotEmpty)
      ? env
      : p.normalize(
          p.join(
            p.dirname(Platform.resolvedExecutable),
            '..',
            'Resources',
            'OpenSCAD.app',
            'Contents',
            'MacOS',
            'OpenSCAD',
          ),
        );
  return File(path).existsSync() ? path : null;
}

// ignore_for_file: prefer_initializing_formals

class OpenScadRenderer implements ScadRenderService {
  OpenScadRenderer({
    required String? executable,
    required String cacheDir,
    int maxDefaultJobs = 2,
    Map<String, String>? environment,
  }) : _environment = environment,
       _exe = executable,
       _cacheDir = cacheDir,
       _maxDefaultJobs = maxDefaultJobs;

  /// Locates the bundled binary and probes `--version` (15 s timeout). An
  /// unusable binary yields an unavailable renderer; never throws.
  static Future<OpenScadRenderer> create({required String cacheDir}) async {
    await _pruneCache(cacheDir);
    var exe = locateBundledOpenScad();
    if (exe != null) {
      try {
        final r = await Process.run(exe, [
          '--version',
        ]).timeout(const Duration(seconds: 15));
        if (r.exitCode != 0) exe = null;
      } catch (_) {
        exe = null;
      }
    }
    return OpenScadRenderer(executable: exe, cacheDir: cacheDir);
  }

  /// Run before the renderer is used: removes `generated/` (Generate results
  /// and their `out/` copies, which only live for one app run), leftover
  /// `*.tmp.stl` files, and default renders not modified in 30 days. IO
  /// errors are ignored.
  static Future<void> _pruneCache(String cacheDir) async {
    Future<void> quietly(Future<void> Function() f) async {
      try {
        await f();
      } catch (_) {}
    }

    await quietly(() async {
      final generated = Directory(p.join(cacheDir, 'generated'));
      if (await generated.exists()) await generated.delete(recursive: true);
    });
    await quietly(() async {
      final defaults = Directory(p.join(cacheDir, 'default'));
      if (!await defaults.exists()) return;
      final cutoff = DateTime.now().subtract(const Duration(days: 30));
      await for (final e in defaults.list(followLinks: false)) {
        if (e is! File || !e.path.endsWith('.stl')) continue;
        await quietly(() async {
          if (e.path.endsWith('.tmp.stl') ||
              (await e.lastModified()).isBefore(cutoff)) {
            await e.delete();
          }
        });
      }
    });
  }

  final Map<String, String>? _environment;
  final String? _exe;
  final _inFlight = <String, Future<ScadResult>>{};
  final String _cacheDir;
  final int _maxDefaultJobs;
  int _activeDefault = 0;
  final _waiting = <Completer<void>>[];
  int _counter = 0;

  @override
  bool get available => _exe != null;

  @override
  int sidecarStamp(String scadPath, {String? remembered}) =>
      sets.sidecarStamp(scadPath, remembered: remembered);

  Future<void> _acquire() async {
    if (_activeDefault < _maxDefaultJobs) {
      _activeDefault++;
      return;
    }
    final c = Completer<void>();
    _waiting.add(c);
    await c.future; // the slot is handed over without decrementing
  }

  void _release() {
    if (_waiting.isNotEmpty) {
      _waiting.removeAt(0).complete();
    } else {
      _activeDefault--;
    }
  }

  @override
  Future<ScadResult> renderDefault(
    String scadPath, {
    String? remembered,
    Duration timeout = const Duration(seconds: 120),
  }) async {
    if (_exe == null) return ScadUnavailable();
    final stat = File(scadPath).statSync();
    if (stat.type != FileSystemEntityType.file) {
      return ScadError('File not found: $scadPath');
    }
    final key = sha1
        .convert(
          utf8.encode(
            '$scadPath|${stat.size}|${stat.modified.millisecondsSinceEpoch}'
            '|${sidecarStamp(scadPath, remembered: remembered)}',
          ),
        )
        .toString();
    final out = p.join(_cacheDir, 'default', '$key.stl');
    if (_isValidStl(out)) return ScadOk(out);
    // Duplicate requests for the same key share one render.
    return _inFlight[key] ??=
        _renderDefaultUncached(scadPath, out, timeout, remembered).whenComplete(
          () {
            // Block body: returning the removed future would make it await itself.
            _inFlight.remove(key);
          },
        );
  }

  Future<ScadResult> _renderDefaultUncached(
    String scadPath,
    String out,
    Duration timeout,
    String? remembered,
  ) async {
    await _acquire();
    try {
      if (_isValidStl(out)) return ScadOk(out);
      final sidecar = sidecarPathFor(scadPath);
      String? name;
      try {
        name = effectiveSetName(ParamSets.read(sidecar), remembered);
      } on FormatException {
        name = null; // unparsable sidecar: render with file values
      } on FileSystemException {
        name = null;
      }
      return await _run(
        scadPath,
        out,
        paramFile: name != null ? sidecar : null,
        setName: name ?? '',
        timeout: timeout,
      );
    } finally {
      _release();
    }
  }

  @override
  Future<ScadResult> renderValues(
    String scadPath,
    Map<String, String> values, {
    RenderCancel? cancel,
  }) async {
    if (_exe == null) return ScadUnavailable();
    if (cancel?.isCancelled ?? false) return ScadCancelled();
    final id = '${DateTime.now().millisecondsSinceEpoch}-${_counter++}';
    final out = p.join(_cacheDir, 'generated', '$id.stl');
    final json = p.join(_cacheDir, 'generated', '$id.json');
    Directory(p.dirname(json)).createSync(recursive: true);
    try {
      ParamSets()
        ..put('PrintManager', values)
        ..write(json);
      return await _run(
        scadPath,
        out,
        paramFile: json,
        setName: 'PrintManager',
        timeout: const Duration(seconds: 120),
        cancel: cancel,
      );
    } finally {
      try {
        File(json).deleteSync();
      } catch (_) {}
    }
  }

  bool _isValidStl(String path) {
    try {
      return File(path).lengthSync() > 84;
    } catch (_) {
      return false;
    }
  }

  Future<ScadResult> _run(
    String scadPath,
    String finalOut, {
    required String? paramFile,
    required String setName,
    required Duration timeout,
    RenderCancel? cancel,
  }) async {
    Directory(p.dirname(finalOut)).createSync(recursive: true);
    // Render to a temp name and rename on success, so a partial file is never
    // mistaken for a finished one.
    final out =
        '${finalOut.substring(0, finalOut.length - 4)}.${_counter++}.tmp.stl';
    final args = [
      '--backend=manifold',
      '--export-format=binstl',
      if (paramFile != null) ...['-p', paramFile, '-P', setName],
      '-o',
      out,
      scadPath,
    ];
    final Process proc;
    try {
      proc = await Process.start(
        _exe!,
        args,
        workingDirectory: p.dirname(scadPath),
        // Never inherit OPENSCADPATH (system library folders are not searched).
        // OpenSCAD's own ~/Documents/OpenSCAD/libraries cannot be disabled.
        includeParentEnvironment: false,
        environment: {
          for (final e in (_environment ?? Platform.environment).entries)
            if (e.key != 'OPENSCADPATH') e.key: e.value,
        },
      );
    } on ProcessException catch (e) {
      return ScadError('Could not start OpenSCAD: ${e.message}');
    }

    // Drain both pipes so the child never blocks on a full buffer.
    final logBuf = StringBuffer();
    Future<void> drain(Stream<List<int>> s) => s
        .transform(const Utf8Decoder(allowMalformed: true))
        .forEach(logBuf.write);
    final drains = [drain(proc.stdout), drain(proc.stderr)];

    var exited = false;
    final exit = proc.exitCode.whenComplete(() => exited = true);
    String? killedFor;
    Future<void> kill(String why) async {
      if (exited) return;
      killedFor = why;
      proc.kill();
      await exit.timeout(
        const Duration(seconds: 2),
        onTimeout: () {
          proc.kill(ProcessSignal.sigkill);
          return exit;
        },
      );
    }

    final timer = Timer(timeout, () => unawaited(kill('timeout')));
    unawaited(cancel?.whenCancelled.then((_) => kill('cancel')));
    final code = await exit;
    timer.cancel();
    await Future.wait(drains).catchError((_) => <void>[]);

    void deleteOut() {
      try {
        File(out).deleteSync();
      } catch (_) {}
    }

    switch (killedFor) {
      case 'cancel':
        deleteOut();
        return ScadCancelled();
      case 'timeout':
        deleteOut();
        final secs = timeout.inMilliseconds / 1000;
        return ScadError(
          'Timed out after ${secs == secs.roundToDouble() ? secs.round() : secs}s',
        );
    }
    final log = logBuf.toString();
    if (code == 0 && _isValidStl(out)) {
      File(out).renameSync(finalOut);
      return ScadOk(finalOut);
    }
    deleteOut();
    if (RegExp(
      r'top.level object is empty|no top.level geometry',
      caseSensitive: false,
    ).hasMatch(log)) {
      return ScadEmpty(log);
    }
    return ScadError(
      log.length > 4000 ? log.substring(log.length - 4000) : log,
    );
  }
}
