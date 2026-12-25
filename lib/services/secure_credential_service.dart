import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../models/nas_server.dart';

class SecureCredentialService {
  static const String _serverPrefix = 'nas_cred_';
  static const String _accountsKey = 'rea_user_accounts';
  static const String _sessionKey = 'rea_active_session_user';

  final FlutterSecureStorage _storage;

  SecureCredentialService({FlutterSecureStorage? storage})
      : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(),
              iOptions: IOSOptions(
                accessibility: KeychainAccessibility.first_unlock,
              ),
            );

  Future<void> saveServerCredentials(
    String serverId,
    NasCredentials credentials,
  ) async {
    await _storage.write(
      key: '$_serverPrefix$serverId',
      value: jsonEncode(credentials.toJson()),
    );
  }

  Future<NasCredentials> getServerCredentials(String serverId) async {
    final raw = await _storage.read(key: '$_serverPrefix$serverId');
    if (raw == null || raw.isEmpty) {
      return const NasCredentials();
    }
    try {
      return NasCredentials.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return const NasCredentials();
    }
  }

  Future<void> deleteServerCredentials(String serverId) async {
    await _storage.delete(key: '$_serverPrefix$serverId');
  }

  Future<String?> readRaw(String key) => _storage.read(key: key);
  Future<void> writeRaw(String key, String value) =>
      _storage.write(key: key, value: value);
  Future<void> deleteRaw(String key) => _storage.delete(key: key);

  String get accountsKey => _accountsKey;
  String get sessionKey => _sessionKey;
}
