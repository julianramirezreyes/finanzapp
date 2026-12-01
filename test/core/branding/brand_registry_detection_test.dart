import 'package:finanzapp_v2/core/branding/bank_brands.dart';
import 'package:flutter_test/flutter_test.dart';

/// T3: cobertura ampliada del registro (bancos de Colombia, neobancos,
/// pasarelas/wallets/exchanges internacionales y efectivo).
void main() {
  group('nombres reales -> id esperado', () {
    final cases = <String, String>{
      // Binance (pedido explícito).
      'Binance': 'binance',
      'binance spot': 'binance',
      'Binance COP': 'binance',
      'BINANCE': 'binance',
      // Bancos de Colombia.
      'Banco de Bogotá': 'bancodebogota',
      'banco de bogota': 'bancodebogota',
      'BBVA': 'bbva',
      'BBVA Colombia': 'bbva',
      'Scotiabank Colpatria': 'colpatria',
      'Colpatria': 'colpatria',
      'Scotiabank': 'colpatria',
      'Itaú': 'itau',
      'Itau': 'itau',
      'AV Villas': 'avvillas',
      'AVVillas': 'avvillas',
      'Banco de Occidente': 'occidente',
      'Banco Popular': 'popular',
      'Banco Caja Social': 'cajasocial',
      'Caja Social': 'cajasocial',
      'Banco Agrario': 'agrario',
      'Bancoomeva': 'bancoomeva',
      'GNB Sudameris': 'gnb',
      'Banco Falabella': 'falabella',
      'Banco Pichincha': 'pichincha',
      'Santander': 'santander',
      'Citibank': 'citibank',
      'Bancamía': 'bancamia',
      'Coopcentral': 'coopcentral',
      'Confiar': 'confiar',
      'Banco W': 'bancow',
      'Mibanco': 'mibanco',
      'Banco Finandina': 'finandina',
      // Neobancos / fintech Colombia y LatAm.
      'Lulo Bank': 'lulobank',
      'LuloX': 'lulobank',
      'RappiPay': 'rappipay',
      'Rappi Pay': 'rappipay',
      'Ualá': 'uala',
      'Movii': 'movii',
      'Tpaga': 'tpaga',
      'Bold': 'bold',
      'Addi': 'addi',
      'Zinli': 'zinli',
      'Dale': 'dale',
      'Powwi': 'powwi',
      'Tenpo': 'tenpo',
      'Chime': 'chime',
      'SoFi': 'sofi',
      'Wompi': 'wompi',
      'ePayco': 'epayco',
      'PSE': 'pse',
      // Internacionales con logo.
      'Wise': 'wise',
      'Wise USD': 'wise',
      'TransferWise': 'wise',
      'Revolut': 'revolut',
      'Payoneer': 'payoneer',
      'Stripe': 'stripe',
      'Coinbase': 'coinbase',
      'OKX': 'okx',
      'KuCoin': 'kucoin',
      'Zelle': 'zelle',
      'Venmo': 'venmo',
      'Cash App': 'cashapp',
      'CashApp': 'cashapp',
      'Visa': 'visa',
      'Visa Platinum': 'visa',
      'Mastercard oro': 'mastercard',
      'Master Card': 'mastercard',
      'American Express': 'americanexpress',
      'Amex': 'americanexpress',
      'HSBC': 'hsbc',
      'Western Union': 'westernunion',
      'MoneyGram': 'moneygram',
      'N26': 'n26',
      'Monzo': 'monzo',
      'Robinhood': 'robinhood',
      'Apple Pay': 'applepay',
      'Google Pay': 'googlepay',
      // Internacionales sin logo.
      'Skrill': 'skrill',
      'Neteller': 'neteller',
      'Airtm': 'airtm',
      'Remitly': 'remitly',
      'Kraken': 'kraken',
      'Bybit': 'bybit',
      'Bitso': 'bitso',
      'eToro': 'etoro',
      'Interactive Brokers': 'interactivebrokers',
      'Hapi': 'hapi',
      'Webull': 'webull',
      // Efectivo.
      'Billetera': 'cash',
      'Efectivo': 'cash',
      'Cash': 'cash',
      'Caja': 'cash',
      'Mi billetera': 'cash',
      // Especificidad: marca propia gana a la familia / al efectivo.
      'Billetera Nequi': 'nequi',
      'Visa Bancolombia': 'bancolombia',
      'Mastercard Nubank': 'nubank',
      'Cash App efectivo': 'cashapp',
      'Daviplata': 'daviplata',
    };

    cases.forEach((input, id) {
      test("'$input' -> $id", () {
        expect(detectBrand(input)?.id, id);
      });
    });
  });

  group('falsos positivos -> null', () {
    const negatives = <String>[
      'Banco', // genérico solo
      'Mi banco',
      'Cashback', // no es Cash App ni efectivo
      'Cuenta otro',
      'otro',
      'Cajero', // 'caja' no es substring libre
      'Wiser', // word, no substring
      'Boldly',
      'Chimes',
      'Dalex',
      'Ahorros',
      'Cuenta corriente',
      'Citius',
    ];
    for (final n in negatives) {
      test("'$n' -> null", () => expect(detectBrand(n), isNull));
    }
  });

  group('normalización', () {
    test('acentos, mayúsculas y separadores colapsan', () {
      expect(detectBrand('  BANCO-DE_bogotá ')?.id, 'bancodebogota');
      expect(detectBrand('av.villas')?.id, 'avvillas');
      expect(detectBrand('WESTERN-UNION')?.id, 'westernunion');
      expect(detectBrand('Bancamía')?.id, 'bancamia');
    });
  });

  group('invariantes del registro', () {
    test('ids únicos y no vacíos', () {
      final ids = kBankBrands.map((b) => b.id).toList();
      expect(ids.toSet().length, ids.length);
      expect(ids.every((i) => i.isNotEmpty), isTrue);
    });

    test('todos los aliases ya están normalizados', () {
      for (final b in kBankBrands) {
        for (final m in b.matchers) {
          expect(
            m.alias,
            normalizeBrandText(m.alias),
            reason: '${b.id}: alias "${m.alias}" no normalizado',
          );
        }
      }
    });

    test('todas las marcas con matchers detectan su propio displayName', () {
      for (final b in kBankBrands) {
        expect(
          detectBrand(b.displayName)?.id,
          b.id,
          reason: 'displayName de ${b.id} no se detecta a sí mismo',
        );
      }
    });

    test('cash: tipo cash sin marca cae a la marca efectivo', () {
      expect(resolveBrand('Mi plata', type: 'cash')?.id, 'cash');
      expect(resolveBrand('Mi plata', type: 'savings'), isNull);
      expect(resolveBrand('Nequi', type: 'cash')?.id, 'nequi');
      expect(resolveBrand('', type: 'cash')?.id, 'cash');
    });

    test('cantidad registrada', () {
      expect(kBankBrands.length, greaterThanOrEqualTo(80));
    });
  });
}
