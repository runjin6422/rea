import '../../models/nas_server.dart';
import 'nas_client.dart';
import 'sftp_nas_client.dart';
import 'smb_nas_client.dart';
import 'webdav_nas_client.dart';

class NasConnectionAttempt {
  final NasClient client;
  final bool usedExternalEndpoint;

  const NasConnectionAttempt({
    required this.client,
    required this.usedExternalEndpoint,
  });
}

class NasClientFactory {
  static NasClient createClient(
    NasServer server,
    NasCredentials credentials, {
    required bool useExternal,
  }) {
    final host = useExternal && server.hasExternalEndpoint
        ? server.externalHost!.trim()
        : server.host.trim();
    final port = useExternal && server.hasExternalEndpoint
        ? (server.externalPort ?? server.port)
        : server.port;

    switch (server.protocol) {
      case NasProtocol.smb:
        return SmbNasClient(
          host: host,
          username: server.username,
          password: credentials.password,
          domain: server.domain,
          basePath: server.basePath,
        );
      case NasProtocol.webdav:
        return WebDavNasClient(
          host: host,
          port: port,
          useHttps: server.useHttps,
          allowSelfSignedCert: server.allowSelfSignedCert,
          username: server.username,
          password: credentials.password,
          basePath: server.basePath,
        );
      case NasProtocol.sftp:
        return SftpNasClient(
          host: host,
          port: port,
          username: server.username,
          password: credentials.password,
          privateKey: credentials.privateKey,
          basePath: server.basePath,
        );
    }
  }

  /// Connects using the preferred endpoint (LAN or External), automatically failing over
  /// to the secondary endpoint when configured.
  static Future<NasConnectionAttempt> connectWithFailover(
    NasServer server,
    NasCredentials credentials,
  ) async {
    final primaryExternal = server.preferExternal && server.hasExternalEndpoint;
    final primaryClient = createClient(
      server,
      credentials,
      useExternal: primaryExternal,
    );

    try {
      await primaryClient.connect();
      return NasConnectionAttempt(
        client: primaryClient,
        usedExternalEndpoint: primaryExternal,
      );
    } catch (primaryError) {
      await primaryClient.close();
      if (!server.hasExternalEndpoint) {
        rethrow;
      }

      // Automatic failover between LAN and External address.
      final fallbackExternal = !primaryExternal;
      final fallbackClient = createClient(
        server,
        credentials,
        useExternal: fallbackExternal,
      );
      try {
        await fallbackClient.connect();
        return NasConnectionAttempt(
          client: fallbackClient,
          usedExternalEndpoint: fallbackExternal,
        );
      } catch (_) {
        await fallbackClient.close();
        rethrow;
      }
    }
  }
}
