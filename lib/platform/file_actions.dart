import 'dart:io';

typedef ProcessRunner = Future<ProcessResult> Function(
  String exe,
  List<String> args,
);

class FileActionException implements Exception {
  FileActionException(this.message);
  final String message;
  @override
  String toString() => 'FileActionException: $message';
}

class FileActions {
  FileActions({ProcessRunner? run}) : _run = run ?? Process.run;

  final ProcessRunner _run;

  Future<void> open(String path) => _openWith([path], 'open');

  Future<void> reveal(String path) => _openWith(['-R', path], 'reveal');

  Future<void> _openWith(List<String> args, String what) async {
    final result = await _run('/usr/bin/open', args);
    if (result.exitCode != 0) {
      throw FileActionException(
        'Could not $what ${args.last} (exit code ${result.exitCode}): '
        '${result.stderr}',
      );
    }
  }
}
