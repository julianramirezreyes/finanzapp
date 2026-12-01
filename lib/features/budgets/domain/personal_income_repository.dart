import 'package:finanzapp_v2/features/budgets/domain/personal_income.dart';

/// Named personal incomes that are not part of the household.
///
/// [replace] is the whole list for the caller: the server drops the previous
/// rows and stores [incomes] in order. An empty list clears them.
abstract interface class PersonalIncomeRepository {
  Future<List<PersonalIncome>> list();

  Future<List<PersonalIncome>> replace(List<PersonalIncome> incomes);
}
