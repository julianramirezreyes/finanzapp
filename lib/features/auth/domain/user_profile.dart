/// The signed-in user's profile row, independent of how it is fetched.
class UserProfile {
  const UserProfile({
    required this.id,
    this.email = '',
    this.fullName = '',
    this.createdAt,
  });

  factory UserProfile.fromJson(Map<String, dynamic> json) => UserProfile(
    id: json['id'] as String,
    email: json['email'] as String? ?? '',
    fullName: json['full_name'] as String? ?? '',
    createdAt: json['created_at'] is String
        ? DateTime.tryParse(json['created_at'] as String)
        : null,
  );

  final String id;
  final String email;
  final String fullName;
  final DateTime? createdAt;
}
