# FinanzApp v2 🚀

**FinanzApp v2** es una solución integral para la gestión de finanzas personales y del hogar, diseñada para ofrecer control total, transparencia y automatización. Construida con una arquitectura moderna y escalable, es una app Flutter que habla directamente con Supabase (Auth + PostgreSQL con RLS y funciones `fz_*`), sin servidor propio.

<p align="center">
  <img src="https://github.com/user-attachments/assets/97e29fcd-1bfd-4823-8995-1ec3efb07fbc" width="250"/>
  <img src="https://github.com/user-attachments/assets/ec46b0c5-23e6-4118-b800-09112f811420" width="250"/>
  <img src="https://github.com/user-attachments/assets/df651984-1f14-44d1-9ce9-c1709b503dcc" width="250"/>
</p>

<p align="center">
  <img src="https://github.com/user-attachments/assets/44164a85-5857-41aa-9ab8-34ac61814413" width="250"/>
  <img src="https://github.com/user-attachments/assets/57395b2a-b48f-4fdf-be82-afa54ed0abf9" width="250"/>
</p>


---

## 📋 Tabla de Contenidos

1. [Visión General](#-visión-general)
2. [Funcionalidades Principales](#-funcionalidades-principales)
3. [Stack Tecnológico](#-stack-tecnológico)
4. [Arquitectura del Proyecto](#-arquitectura-del-proyecto)
5. [Configuración de Desarrollo](#-configuración-de-desarrollo)
6. [Pruebas](#-pruebas)
7. [Migraciones de Base de Datos](#-migraciones-de-base-de-datos)
8. [Construcción y Despliegue](#-construcción-y-despliegue)
9. [Backend Go retirado](#-backend-go-retirado)
10. [Contribución](#-contribución)

---

## 🌟 Visión General

El proyecto nace de la necesidad de gestionar no solo gastos individuales, sino la compleja dinámica de las **finanzas compartidas** en pareja o con roomies. A diferencia de otras apps que solo permiten "dividir cuentas", FinanzApp v2 implementa un **Motor de Liquidación (Settlement Engine)** que permite cerrar meses, calcular deudas cruzadas y mantener un historial inmutable.

## 🔥 Funcionalidades Principales

### 🏡 Finanzas del Hogar (Household)

El corazón colaborativo de la aplicación.

- **Historial Unificado**: Visualiza ingresos y gastos de ambos miembros en una línea de tiempo compartida.
- **Snapshots Mensuales**: Cada cierre de mes genera una "foto" estática de las finanzas, evitando que cambios futuros alteren el historial pasado.
- **Motor de Liquidación**:
  - Calcula automáticamente quién le debe a quién basándose en splits configurables (50/50, Proporcional al ingreso, o Personalizado).
  - Estado de "Deudor/Acreedor" claro y conciso.
- **Transacciones Fantasma**: Opción "No afectar saldo" para registrar movimientos sin impactar las cuentas reales (ideal para tracking o auditoría).
- **Distribución de Gastos**: Muestra valores en dinero además de porcentajes en la configuración de presupuesto.
- **Disponibilidad Mensual**: Gráfico de assigned vs budgeted por categoría (Gastos, Ahorro, Inversión).

### 👤 Finanzas Personales

Gestión granular de tu dinero.

- **Presupuesto "Waterfall"**: Metodología de flujo de dinero: _Ingresos -> Gastos Fijos -> Ahorro -> Inversión -> Gastos Libres_.
- **Banner de Disponible**: Muestra cuánto dinero queda para presupuesto personal después de aporte al hogar.
- **Contribución por Pareja**: En el hogar, cada meta/gasto muestra cuánto aporta cada miembro según su proporción de ingresos.
- **Control Tributario (DIAN Colombia)**: 
  - Monitoreo automático de topes para declaración de renta.
  - **UVT Personalizable**: Valor UVT editable por el usuario para cálculos de declaración.
- **Bóveda de Cuentas (Vault)**:
  - Almacenamiento seguro de números de tarjetas, CVVs y fechas de vencimiento.
  - Tipos de tarjeta: Débito y Crédito.
  - Campos de fecha de corte y cuotas para tarjetas de crédito.
  - **Resumen de Deuda**: Panel mostrando deuda total y por tarjeta.
  - **Drag & Drop**: Reordenar tarjetas y cuentas dentro de la bóveda.
  - Interfaz protegida con opción de "Ocultar/Mostrar" y copiado rápido.
- **Pagar Tarjeta de Crédito**: Botón para registrar pagos de tarjetas desde la pantalla de transacciones.
- **Activos y Patrimonio**: Registro de vehículos, inmuebles y otros activos para el cálculo de patrimonio neto.

### ⚙️ Automatización y Utilidades

- **Pagos Recurrentes**: Sistema para detectar y sugerir/ejecutar pagos fijos mensuales.
- **Categorías Dinámicas**: Clasificación inteligente de gastos.
- **Modo Privacidad**: Oculta todos los saldos sensibles con un solo toque (ideal para usar la app en público).
- **Drag & Drop**: Reordenar cuentas en la pantalla de administración.

---

## 🛠 Stack Tecnológico

La aplicación sigue los principios de **Clean Architecture** para garantizar mantenibilidad y testabilidad.

- **Framework**: [Flutter](https://flutter.dev/) (Dart). Android es el objetivo principal.
- **Gestión de Estado**: [Riverpod](https://riverpod.dev/).
- **Navegación**: [GoRouter](https://pub.dev/packages/go_router).
- **Backend**: [Supabase](https://supabase.com/) vía `supabase_flutter`: Auth (JWT), PostgREST y funciones RPC.
- **Base de Datos**: PostgreSQL con **Row Level Security (RLS)**. Las tablas `finanzapp_*` no tienen permisos de escritura directos para el cliente: las escrituras pasan por funciones `fz_*` (`SECURITY DEFINER`, `search_path` fijo) que validan al usuario con `auth.uid()`.
- **Gráficos**: [FL Chart](https://pub.dev/packages/fl_chart).
- **Almacenamiento Seguro**: `flutter_secure_storage`.

### Base de Datos (tablas principales)

- `finanzapp_users`: Usuarios y perfiles.
- `finanzapp_accounts`: Cuentas bancarias y efectivo.
- `finanzapp_transactions`: Movimientos (Ingresos, Gastos, Transferencias).
- `finanzapp_households`: Grupos familiares.
- `finanzapp_settlements`: Historial de cierres de mes.
- `finanzapp_budgets`: Metas y presupuestos.
- `finanzapp_vault_items`: Información sensible de tarjetas y cuentas.
- `finanzapp_pockets`: Sub-cuentas dentro de cuentas principales.
- `finanzapp_assets`: Registro de activos para patrimonio.
- `finanzapp_user_tax_settings`: Configuración de UVT por usuario.

---

## 🏗 Arquitectura del Proyecto

```
Flutter (UI + Riverpod)  ->  Repository (interfaz)  ->  Supabase*Repository  ->  Supabase (Auth + PostgREST + RPC fz_*)  ->  PostgreSQL (RLS)
```

La UI nunca importa `supabase_flutter` (salvo el módulo de auth): lo hace cumplir un test de arquitectura. Los errores del servidor se traducen a `DataFailure` tipados.

### Aplicación (`lib/`)

Estructura basada en **Features**:

```
lib/
├── core/                   # Config (Supabase), datos/errores, tema, auth, invalidación
├── features/
│   ├── auth/               # Login y registro
│   ├── splash/             # Arranque: precarga acotada del dashboard
│   ├── dashboard/          # Pantalla principal, Resumen
│   ├── accounts/           # Cuentas, Bóveda, Bolsillos
│   ├── transactions/       # CRUD de movimientos
│   ├── household/          # Lógica de hogar y liquidación
│   ├── budgets/            # Presupuestos y Metas
│   ├── tax/                # Declaración de renta y UVT
│   ├── assets/             # Activos y Patrimonio
│   ├── automation/         # Pagos recurrentes
│   ├── history/            # Historial de transacciones
│   ├── periods/            # Períodos de liquidación
│   └── settings/           # Configuración de la app
├── shared/                 # Widgets reutilizables
└── main.dart               # Punto de entrada
```

### Supabase (`supabase/`)

```
supabase/
├── config.toml             # Stack local (supabase start)
├── migrations/             # Esquema, RLS y funciones fz_* (fuente de verdad)
├── rollback/               # *.down.sql manuales (nunca se ejecutan solos)
├── tests/                  # pgTAP
└── seed.sql
```

---

## 🚀 Configuración de Desarrollo

### Requisitos Previos

- **Flutter SDK**: Stable channel (3.10+).
- **Supabase CLI** y **Docker** (solo para el stack local y las pruebas SQL).
- **Git**.

### Ejecutar la app

```bash
git clone <url-del-repositorio>
cd finanzapp
flutter pub get
flutter run
```

Sin más parámetros la app usa el proyecto Supabase configurado por defecto en `lib/core/config/supabase_config.dart` (la anon key es una clave pública de cliente; la seguridad la dan RLS y los permisos de las funciones). Nunca guardes una `service_role` key, contraseñas de base de datos ni IPs de red local en el repositorio: `test/architecture/no_secrets_test.dart` lo verifica.

### Apuntar a otro proyecto Supabase (por ejemplo el stack local)

```bash
supabase start                      # levanta el stack local con Docker
supabase status                     # muestra la URL y la anon key locales
flutter run \
  --dart-define=SUPABASE_URL=http://127.0.0.1:54321 \
  --dart-define=SUPABASE_ANON_KEY=<anon key de supabase status>
```

Para un emulador Android usa la URL accesible desde el emulador (por ejemplo `http://10.0.2.2:54321`) solo en la línea de comandos, nunca en archivos versionados. Los valores locales pueden guardarse en `env/local.json` (ignorado por git; plantilla en `env/local.example.json`) y usarse con `--dart-define-from-file=env/local.json`.

---

## ✅ Pruebas

`flutter test` es el único comando de pruebas del repositorio (rápido, sin red ni Docker): cubre dominio, repositorios contra un cliente HTTP simulado, contratos compartidos y tests de arquitectura.

```bash
flutter test
flutter analyze
```

Pruebas que necesitan el stack local (no corren con `flutter test`):

```bash
# SQL: RLS, permisos y funciones fz_* con pgTAP
supabase db reset && supabase test db

# Suite en vivo contra el stack local (usuarios descartables, rechaza URLs no locales)
cp env/local.example.json env/local.json   # completar con supabase status
flutter test test_live --dart-define-from-file=env/local.json
```

Detalles de la suite en vivo y del procedimiento de migración en `docs/migration-runbook.md`.

---

## 🗄 Migraciones de Base de Datos

Las migraciones SQL viven en `supabase/migrations` (versionadas con timestamp, idempotentes) y son la única fuente de verdad del esquema.

```bash
supabase db reset        # recrea la base local aplicando todas las migraciones
supabase test db         # corre las pruebas pgTAP de supabase/tests
```

- Cada migración tiene su `down` manual en `supabase/rollback/` (peligroso, solo con respaldo previo).
- Toda tabla nueva `finanzapp_*` debe activar RLS y no dar permisos a `anon`/`authenticated` (guardado por pgTAP).
- Las migraciones se aplican en producción manualmente y con respaldo previo; el procedimiento, el registro de aplicaciones y el **simulacro de restauración** están en `docs/migration-runbook.md`.

---

## 📦 Construcción y Despliegue

### Android (APK)

```bash
flutter build apk --debug      # build/app/outputs/flutter-apk/app-debug.apk
flutter build apk --release    # build/app/outputs/flutter-apk/app-release.apk
```

El build usa los valores por defecto de `supabase_config.dart`; para otro proyecto añade `--dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=...`. Nota: la configuración de firma de release actual usa la clave de debug (`android/app/build.gradle.kts`); configura tu propia clave antes de distribuir.

### Web

```bash
flutter build web --release
```

La carpeta `build/web` contiene los archivos estáticos para cualquier hosting web.

No hay servidor propio que desplegar: el backend es Supabase.

---

## 🪦 Backend Go retirado

La API en Go (Render) fue retirada: toda la lógica vive ahora en políticas RLS y funciones `fz_*` en `supabase/migrations`. El código del backend se conserva en el repositorio `finanzapp-backend` bajo el tag `final-before-removal`. Para volver al estado de la app anterior a la eliminación del transporte HTTP usa el tag `pre-http-removal` de este repositorio (ver el simulacro de restauración en `docs/migration-runbook.md`).

---

## 🤝 Contribución

Este proyecto es personal pero abierto a mejoras. Si deseas contribuir:

1. Haz un Fork del proyecto.
2. Crea una rama (`git checkout -b feature/nueva-funcionalidad`).
3. Haz Commit (`git commit -m 'Add: Nueva funcionalidad'`).
4. Haz Push (`git push origin feature/nueva-funcionalidad`).
5. Abre un Pull Request.

---

## 📱 Estructura de Features

### Accounts (Cuentas y Bóveda)
- **Pantalla de cuentas**: Lista de cuentas con drag & drop para reordenar
- **Bóveda**: Almacenamiento seguro de tarjetas y cuentas con drag & drop
- **Bolsillos (Pockets)**: Sub-cuentas dentro de cuentas principales
- **Resumen de Deuda**: Panel mostrando deuda por tarjeta de crédito

### Transactions (Transacciones)
- CRUD completo de transacciones
- Pagar tarjeta de crédito
- Transferencias entre cuentas y bolsillos
- Filtrado por tipo, categoría, fecha

### Household (Hogar)
- Crear/unirse a hogar
- Historial unificado de movimientos
- Snapshots mensuales
- Motor de liquidación
- Distribución de gastos con valores en dinero
- Gráfico de assigned vs budgeted

### Budgets (Presupuestos)
- Metas y gastos con tipos (expense, saving, investment)
- Configuración de porcentajes
- Banner de disponible personal
- Contribución por pareja

### Tax (Declaración de Renta)
- Monitoreo de topes DIAN
- **UVT Personalizable**: Valor editable por el usuario
- Historial por año

### Assets (Activos)
- Registro de vehículos, inmuebles
- Cálculo de patrimonio neto

### Automation (Automatización)
- Pagos recurrentes
- Detección automática de patrones

---

**Desarrollado con ❤️ para llevar las finanzas al siguiente nivel.**
