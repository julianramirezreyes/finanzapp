/// One named personal income that stays outside the household
/// (a business, a side job, a personal deal).
class PersonalIncome {
  final String id;
  final String name;
  final double amount;
  final int displayOrder;

  const PersonalIncome({
    required this.id,
    required this.name,
    required this.amount,
    this.displayOrder = 0,
  });

  factory PersonalIncome.fromJson(Map<String, dynamic> json) {
    return PersonalIncome(
      id: json['id'] as String,
      name: json['name'] as String,
      amount: (json['amount'] as num).toDouble(),
      displayOrder: (json['display_order'] as num?)?.toInt() ?? 0,
    );
  }
}
