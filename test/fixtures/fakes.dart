import 'package:print_browser/index/indexer.dart';
import 'package:print_browser/platform/file_actions.dart';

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
  final overrides = <Map<String, bool>>[];
  @override
  Stream<void> get changes => const Stream.empty();
  @override
  void setOverrides(Map<String, bool> o) => overrides.add(o);
  @override
  Future<ScanStats> scan() async => const ScanStats();
  @override
  void dispose() {}
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}
