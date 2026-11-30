import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:print_browser/organize/file_operations.dart';
import 'package:print_browser/platform/native_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('print_browser/native');
  late List<MethodCall> calls;

  void mock(Future<Object?>? Function(MethodCall) handler) {
    calls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return handler(call);
        });
  }

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('trash sends method and paths', () async {
    mock((_) async => null);
    await NativeBridge().trash(['/a', '/b']);
    expect(calls.single.method, 'trash');
    expect(calls.single.arguments, {
      'paths': ['/a', '/b'],
    });
  });

  test('trash propagates PlatformException', () async {
    mock((_) async => throw PlatformException(code: 'trash', message: 'x'));
    expect(
      NativeBridge().trash(['/a']),
      throwsA(isA<PlatformException>()),
    );
  });

  test('trash is assignable to Trasher', () {
    final Trasher t = NativeBridge().trash;
    expect(t, isNotNull);
  });

  test('readPasteboardFiles returns paths', () async {
    mock((_) async => ['/a', '/b']);
    expect(await NativeBridge().readPasteboardFiles(), ['/a', '/b']);
    expect(calls.single.method, 'readPasteboardFiles');
  });

  test('readPasteboardFiles maps null to empty', () async {
    mock((_) async => null);
    expect(await NativeBridge().readPasteboardFiles(), isEmpty);
  });
}
