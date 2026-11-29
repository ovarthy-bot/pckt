import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pckt/data/db/database.dart';
import 'package:pckt/ingestion/ingestion_service.dart';
import 'package:pckt/ingestion/notifications/notification_source.dart';
import 'package:pckt/ingestion/parser/parsed_txn.dart';

const _spend =
    '0073 ile biten Hepsiburada Worldcard kartinizla TRENDYOL YEMEK firmasinda 08.08.2026 18:17 '
    'tarihinde 698,50 TL islem yapilmistir.';

void main() {
  group('NotificationSource.toRawInput', () {
    test('maps a queued row', () {
      final r = NotificationSource.toRawInput({
        'id': 'notif-abc',
        'package': 'com.ykb.android',
        'sender': 'YAPIKREDI',
        'body': ' $_spend ',
        'date': DateTime(2026, 8, 8, 18, 17).millisecondsSinceEpoch,
      })!;
      expect(r.source, SourceKind.notification);
      expect(r.externalId, 'notif-abc');
      expect(r.sender, 'YAPIKREDI');
      expect(r.body, _spend);
      expect(r.receivedAt, DateTime(2026, 8, 8, 18, 17));
    });

    test('drops empty rows', () {
      expect(NotificationSource.toRawInput({'id': 'x', 'body': '  '}), isNull);
      expect(NotificationSource.toRawInput({'body': _spend}), isNull);
    });
  });

  group('ingestion', () {
    late AppDatabase db;
    late IngestionService svc;

    setUp(() {
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      db = AppDatabase(DatabaseConnection(NativeDatabase.memory()));
      svc = IngestionService(db, homeCurrency: 'TRY');
    });
    tearDown(() => db.close());

    RawInput input(SourceKind source, String id, DateTime at, [String body = _spend]) =>
        RawInput(source: source, externalId: id, sender: 'YAPIKREDI', body: body, receivedAt: at);

    test('a bank app notification becomes a transaction', () async {
      final report = await svc.ingest([input(SourceKind.notification, 'n1', DateTime(2026, 8, 8, 18, 17))]);
      expect(report.added, 1);
      final txns = await db.select(db.transactions).get();
      expect(txns.single.amountMinor, 69850);
      expect(txns.single.currency, 'TRY');
      expect(txns.single.merchant, 'Trendyol Yemek');
    });

    test('the same spend over SMS and notification is stored once', () async {
      await svc.ingest([input(SourceKind.sms, 's1', DateTime(2026, 8, 8, 18, 17, 5))]);
      // App push text differs from the SMS and carries no card number.
      final report = await svc.ingest([
        input(
          SourceKind.notification,
          'n1',
          DateTime(2026, 8, 8, 18, 17, 40),
          'Kredi kartinizla TRENDYOL YEMEK firmasinda 698,50 TL harcama yapilmistir.',
        ),
      ]);
      expect(report.merged, 1);
      expect(await db.select(db.transactions).get(), hasLength(1));
    });

    test('the same notification twice is ignored', () async {
      await svc.ingest([input(SourceKind.notification, 'n1', DateTime(2026, 8, 8, 18, 17))]);
      final again = await svc.ingest([input(SourceKind.notification, 'n1', DateTime(2026, 8, 8, 18, 17))]);
      expect(again.seen, 0);
    });
  });
}
