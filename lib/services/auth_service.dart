import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../models/user_account.dart';
import 'secure_credential_service.dart';

class AuthResult {
  final bool success;
  final UserAccount? account;
  final String? errorMessage;

  const AuthResult({
    required this.success,
    this.account,
    this.errorMessage,
  });
}

class AuthService {
  final SecureCredentialService _secureStorage;

  AuthService(this._secureStorage);

  static String generateSalt() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    return base64UrlEncode(bytes);
  }

  static String hashPassword(String password, String salt) {
    final bytes = utf8.encode('$salt::$password::rea_player_v1');
    return sha256.convert(bytes).toString();
  }

  Future<List<UserAccount>> _loadAccounts() async {
    final raw = await _secureStorage.readRaw(_secureStorage.accountsKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((e) => UserAccount.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> _saveAccounts(List<UserAccount> accounts) async {
    await _secureStorage.writeRaw(
      _secureStorage.accountsKey,
      jsonEncode(accounts.map((e) => e.toJson()).toList()),
    );
  }

  Future<bool> hasAnyAccount() async {
    final accounts = await _loadAccounts();
    return accounts.isNotEmpty;
  }

  Future<UserAccount?> restoreSession() async {
    final activeUsername =
        await _secureStorage.readRaw(_secureStorage.sessionKey);
    if (activeUsername == null || activeUsername.isEmpty) return null;
    final accounts = await _loadAccounts();
    try {
      return accounts.firstWhere((a) => a.username == activeUsername);
    } catch (_) {
      return null;
    }
  }

  Future<AuthResult> register({
    required String username,
    required String displayName,
    required String password,
  }) async {
    final normalized = username.trim().toLowerCase();
    if (normalized.length < 3) {
      return const AuthResult(
        success: false,
        errorMessage: '아이디는 3자 이상 입력해 주세요.',
      );
    }
    if (password.length < 4) {
      return const AuthResult(
        success: false,
        errorMessage: '비밀번호는 4자 이상 입력해 주세요.',
      );
    }

    final accounts = await _loadAccounts();
    if (accounts.any((a) => a.username == normalized)) {
      return const AuthResult(
        success: false,
        errorMessage: '이미 등록된 아이디입니다.',
      );
    }

    final salt = generateSalt();
    final account = UserAccount(
      username: normalized,
      displayName: displayName.trim().isEmpty ? normalized : displayName.trim(),
      passwordHash: hashPassword(password, salt),
      salt: salt,
      createdAt: DateTime.now(),
    );
    accounts.add(account);
    await _saveAccounts(accounts);
    await _secureStorage.writeRaw(_secureStorage.sessionKey, account.username);
    return AuthResult(success: true, account: account);
  }

  Future<AuthResult> login({
    required String username,
    required String password,
  }) async {
    final normalized = username.trim().toLowerCase();
    final accounts = await _loadAccounts();
    UserAccount? found;
    for (final acc in accounts) {
      if (acc.username == normalized) {
        found = acc;
        break;
      }
    }
    if (found == null) {
      return const AuthResult(
        success: false,
        errorMessage: '존재하지 않는 계정입니다.',
      );
    }

    final candidate = hashPassword(password, found.salt);
    if (candidate != found.passwordHash) {
      return const AuthResult(
        success: false,
        errorMessage: '비밀번호가 올바르지 않습니다.',
      );
    }

    await _secureStorage.writeRaw(_secureStorage.sessionKey, found.username);
    return AuthResult(success: true, account: found);
  }

  Future<void> logout() async {
    await _secureStorage.deleteRaw(_secureStorage.sessionKey);
  }
}
