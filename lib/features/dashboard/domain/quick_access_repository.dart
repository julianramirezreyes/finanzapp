import 'package:finanzapp_v2/features/dashboard/domain/quick_access_selection.dart';

/// Copia remota (por usuario) de los accesos rápidos, para que la elección
/// sobreviva a reinstalar la app o cambiar de teléfono.
abstract interface class QuickAccessRepository {
  /// La selección guardada del usuario actual, o null si nunca guardó.
  Future<QuickAccessSelection?> fetch();

  /// Guarda la selección del usuario actual.
  Future<void> save(QuickAccessSelection selection);
}
