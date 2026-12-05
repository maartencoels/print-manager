import 'dart:async';

import 'package:print_browser/core/file_kind.dart';
import 'package:print_browser/index/indexer.dart';
import 'package:print_browser/index/records.dart';
import 'package:print_browser/platform/file_actions.dart';
import 'package:print_browser/scad/openscad_renderer.dart';
import 'package:print_browser/scad/param_sets.dart' as sets show sidecarStamp;
import 'package:print_browser/server/local_server.dart';

class FakeServer implements LocalServer {
  @override
  Uri viewerUri(String f) => Uri.parse('http://x/viewer?f=$f');
  @override
  Uri fileUri(String f) => Uri.parse('http://x/file?p=$f');
  @override
  Uri generatedViewerUri(String f) => Uri.parse('http://x/viewer?g=$f');
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class FakeActions implements FileActions {
  final calls = <String>[];
  Object? error;
  @override
  Future<void> open(String path) async {
    calls.add('open:$path');
    if (error != null) throw error!;
  }

  @override
  Future<void> reveal(String path) async => calls.add('reveal:$path');
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class FakeIndexer implements Indexer {
  Object? scanError;
  final calls = <String>[];
  final overrides = <Map<String, bool>>[];

  /// Called after recording a refresh (e.g. to update a test index).
  void Function(String folder)? onRefresh;
  final _c = Stream<void>.empty();
  @override
  Future<ScanStats> scan() async {
    calls.add('scan');
    if (scanError != null) throw scanError!;
    return const ScanStats();
  }

  @override
  Future<ScanStats> refreshFolder(String folder) async {
    calls.add('refresh:$folder');
    onRefresh?.call(folder);
    return const ScanStats();
  }

  @override
  void requeueScad(String path) => calls.add('requeue:$path');

  @override
  Stream<void> get changes => _c;
  @override
  void setOverrides(Map<String, bool> o) {
    overrides.add(o);
    calls.add('overrides:$o');
  }

  @override
  void dispose() {}
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

EntryRecord rec(String path, FileKind kind, {String? thumb, int mtimeMs = 1}) {
  final i = path.lastIndexOf('/');
  return EntryRecord(
    path: path,
    parent: path.substring(0, i),
    name: path.substring(i + 1),
    kind: kind,
    size: 1,
    mtimeMs: mtimeMs,
    thumbPath: thumb,
  );
}

/// Scripted [ScadRenderService]. `results` is keyed by scad path; a path
/// without an entry renders as [ScadEmpty].
class FakeScadRenderer implements ScadRenderService {
  final results = <String, ScadResult>{};
  final calls = <({String path, String? remembered})>[];

  /// A path with a completer here does not finish rendering until the
  /// completer does.
  final holds = <String, Completer<void>>{};
  @override
  bool available = true;

  @override
  Future<ScadResult> renderDefault(
    String scadPath, {
    String? remembered,
    Duration timeout = const Duration(seconds: 120),
  }) async {
    calls.add((path: scadPath, remembered: remembered));
    await holds[scadPath]?.future;
    return results[scadPath] ?? ScadEmpty('');
  }

  @override
  Future<ScadResult> renderValues(
    String scadPath,
    Map<String, String> values, {
    RenderCancel? cancel,
  }) async {
    valueCalls.add((path: scadPath, values: values, cancel: cancel));
    final hold = valueHolds.isEmpty ? null : valueHolds.removeAt(0);
    if (hold != null) {
      await Future.any([hold.future, ?cancel?.whenCancelled]);
      if (cancel?.isCancelled ?? false) return ScadCancelled();
    }
    return valueResult ?? ScadOk('$scadPath.generated.stl');
  }

  /// Every [renderValues] call, in order.
  final valueCalls =
      <({String path, Map<String, String> values, RenderCancel? cancel})>[];

  /// What [renderValues] returns (default: [ScadOk] for a made-up path).
  ScadResult? valueResult;

  /// Each [renderValues] call takes the next completer here (if any) and does
  /// not finish until it completes or the call is cancelled.
  final valueHolds = <Completer<void>>[];

  @override
  int sidecarStamp(String scadPath, {String? remembered}) =>
      sets.sidecarStamp(scadPath, remembered: remembered);
}
