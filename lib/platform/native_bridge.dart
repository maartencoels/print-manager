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

  /// Moves [paths] to the macOS Trash (never a permanent delete). Throws
  /// [PlatformException] (code `trash`, details = failed paths) if any fail.
  Future<void> trash(List<String> paths) =>
      _channel.invokeMethod<void>('trash', {'paths': paths});

  /// File paths currently on the general pasteboard; `[]` for non-file content.
  Future<List<String>> readPasteboardFiles() async {
    final r = await _channel.invokeListMethod<String>('readPasteboardFiles');
    return r ?? const [];
  }
}
