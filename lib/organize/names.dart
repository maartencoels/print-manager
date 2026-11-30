/// Splits [name] at its last extension dot; dotless and leading-dot names
/// have no extension.
(String, String) _split(String name) {
  final dot = name.lastIndexOf('.');
  if (dot <= 0) return (name, '');
  return (name.substring(0, dot), name.substring(dot));
}

/// `"name n.ext"` (folders / dotless names: `"name n"`). Pass [isFolder] so a
/// dot inside a folder name is not taken for an extension.
String numberedName(String name, int n, {bool isFolder = false}) {
  if (isFolder) return '$name $n';
  final (stem, ext) = _split(name);
  return '$stem $n$ext';
}

/// `"name copy.ext"` for n == 1, else `"name copy n.ext"`.
String copyName(String name, int n, {bool isFolder = false}) {
  final (stem, ext) = isFolder ? (name, '') : _split(name);
  return n == 1 ? '$stem copy$ext' : '$stem copy $n$ext';
}

/// Null when [name] is acceptable for rename, else the message to show.
String? validateNewName(String name) {
  if (name.trim().isEmpty) return 'Name can’t be empty';
  if (name.contains('/')) return 'Name can’t contain “/”';
  if (name.startsWith('.')) return 'Name can’t start with “.”';
  return null;
}
