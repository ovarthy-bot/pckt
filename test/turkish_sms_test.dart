import 'package:flutter_test/flutter_test.dart';
import 'package:pckt/data/db/tables.dart';
import 'package:pckt/ingestion/parser/parsed_txn.dart';
import 'package:pckt/ingestion/parser/sms_parser.dart';
import 'package:pckt/ingestion/parser/text_utils.dart';

/// Real (lightly masked) Yapı Kredi alerts.
ParseResult p(String body, {String sender = 'YAPIKREDI', String home = 'TRY'}) => SmsParser(home: home).parse(
  RawInput(
    source: SourceKind.sms,
    externalId: '1',
    sender: sender,
    body: body,
    receivedAt: DateTime(2026, 11, 22, 17, 47),
  ),
);

ParsedTxn ok(String body, {String home = 'TRY'}) {
  final r = p(body, home: home);
  expect(r, isA<Parsed>(), reason: 'expected parse for: $body, got $r ${r is Ignored ? r.reason : ''}');
  return (r as Parsed).txn;
}

void main() {
  test('Turkish number format', () {
    expect(parseMinor('4.086,80'), 408680);
    expect(parseMinor('240,79'), 24079);
    expect(parseMinor('1.390,00'), 139000);
    expect(parseMinor('1,23,456.78'), 12345678);
    expect(parseMinor('1.00'), 100);
  });

  group('Yapı Kredi spends', () {
    test('TL card spend with thousands separator', () {
      final t = ok(
        '0073 ile biten Hepsiburada Worldcard kartinizla HEPSIPAY *HEPSIBURADA firmasinda 22.11.2026 17:47 '
        'tarihinde 4.086,80 TL islem yapilmistir. B002',
      );
      expect((t.amountMinor, t.currency, t.direction), (408680, 'TRY', TxnDirection.debit));
      expect(t.accountHint, '0073');
      expect(t.merchant, 'Hepsiburada');
      expect(t.institution, 'Yapı Kredi');
      expect(t.mode, PaymentMode.card);
      expect(t.confidence, greaterThanOrEqualTo(0.7));
    });

    test('small TL spend', () {
      final t = ok(
        '0073 ile biten Hepsiburada Worldcard kartinizla TRENDYOL YEMEK firmasinda 08.08.2026 18:17 '
        'tarihinde 698,50 TL islem yapilmistir. B016',
      );
      expect((t.amountMinor, t.currency), (69850, 'TRY'));
      expect(t.merchant, 'Trendyol Yemek');
    });

    test('Amazon via iyzico', () {
      final t = ok(
        '0073 ile biten Hepsiburada Worldcard kartinizla IYZICO *AMAZON.COM.T firmasinda 28.07.2026 07:16 '
        'tarihinde 1.129,80 TL islem yapilmistir. B016',
      );
      expect((t.amountMinor, t.currency), (112980, 'TRY'));
      expect(t.merchant, 'Amazon');
    });

    test('USD and GBP spends keep their currency', () {
      final usd = ok(
        '1172 ile biten Hepsiburada Worldcard kartinizla WL *STEAM PURCHASE firmasinda 30.06.2026 21:25 '
        'tarihinde 20,99 USD islem yapilmistir. B016',
      );
      expect((usd.amountMinor, usd.currency, usd.direction), (2099, 'USD', TxnDirection.debit));
      expect(usd.merchant, 'Steam Purchase');
      final gbp = ok(
        '1172 ile biten Hepsiburada Worldcard kartinizla TVPARTS.CO.UK firmasinda 27.06.2026 22:56 '
        'tarihinde 29,98 GBP islem yapilmistir. B016',
      );
      expect((gbp.amountMinor, gbp.currency), (2998, 'GBP'));
      expect(gbp.merchant, 'Tvparts');
    });

    test('named alert with "is yerinden"', () {
      final t = ok(
        "Sayin ONUR VAR, 1172 ile biten Hepsiburada Worldcard kartinizla 25.06.2026 saat 20:05'de,OPENAI *CHATGPT "
        'SUBSCR is yerinden 24,00 USD islem yapilmistir. Islem size ait degilse bankamizla iletisime gecebilirsiniz. B016',
      );
      expect((t.amountMinor, t.currency, t.direction), (2400, 'USD', TxnDirection.debit));
      expect(t.merchant, startsWith('Openai'));
      expect(t.accountHint, '1172');
    });

    test('works with an INR home currency too', () {
      final t = ok(
        '0073 ile biten Hepsiburada Worldcard kartinizla HEPSIPAY *HEPSIBURADA firmasinda 01.11.2026 15:06 '
        'tarihinde 240,79 TL islem yapilmistir. B002',
        home: 'INR',
      );
      expect((t.amountMinor, t.currency), (24079, 'TRY'));
    });
  });

  group('Yapı Kredi refunds', () {
    test('simple refund', () {
      final t = ok(
        'Degerli Musterimiz, 1172 ile biten VISA HEPSIBURADA DIJITAL KART kartiniza IYZICO/STORYTEL.COM isyerinden '
        "1.00 TL iade yapilmistir. Kart hareketlerinizi World Mobil'den takip edebilirsiniz: "
        'https://www.yapikredi.com.tr/worldmobil B016',
      );
      expect((t.amountMinor, t.currency, t.direction), (100, 'TRY', TxnDirection.credit));
      expect(t.merchant, 'Storytel');
    });

    test('partial refund picks the refunded amount, not the purchase', () {
      final t = ok(
        'Degerli Musterimiz, 0073 ile biten VISA HEPSIBURADA WORLDCARD TEMASSIZ kartinizla 28.07.2026 tarihinde '
        'IYZICO *AMAZON.COM.T isyerinden yapmis oldugunuz 2 taksitli toplam 1129.80 TL tutarindaki isleminiz icin, '
        "419.90 TL kartiniza iade edilmistir. Kart hareketlerinizi World Mobil'den takip edebilirsiniz: "
        'https://www.yapikredi.com.tr/worldmobil B002',
      );
      expect((t.amountMinor, t.currency, t.direction), (41990, 'TRY', TxnDirection.credit));
      expect(t.merchant, 'Amazon');
    });
  });

  group('Yapı Kredi non-transactions', () {
    void ignored(String body) => expect(p(body), isA<Ignored>(), reason: body);

    test(
      '3D Secure',
      () => ignored(
        '3D Secure sifresi harcama onayi icindir, kimseyle paylasmayiniz.Sifreniz:54193 Isyeri:OLKA SPOR '
        'Tutar:6899 TL Tarih:27/09/2026 13:38 B002',
      ),
    );
    test(
      'MasterPass code',
      () => ignored('736983 dogrulama kodu ile MasterPass islemleriniz icin kartinizi kaydedebilirsiniz. B002'),
    );
    test(
      'declined contactless',
      () => ignored(
        '0073 ile biten Hepsiburada Worldcard kartinizla 15.06.2026 08:16 tarihinde ERBOZ GIDA firmasindan yapmak '
        'istediginiz 135,00 TL tutarindaki islem, toplam temassiz islem tutari asildigi icin onaylanmamistir. '
        'Isleminizi sifreli deneyebilirsiniz. B016',
      ),
    );
    test(
      'limit update',
      () => ignored(
        'Degerli Musterimiz, 1172 ile biten Dijital Kart limitiniz 306 TL olarak guncellenmistir. Kartiniz ile '
        "detayli bilgiye World Mobil, Yapi Kredi Mobil ya da Internet Subesi'nden ulasabilirsiniz. B016",
      ),
    );
    test(
      'smart SMS password',
      () => ignored(
        'Guvenliginiz icin sifrenizi banka personeli dahil kimseyle paylasmayiniz/tuslamayiniz. Limit artisi icin '
        'Akilli SMS Sifreniz:44134 B002',
      ),
    );
  });
}
