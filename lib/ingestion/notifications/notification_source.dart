import 'dart:io';

import 'package:flutter/services.dart';

import '../../data/db/tables.dart';
import '../parser/parsed_txn.dart';

/// Spends posted as push notifications by banking apps (Yapı Kredi Mobil,
/// Garanti BBVA, …). The native BankNotificationListener queues the title +
/// text of those apps' notifications once the user grants notification
/// access; this drains that queue through `pckt/notifications`. Android only.
class NotificationSource {
  static const channel = MethodChannel('pckt/notifications');

  bool get isSupported => Platform.isAndroid;

  /// Whether the user has granted Pckt notification access.
  Future<bool> hasAccess() async => isSupported && (await channel.invokeMethod<bool>('hasAccess') ?? false);

  /// Opens the system screen where notification access is granted.
  Future<void> openSettings() async {
    if (isSupported) await channel.invokeMethod<void>('openSettings');
  }

  /// Queued notifications, oldest first. They stay queued until [ack].
  Future<List<RawInput>> pending() async {
    if (!isSupported) return const [];
    final rows = await channel.invokeListMethod<Map<Object?, Object?>>('pending') ?? const [];
    return [for (final r in rows) ?toRawInput(r)];
  }

  Future<void> ack(Iterable<String> ids) async {
    if (isSupported && ids.isNotEmpty) await channel.invokeMethod<void>('ack', {'ids': ids.toList()});
  }

  /// One queued row as a pipeline input. The sender is the bank's SMS header
  /// (e.g. "YAPIKREDI"), so the institution resolves as it does for its SMS.
  static RawInput? toRawInput(Map<Object?, Object?> r) {
    final id = r['id'] as String?;
    final body = (r['body'] as String?)?.trim();
    if (id == null || id.isEmpty || body == null || body.isEmpty) return null;
    final sender = (r['sender'] as String?)?.trim();
    return RawInput(
      source: SourceKind.notification,
      externalId: id,
      sender: sender == null || sender.isEmpty ? (r['package'] as String? ?? 'Notification') : sender,
      body: body,
      receivedAt: DateTime.fromMillisecondsSinceEpoch((r['date'] as num? ?? 0).toInt()),
    );
  }
}
