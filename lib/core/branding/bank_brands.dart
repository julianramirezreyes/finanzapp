import 'package:flutter/material.dart';
import 'bank_brand.dart';

/// Tabla const de marcas, ORDENADA POR ESPECIFICIDAD: una marca propia siempre
/// va ANTES que su familia (DaviPlata antes que Davivienda) para que el primer
/// match sea el correcto.
///
/// Agregar un banco nuevo = una línea de datos aquí. Tras agregarlo, correr el
/// TEST DE ORO (`detect_brand_test.dart`) — los alias cortos son frágiles.
///
/// Los hex son aproximados de identidad pública (D9): validar antes de
/// producción. `accent` se separa de `primary` cuando el principal no contrasta
/// sobre superficie clara (ej. amarillo Bancolombia, negros DolarApp/Trii).
const List<BankBrand> kBankBrands = [
  // --- DaviPlata ANTES que Davivienda (marca propia) ---
  BankBrand(
    id: 'daviplata',
    displayName: 'DaviPlata',
    primary: Color(0xFFED1C24),
    accent: Color(0xFFC4161C),
    asset: 'assets/brands/daviplata.svg',
    matchers: [BrandMatcher('daviplata')], // word
  ),
  BankBrand(
    id: 'davivienda',
    displayName: 'Davivienda',
    primary: Color(0xFFED1C24),
    accent: Color(0xFFC4161C),
    asset: 'assets/brands/davivienda.svg',
    matchers: [BrandMatcher('davivienda', MatchKind.contains)],
  ),
  BankBrand(
    id: 'bancolombia',
    displayName: 'Bancolombia',
    primary: Color(0xFFFFD200),
    secondary: Color(0xFFFFC107),
    accent: Color(0xFF8A6D00), // amarillo no contrasta -> accent oscuro
    asset: 'assets/brands/bancolombia.svg',
    matchers: [BrandMatcher('bancolombia', MatchKind.contains)],
  ),
  BankBrand(
    id: 'nequi',
    displayName: 'Nequi',
    primary: Color(0xFFDA0081),
    secondary: Color(0xFF20104A),
    accent: Color(0xFFB80070),
    asset: 'assets/brands/nequi.svg',
    matchers: [BrandMatcher('nequi')], // word
  ),
  BankBrand(
    id: 'nubank',
    displayName: 'Nubank',
    primary: Color(0xFF820AD1),
    accent: Color(0xFF820AD1),
    asset: 'assets/brands/nubank.svg',
    matchers: [
      BrandMatcher('nubank', MatchKind.contains),
      BrandMatcher('nu', MatchKind.exact), // 'nu' SOLO exacto (nunca en 'menu')
    ],
  ),
  // CORRECCIÓN recon (Fase 2): Pibank es AMARILLO (#FFDC00), no verde. accent
  // oscuro (azul navy) porque el amarillo no contrasta sobre superficie clara.
  BankBrand(
    id: 'pibank',
    displayName: 'Pibank',
    primary: Color(0xFFFFDC00),
    secondary: Color(0xFF0F265C),
    accent: Color(0xFF0F265C),
    asset: 'assets/brands/pibank.svg',
    matchers: [BrandMatcher('pibank', MatchKind.contains)],
  ),
  // CORRECCIÓN recon (Fase 2): Trii es VERDE (#02FB7E), no navy. accent navy
  // oscuro para texto legible (el verde claro no contrasta sobre fondo claro).
  BankBrand(
    id: 'trii',
    displayName: 'Trii',
    primary: Color(0xFF02FB7E),
    secondary: Color(0xFF03CA62),
    accent: Color(0xFF0A4A2C),
    asset: 'assets/brands/trii.svg',
    matchers: [BrandMatcher('trii')], // word
  ),
  // CORRECCIÓN al boceto (D3): PayPal = MatchKind.word (NO contains). 'contains'
  // rompería 8.2 ('paypal' dentro de 'mipaypalito'). El contrato es el escenario.
  BankBrand(
    id: 'paypal',
    displayName: 'PayPal',
    primary: Color(0xFF003087),
    secondary: Color(0xFF0070BA),
    accent: Color(0xFF003087),
    asset: 'assets/brands/paypal.svg',
    matchers: [BrandMatcher('paypal')], // word
  ),
  BankBrand(
    id: 'mercadopago',
    displayName: 'Mercado Pago',
    primary: Color(0xFF009EE3),
    accent: Color(0xFF007EB5),
    asset: 'assets/brands/mercadopago.svg',
    matchers: [
      BrandMatcher('mercadopago', MatchKind.contains), // 'MercadoPago' pegado
      BrandMatcher('mercado pago', MatchKind.contains), // ya normalizado
    ],
  ),
  BankBrand(
    id: 'dolarapp',
    displayName: 'DolarApp',
    primary: Color(0xFF111111),
    accent: Color(0xFF111111),
    asset: 'assets/brands/dolarapp.svg',
    matchers: [BrandMatcher('dolarapp', MatchKind.contains)],
  ),
  // CORRECCIÓN recon (Fase 2): ARQ ("A la Mano") es NEGRO, no rojo. secondary
  // marrón oscuro (#3E0F00) de su identidad; accent gris oscuro contrastable.
  BankBrand(
    id: 'arq',
    displayName: 'A la Mano (ARQ)',
    primary: Color(0xFF000000),
    secondary: Color(0xFF3E0F00),
    accent: Color(0xFF1A1A1A),
    asset: 'assets/brands/arq.svg',
    matchers: [
      BrandMatcher('arq'), // word (no matchea 'marqueta')
      BrandMatcher('a la mano', MatchKind.contains),
    ],
  ),
  // CORRECCIÓN recon (Fase 2): Global66 es AZUL (#2745C7), no verde.
  BankBrand(
    id: 'global66',
    displayName: 'Global66',
    primary: Color(0xFF2745C7),
    secondary: Color(0xFF4D66D0),
    accent: Color(0xFF1E369E),
    asset: 'assets/brands/global66.png',
    matchers: [BrandMatcher('global66', MatchKind.contains)],
  ),
  BankBrand(
    id: 'payu',
    displayName: 'PayU',
    primary: Color(0xFFA6C307),
    accent: Color(0xFF7E9400),
    asset: 'assets/brands/payu.png',
    matchers: [BrandMatcher('payu')], // word
  ),
  // Lulo Bank (Colombia): wordmark "lulo" lima (#E6FF00) del sitio oficial
  // lulobank.com (logo-footer.svg, sin el ®) + navy #121622 (theme-color del
  // sitio). Logo CLARO -> chip oscuro (ver BankAvatar._lightLogos). Alias:
  // 'LuloBank', 'Lulo Bank', 'lulo', 'Mi Lulo'. 'lulo' como palabra para no
  // matchear dentro de otra palabra (ej. 'tulopez').
  BankBrand(
    id: 'lulobank',
    displayName: 'Lulo Bank',
    primary: Color(0xFFE6FF00),
    secondary: Color(0xFF121622),
    accent: Color(0xFF121622),
    asset: 'assets/brands/lulobank.svg',
    matchers: [
      BrandMatcher('lulobank', MatchKind.contains), // 'LuloBank' pegado
      BrandMatcher('lulo bank', MatchKind.contains), // ya normalizado
      BrandMatcher('lulox', MatchKind.contains), // app 'LuloX'
      BrandMatcher('lulo'), // word
    ],
  ),

  // ===== T3: entidades ampliadas (ordenadas: marca propia antes que familia;
  // redes de tarjetas y efectivo al FINAL para que una cuenta "Visa Bancolombia"
  // o "Billetera Nequi" resuelva a la entidad real). Los logos monocromos
  // (Simple Icons, `tintLogo`) se tiñen en render; las marcas sin archivo usan
  // monograma/icono sobre su color. Los hex marcados "approximate brand color"
  // son estimados: ajustar si hace falta. =====
  BankBrand(
    id: 'bancodebogota',
    displayName: 'Banco de Bogotá',
    primary: Color(0xFFD2232A), // approximate brand color
    accent: Color(0xFFD2232A),
    monogram: 'BB',
    matchers: [BrandMatcher('banco de bogota', MatchKind.contains), BrandMatcher('banco bogota', MatchKind.contains)],
  ),

  BankBrand(
    id: 'bbva',
    displayName: 'BBVA',
    primary: Color(0xFF004481), // approximate brand color
    accent: Color(0xFF004481),
    monogram: 'BV',
    matchers: [BrandMatcher('bbva')],
  ),

  BankBrand(
    id: 'colpatria',
    displayName: 'Scotiabank Colpatria',
    primary: Color(0xFFEC111A), // approximate brand color
    accent: Color(0xFFEC111A),
    matchers: [BrandMatcher('colpatria', MatchKind.contains), BrandMatcher('scotiabank', MatchKind.contains)],
  ),

  BankBrand(
    id: 'itau',
    displayName: 'Itaú',
    primary: Color(0xFFEC7000), // approximate brand color
    accent: Color(0xFFEC7000),
    matchers: [BrandMatcher('itau')],
  ),

  BankBrand(
    id: 'avvillas',
    displayName: 'AV Villas',
    primary: Color(0xFF00963F), // approximate brand color
    accent: Color(0xFF00963F),
    matchers: [BrandMatcher('av villas', MatchKind.contains), BrandMatcher('avvillas', MatchKind.contains)],
  ),

  BankBrand(
    id: 'occidente',
    displayName: 'Banco de Occidente',
    primary: Color(0xFF004A98), // approximate brand color
    accent: Color(0xFF004A98),
    monogram: 'BO',
    matchers: [BrandMatcher('banco de occidente', MatchKind.contains), BrandMatcher('banco occidente', MatchKind.contains), BrandMatcher('occidente')],
  ),

  BankBrand(
    id: 'popular',
    displayName: 'Banco Popular',
    primary: Color(0xFF00A94F), // approximate brand color
    accent: Color(0xFF00A94F),
    matchers: [BrandMatcher('banco popular', MatchKind.contains)],
  ),

  BankBrand(
    id: 'cajasocial',
    displayName: 'Banco Caja Social',
    primary: Color(0xFF0054A6), // approximate brand color
    accent: Color(0xFF0054A6),
    matchers: [BrandMatcher('caja social', MatchKind.contains)],
  ),

  BankBrand(
    id: 'agrario',
    displayName: 'Banco Agrario',
    primary: Color(0xFF2E8B3A), // approximate brand color
    accent: Color(0xFF2E8B3A),
    matchers: [BrandMatcher('banco agrario', MatchKind.contains), BrandMatcher('agrario')],
  ),

  BankBrand(
    id: 'bancoomeva',
    displayName: 'Bancoomeva',
    primary: Color(0xFF0A8F3C), // approximate brand color
    accent: Color(0xFF0A8F3C),
    matchers: [BrandMatcher('bancoomeva', MatchKind.contains), BrandMatcher('coomeva', MatchKind.contains)],
  ),

  BankBrand(
    id: 'gnb',
    displayName: 'GNB Sudameris',
    primary: Color(0xFFD71920), // approximate brand color
    accent: Color(0xFFD71920),
    matchers: [BrandMatcher('gnb sudameris', MatchKind.contains), BrandMatcher('sudameris', MatchKind.contains), BrandMatcher('gnb')],
  ),

  BankBrand(
    id: 'falabella',
    displayName: 'Banco Falabella',
    primary: Color(0xFF92C020), // approximate brand color
    accent: Color(0xFF92C020),
    matchers: [BrandMatcher('banco falabella', MatchKind.contains), BrandMatcher('falabella')],
  ),

  BankBrand(
    id: 'pichincha',
    displayName: 'Banco Pichincha',
    primary: Color(0xFFFFD100), // approximate brand color
    accent: Color(0xFF6B5800),
    matchers: [BrandMatcher('pichincha', MatchKind.contains)],
  ),

  BankBrand(
    id: 'santander',
    displayName: 'Santander',
    primary: Color(0xFFEC0000), // approximate brand color
    accent: Color(0xFFEC0000),
    matchers: [BrandMatcher('santander')],
  ),

  BankBrand(
    id: 'citibank',
    displayName: 'Citibank',
    primary: Color(0xFF056DAE), // approximate brand color
    accent: Color(0xFF056DAE),
    matchers: [BrandMatcher('citibank', MatchKind.contains), BrandMatcher('citi')],
  ),

  BankBrand(
    id: 'bancamia',
    displayName: 'Bancamía',
    primary: Color(0xFFE4002B), // approximate brand color
    accent: Color(0xFFE4002B),
    matchers: [BrandMatcher('bancamia', MatchKind.contains)],
  ),

  BankBrand(
    id: 'coopcentral',
    displayName: 'Coopcentral',
    primary: Color(0xFF0072BC), // approximate brand color
    accent: Color(0xFF0072BC),
    matchers: [BrandMatcher('coopcentral', MatchKind.contains)],
  ),

  BankBrand(
    id: 'confiar',
    displayName: 'Confiar',
    primary: Color(0xFF00A859), // approximate brand color
    accent: Color(0xFF00A859),
    matchers: [BrandMatcher('confiar')],
  ),

  BankBrand(
    id: 'bancow',
    displayName: 'Banco W',
    primary: Color(0xFF7B2D8E), // approximate brand color
    accent: Color(0xFF7B2D8E),
    matchers: [BrandMatcher('banco w'), BrandMatcher('bancow', MatchKind.contains)],
  ),

  BankBrand(
    id: 'mibanco',
    displayName: 'Mibanco',
    primary: Color(0xFF00A3E0), // approximate brand color
    accent: Color(0xFF00A3E0),
    matchers: [BrandMatcher('mibanco', MatchKind.contains)],
  ),

  BankBrand(
    id: 'finandina',
    displayName: 'Banco Finandina',
    primary: Color(0xFF1D4F91), // approximate brand color
    accent: Color(0xFF1D4F91),
    matchers: [BrandMatcher('finandina', MatchKind.contains)],
  ),

  BankBrand(
    id: 'rappipay',
    displayName: 'RappiPay',
    primary: Color(0xFFFF441F), // approximate brand color
    accent: Color(0xFFFF441F),
    matchers: [BrandMatcher('rappipay', MatchKind.contains), BrandMatcher('rappi pay', MatchKind.contains)],
  ),

  BankBrand(
    id: 'uala',
    displayName: 'Ualá',
    primary: Color(0xFFFF3E51), // approximate brand color
    accent: Color(0xFFFF3E51),
    matchers: [BrandMatcher('uala')],
  ),

  BankBrand(
    id: 'movii',
    displayName: 'Movii',
    primary: Color(0xFF7A1FA2), // approximate brand color
    accent: Color(0xFF7A1FA2),
    matchers: [BrandMatcher('movii')],
  ),

  BankBrand(
    id: 'tpaga',
    displayName: 'Tpaga',
    primary: Color(0xFF00B5E2), // approximate brand color
    accent: Color(0xFF00B5E2),
    matchers: [BrandMatcher('tpaga', MatchKind.contains)],
  ),

  BankBrand(
    id: 'bold',
    displayName: 'Bold',
    primary: Color(0xFFFF3D00), // approximate brand color
    accent: Color(0xFFFF3D00),
    matchers: [BrandMatcher('bold')],
  ),

  BankBrand(
    id: 'addi',
    displayName: 'Addi',
    primary: Color(0xFF0B1A33), // approximate brand color
    accent: Color(0xFF0B1A33),
    matchers: [BrandMatcher('addi')],
  ),

  BankBrand(
    id: 'zinli',
    displayName: 'Zinli',
    primary: Color(0xFF6C2BD9), // approximate brand color
    accent: Color(0xFF6C2BD9),
    matchers: [BrandMatcher('zinli', MatchKind.contains)],
  ),

  BankBrand(
    id: 'dale',
    displayName: 'Dale',
    primary: Color(0xFF00C2A8), // approximate brand color
    accent: Color(0xFF00C2A8),
    matchers: [BrandMatcher('dale', MatchKind.exact), BrandMatcher('dale app')],
  ),

  BankBrand(
    id: 'powwi',
    displayName: 'Powwi',
    primary: Color(0xFFFF7A00), // approximate brand color
    accent: Color(0xFFFF7A00),
    matchers: [BrandMatcher('powwi', MatchKind.contains)],
  ),

  BankBrand(
    id: 'tenpo',
    displayName: 'Tenpo',
    primary: Color(0xFF00D1B2), // approximate brand color
    accent: Color(0xFF00584B),
    matchers: [BrandMatcher('tenpo')],
  ),

  BankBrand(
    id: 'chime',
    displayName: 'Chime',
    primary: Color(0xFF1EC677), // approximate brand color
    accent: Color(0xFF1EC677),
    matchers: [BrandMatcher('chime')],
  ),

  BankBrand(
    id: 'sofi',
    displayName: 'SoFi',
    primary: Color(0xFF00A6D6), // approximate brand color
    accent: Color(0xFF00A6D6),
    matchers: [BrandMatcher('sofi')],
  ),

  BankBrand(
    id: 'wompi',
    displayName: 'Wompi',
    primary: Color(0xFF2C2A29), // approximate brand color
    accent: Color(0xFF2C2A29),
    matchers: [BrandMatcher('wompi', MatchKind.contains)],
  ),

  BankBrand(
    id: 'epayco',
    displayName: 'ePayco',
    primary: Color(0xFFEF3E42), // approximate brand color
    accent: Color(0xFFEF3E42),
    matchers: [BrandMatcher('epayco', MatchKind.contains)],
  ),

  BankBrand(
    id: 'pse',
    displayName: 'PSE',
    primary: Color(0xFF005B9F), // approximate brand color
    accent: Color(0xFF005B9F),
    matchers: [BrandMatcher('pse')],
  ),

  BankBrand(
    id: 'skrill',
    displayName: 'Skrill',
    primary: Color(0xFF862165), // approximate brand color
    accent: Color(0xFF862165),
    matchers: [BrandMatcher('skrill', MatchKind.contains)],
  ),

  BankBrand(
    id: 'neteller',
    displayName: 'Neteller',
    primary: Color(0xFF83BA3B), // approximate brand color
    accent: Color(0xFF83BA3B),
    matchers: [BrandMatcher('neteller', MatchKind.contains)],
  ),

  BankBrand(
    id: 'airtm',
    displayName: 'Airtm',
    primary: Color(0xFF0B0B0B), // approximate brand color
    accent: Color(0xFF0B0B0B),
    matchers: [BrandMatcher('airtm', MatchKind.contains)],
  ),

  BankBrand(
    id: 'remitly',
    displayName: 'Remitly',
    primary: Color(0xFF2D6BFF), // approximate brand color
    accent: Color(0xFF2D6BFF),
    matchers: [BrandMatcher('remitly', MatchKind.contains)],
  ),

  BankBrand(
    id: 'kraken',
    displayName: 'Kraken',
    primary: Color(0xFF5741D9), // approximate brand color
    accent: Color(0xFF5741D9),
    icon: Icons.currency_bitcoin,
    matchers: [BrandMatcher('kraken')],
  ),

  BankBrand(
    id: 'bybit',
    displayName: 'Bybit',
    primary: Color(0xFFF7A600), // approximate brand color
    accent: Color(0xFF684600),
    icon: Icons.currency_bitcoin,
    matchers: [BrandMatcher('bybit', MatchKind.contains)],
  ),

  BankBrand(
    id: 'bitso',
    displayName: 'Bitso',
    primary: Color(0xFF2C73F5), // approximate brand color
    accent: Color(0xFF2C73F5),
    icon: Icons.currency_bitcoin,
    matchers: [BrandMatcher('bitso')],
  ),

  BankBrand(
    id: 'etoro',
    displayName: 'eToro',
    primary: Color(0xFF13C636), // approximate brand color
    accent: Color(0xFF13C636),
    icon: Icons.trending_up,
    matchers: [BrandMatcher('etoro')],
  ),

  BankBrand(
    id: 'interactivebrokers',
    displayName: 'Interactive Brokers',
    primary: Color(0xFFD81222), // approximate brand color
    accent: Color(0xFFD81222),
    icon: Icons.trending_up,
    matchers: [BrandMatcher('interactive brokers', MatchKind.contains), BrandMatcher('ibkr')],
  ),

  BankBrand(
    id: 'hapi',
    displayName: 'Hapi',
    primary: Color(0xFF6A42F5), // approximate brand color
    accent: Color(0xFF6A42F5),
    icon: Icons.trending_up,
    matchers: [BrandMatcher('hapi')],
  ),

  BankBrand(
    id: 'webull',
    displayName: 'Webull',
    primary: Color(0xFF0A7CFF), // approximate brand color
    accent: Color(0xFF0A7CFF),
    icon: Icons.trending_up,
    matchers: [BrandMatcher('webull', MatchKind.contains)],
  ),

  BankBrand(
    id: 'binance',
    displayName: 'Binance',
    primary: Color(0xFFF0B90B),
    accent: Color(0xFF654E05),
    asset: 'assets/brands/binance.svg',
    tintLogo: true,
    matchers: [BrandMatcher('binance', MatchKind.contains)],
  ),

  BankBrand(
    id: 'wise',
    displayName: 'Wise',
    primary: Color(0xFF9FE870),
    accent: Color(0xFF3D7C14),
    asset: 'assets/brands/wise.svg',
    tintLogo: true,
    matchers: [BrandMatcher('transferwise', MatchKind.contains), BrandMatcher('wise')],
  ),

  BankBrand(
    id: 'revolut',
    displayName: 'Revolut',
    primary: Color(0xFF191C1F),
    accent: Color(0xFF191C1F),
    asset: 'assets/brands/revolut.svg',
    tintLogo: true,
    matchers: [BrandMatcher('revolut', MatchKind.contains)],
  ),

  BankBrand(
    id: 'payoneer',
    displayName: 'Payoneer',
    primary: Color(0xFFFF4800),
    accent: Color(0xFFFF4800),
    asset: 'assets/brands/payoneer.svg',
    tintLogo: true,
    matchers: [BrandMatcher('payoneer', MatchKind.contains)],
  ),

  BankBrand(
    id: 'stripe',
    displayName: 'Stripe',
    primary: Color(0xFF635BFF),
    accent: Color(0xFF635BFF),
    asset: 'assets/brands/stripe.svg',
    tintLogo: true,
    matchers: [BrandMatcher('stripe')],
  ),

  BankBrand(
    id: 'coinbase',
    displayName: 'Coinbase',
    primary: Color(0xFF0052FF),
    accent: Color(0xFF0052FF),
    asset: 'assets/brands/coinbase.svg',
    tintLogo: true,
    matchers: [BrandMatcher('coinbase', MatchKind.contains)],
  ),

  BankBrand(
    id: 'okx',
    displayName: 'OKX',
    primary: Color(0xFF000000),
    accent: Color(0xFF000000),
    asset: 'assets/brands/okx.svg',
    tintLogo: true,
    matchers: [BrandMatcher('okx')],
  ),

  BankBrand(
    id: 'kucoin',
    displayName: 'KuCoin',
    primary: Color(0xFF01BC8D),
    accent: Color(0xFF01BC8D),
    asset: 'assets/brands/kucoin.svg',
    tintLogo: true,
    matchers: [BrandMatcher('kucoin', MatchKind.contains)],
  ),

  BankBrand(
    id: 'zelle',
    displayName: 'Zelle',
    primary: Color(0xFF6D1ED4),
    accent: Color(0xFF6D1ED4),
    asset: 'assets/brands/zelle.svg',
    tintLogo: true,
    matchers: [BrandMatcher('zelle')],
  ),

  BankBrand(
    id: 'venmo',
    displayName: 'Venmo',
    primary: Color(0xFF008CFF),
    accent: Color(0xFF008CFF),
    asset: 'assets/brands/venmo.svg',
    tintLogo: true,
    matchers: [BrandMatcher('venmo')],
  ),

  BankBrand(
    id: 'cashapp',
    displayName: 'Cash App',
    primary: Color(0xFF00C244),
    accent: Color(0xFF00C244),
    asset: 'assets/brands/cashapp.svg',
    tintLogo: true,
    matchers: [BrandMatcher('cash app'), BrandMatcher('cashapp', MatchKind.contains)],
  ),

  BankBrand(
    id: 'americanexpress',
    displayName: 'American Express',
    primary: Color(0xFF2E77BC),
    accent: Color(0xFF2E77BC),
    asset: 'assets/brands/americanexpress.svg',
    tintLogo: true,
    matchers: [BrandMatcher('american express', MatchKind.contains), BrandMatcher('amex')],
  ),

  BankBrand(
    id: 'hsbc',
    displayName: 'HSBC',
    primary: Color(0xFFDB0011),
    accent: Color(0xFFDB0011),
    asset: 'assets/brands/hsbc.svg',
    tintLogo: true,
    matchers: [BrandMatcher('hsbc')],
  ),

  BankBrand(
    id: 'westernunion',
    displayName: 'Western Union',
    primary: Color(0xFFFFDD00),
    accent: Color(0xFF6B5D00),
    asset: 'assets/brands/westernunion.svg',
    tintLogo: true,
    matchers: [BrandMatcher('western union', MatchKind.contains), BrandMatcher('westernunion', MatchKind.contains)],
  ),

  BankBrand(
    id: 'moneygram',
    displayName: 'MoneyGram',
    primary: Color(0xFFDA291C),
    accent: Color(0xFFDA291C),
    asset: 'assets/brands/moneygram.svg',
    tintLogo: true,
    matchers: [BrandMatcher('moneygram', MatchKind.contains), BrandMatcher('money gram')],
  ),

  BankBrand(
    id: 'n26',
    displayName: 'N26',
    primary: Color(0xFF48AC98),
    accent: Color(0xFF48AC98),
    asset: 'assets/brands/n26.svg',
    tintLogo: true,
    matchers: [BrandMatcher('n26')],
  ),

  BankBrand(
    id: 'monzo',
    displayName: 'Monzo',
    primary: Color(0xFF14233C),
    accent: Color(0xFF14233C),
    asset: 'assets/brands/monzo.svg',
    tintLogo: true,
    matchers: [BrandMatcher('monzo')],
  ),

  BankBrand(
    id: 'robinhood',
    displayName: 'Robinhood',
    primary: Color(0xFFCCFF00),
    accent: Color(0xFF566B00),
    asset: 'assets/brands/robinhood.svg',
    tintLogo: true,
    matchers: [BrandMatcher('robinhood', MatchKind.contains)],
  ),

  BankBrand(
    id: 'applepay',
    displayName: 'Apple Pay',
    primary: Color(0xFF000000),
    accent: Color(0xFF000000),
    asset: 'assets/brands/applepay.svg',
    tintLogo: true,
    matchers: [BrandMatcher('apple pay', MatchKind.contains), BrandMatcher('applepay', MatchKind.contains)],
  ),

  BankBrand(
    id: 'googlepay',
    displayName: 'Google Pay',
    primary: Color(0xFF4285F4),
    accent: Color(0xFF4285F4),
    asset: 'assets/brands/googlepay.svg',
    tintLogo: true,
    matchers: [BrandMatcher('google pay', MatchKind.contains), BrandMatcher('googlepay', MatchKind.contains), BrandMatcher('gpay')],
  ),

  BankBrand(
    id: 'visa',
    displayName: 'Visa',
    primary: Color(0xFF1A1F71),
    accent: Color(0xFF1A1F71),
    asset: 'assets/brands/visa.svg',
    tintLogo: true,
    matchers: [BrandMatcher('visa')],
  ),

  BankBrand(
    id: 'mastercard',
    displayName: 'Mastercard',
    primary: Color(0xFFEB001B),
    accent: Color(0xFFEB001B),
    asset: 'assets/brands/mastercard.svg',
    tintLogo: true,
    matchers: [BrandMatcher('mastercard', MatchKind.contains), BrandMatcher('master card')],
  ),

  BankBrand(
    id: 'cash',
    displayName: 'Efectivo',
    primary: Color(0xFF2E9E6B), // approximate brand color
    accent: Color(0xFF2E9E6B),
    icon: Icons.account_balance_wallet,
    matchers: [BrandMatcher('billetera'), BrandMatcher('efectivo'), BrandMatcher('cash'), BrandMatcher('caja')],
  ),

  // --- Extensible: agregar entidades nuevas como una línea de datos arriba ---
  // Ideas aún sin mapear: Banco Serfinanza, Banco Unión, Bancoldex, Banco
  // Mundo Mujer, Nu México, Mercado Pago MX, Payoneer alternos, Paxos,
  // Bitfinex, Bitget, Gate.io, Crypto.com, Plaid, Flow, Nequi alterno.
];

/// Marca de efectivo (id 'cash'): sirve de fallback por TIPO de cuenta cuando
/// ningún nombre coincide.
BankBrand get kCashBrand => brandById('cash')!;

/// Busca una marca por id estable.
BankBrand? brandById(String id) {
  for (final b in kBankBrands) {
    if (b.id == id) return b;
  }
  return null;
}

final RegExp _separators = RegExp(r'[\s\-_.]+');

/// Normaliza un nombre para comparación: minúsculas + sin acentos (sustitución
/// por tabla NFD-like) + separadores `[\s\-_.]+` colapsados a un solo espacio.
///
/// Garantiza que 'Bancolómbia' / 'BANCOLOMBIA' / 'banco_lombia'? colapsen de
/// forma estable (escenario 8.3).
String normalizeBrandText(String input) {
  var s = input.toLowerCase().trim();
  const from = 'áàäâãéèëêíìïîóòöôõúùüûñç';
  const to = 'aaaaaeeeeiiiiooooouuuunc';
  for (var i = 0; i < from.length; i++) {
    s = s.replaceAll(from[i], to[i]);
  }
  return s.replaceAll(_separators, ' ').trim();
}

/// Regex de palabra completa precompiladas por alias (evita compilar por
/// llamada). RegExp.escape protege aliases con caracteres especiales.
final Map<String, RegExp> _wordRegexes = {
  for (final b in kBankBrands)
    for (final m in b.matchers)
      if (m.kind == MatchKind.word)
        m.alias: RegExp('(^|\\s)${RegExp.escape(m.alias)}(\\s|\$)'),
};

bool _matches(String normalized, BrandMatcher m) {
  switch (m.kind) {
    case MatchKind.exact:
      return normalized == m.alias;
    case MatchKind.word:
      // Palabra completa: evita 'paypal' dentro de 'mipaypalito', 'arq' en
      // 'marqueta'.
      return _wordRegexes[m.alias]!.hasMatch(normalized);
    case MatchKind.contains:
      return normalized.contains(m.alias);
  }
}

/// Detecta la marca de un nombre de cuenta. Itera [kBankBrands] en orden de
/// especificidad y devuelve el PRIMER match, o null si es desconocido (o vacío).
BankBrand? detectBrand(String name) {
  final n = normalizeBrandText(name);
  if (n.isEmpty) return null;
  for (final brand in kBankBrands) {
    for (final m in brand.matchers) {
      if (_matches(n, m)) return brand;
    }
  }
  return null;
}

/// Como [detectBrand] pero con fallback por TIPO: una cuenta de tipo 'cash' sin
/// marca por nombre usa la marca de efectivo (icono de billetera).
BankBrand? resolveBrand(String name, {String? type}) {
  final b = detectBrand(name);
  if (b != null) return b;
  if (type != null && type.toLowerCase() == 'cash') return kCashBrand;
  return null;
}
