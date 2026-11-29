import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/icons.dart';
import '../../core/theme/palette.dart';
import '../../providers.dart';

/// Toggle for reading spends from banking-app push notifications.
class BankNotificationsTile extends ConsumerWidget {
  const BankNotificationsTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(notificationSyncProvider);
    final ctrl = ref.read(notificationSyncProvider.notifier);
    final needsAccess = s.enabled && !s.access;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: SwitchListTile(
        contentPadding: EdgeInsets.zero,
        secondary: const Icon(PhosphorIconsRegular.bellSimpleRinging),
        title: const Text('Bank app notifications'),
        subtitle: Text(
          needsAccess
              ? 'Tap to allow notification access'
              : 'Read spends from Yapı Kredi, Garanti, Akbank… app notifications',
          style: needsAccess ? const TextStyle(color: Palette.amber) : null,
        ),
        value: s.active,
        onChanged: (v) => ctrl.setEnabled(v),
      ),
    );
  }
}
