import 'local_server.dart';

/// State of the app's [LocalServer] as seen by the UI.
sealed class ServerStatus {
  const ServerStatus();
}

class ServerStarting extends ServerStatus {
  const ServerStarting();
}

class ServerReady extends ServerStatus {
  const ServerReady(this.server);
  final LocalServer server;
}

class ServerFailed extends ServerStatus {
  const ServerFailed(this.error);
  final Object error;
}
