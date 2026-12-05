import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/db/local_data_cleaner.dart';
import '../../../core/sync/sync_providers.dart';
import 'account_service.dart';

/// Supabase accounts, or [UnavailableAccountService] in a local-only build.
final accountServiceProvider = Provider<AccountService>((ref) {
  final client = ref.watch(supabaseClientProvider);
  if (client == null) return const UnavailableAccountService();
  return SupabaseAccountService(
    client.auth,
    countUnsynced: () => ref.read(localDataCleanerProvider).unsyncedChanges(),
    sync: () async => ref.read(syncControllerProvider)?.syncNow(),
    clearLocalData: () => ref.read(localDataCleanerProvider).clear(),
  );
});

final accountUserProvider = StreamProvider<AccountUser?>(
  (ref) => ref.watch(accountServiceProvider).watchUser(),
);
