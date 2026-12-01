import 'dart:convert';

class VaultItem {
  final String id;
  final String accountId;
  final String title;
  final String data; // JSON string
  final bool isCard;
  final DateTime createdAt;

  VaultItem({
    required this.id,
    required this.accountId,
    required this.title,
    required this.data,
    required this.isCard,
    required this.createdAt,
  });

  factory VaultItem.fromJson(Map<String, dynamic> json) {
    return VaultItem(
      id: json['id'],
      accountId: json['account_id'],
      title: json['title'],
      data: json['data'],
      isCard: json['is_card'],
      createdAt: DateTime.parse(json['created_at']),
    );
  }

  Map<String, dynamic> get parsedData {
    try {
      if (data.isEmpty) return {};
      return Map<String, dynamic>.from(jsonDecode(data));
    } catch (_) {
      return {};
    }
  }

  String get cardType => parsedData['card_type'] ?? 'debit';
  String get cardHolder => parsedData['holder'] ?? '';
  String get cardNumber => parsedData['number'] ?? '';
  String get cardExpiry => parsedData['expiry'] ?? '';

  /// Groups a card number in blocks of four: 1234567890123456 → 1234 5678 9012 3456.
  String get displayCardNumber => formatCardNumber(cardNumber);

  /// 0725 and 07/25 both read as 07/25.
  String get displayCardExpiry => formatCardExpiry(cardExpiry);
  String get cardCvv => parsedData['cvv'] ?? '';
  List<int> get cutoffDays {
    final days = parsedData['cutoff_days'];
    if (days == null) return [];
    if (days is List) return List<int>.from(days);
    return [];
  }

  int get installments => parsedData['installments'] ?? 1;
  double get totalDebt {
    final debt = parsedData['total_debt'];
    if (debt == null) return 0.0;
    return (debt as num).toDouble();
  }
}

/// Visual grouping only. The stored value is left as the user typed it.
String formatCardNumber(String raw) {
  final digits = raw.replaceAll(RegExp(r'\D'), '');
  if (digits.length < 8) return raw.trim();
  final groups = <String>[];
  for (var i = 0; i < digits.length; i += 4) {
    final end = i + 4 > digits.length ? digits.length : i + 4;
    groups.add(digits.substring(i, end));
  }
  return groups.join(' ');
}

/// Inserts the slash when the expiry was saved as four digits.
String formatCardExpiry(String raw) {
  final trimmed = raw.trim();
  if (trimmed.contains('/')) return trimmed;
  final digits = trimmed.replaceAll(RegExp(r'\D'), '');
  if (digits.length == 4) {
    return '${digits.substring(0, 2)}/${digits.substring(2)}';
  }
  return trimmed;
}
