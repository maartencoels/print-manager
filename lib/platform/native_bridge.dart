import 'package:flutter/services.dart';

/// Dart side of the `print_browser/native` method channel (see
/// macos/Runner/NativeBridge.swift).
class NativeBridge {
  NativeBridge([MethodChannel? channel])
      : _channel = channel ?? const MethodChannel('print_browser/native');

  final MethodChannel _channel;

  /// Text of a PDF via PDFKit. Throws [PlatformException] if the file is
  /// unreadable or locked.
  Future<String> pdfText(String path) async =>
      (await _channel.invokeMethod<String>('pdfText', {'path': path})) ?? '';

  Future<void> copyToPasteboard(List<String> paths) =>
      _channel.invokeMethod<void>('copyToPasteboard', {'paths': paths});
}
