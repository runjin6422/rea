class UserAccount {
  final String username;
  final String displayName;
  final String passwordHash;
  final String salt;
  final DateTime createdAt;

  const UserAccount({
    required this.username,
    required this.displayName,
    required this.passwordHash,
    required this.salt,
    required this.createdAt,
  });

  Map<String, dynamic> toJson() => {
        'username': username,
        'displayName': displayName,
        'passwordHash': passwordHash,
        'salt': salt,
        'createdAt': createdAt.millisecondsSinceEpoch,
      };

  factory UserAccount.fromJson(Map<String, dynamic> json) => UserAccount(
        username: json['username'] as String,
        displayName: json['displayName'] as String,
        passwordHash: json['passwordHash'] as String,
        salt: json['salt'] as String,
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          (json['createdAt'] as num).toInt(),
        ),
      );
}
