import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// "Remember me" for this device. On (the default): the app opens straight
/// into the account. Off: the password is asked again each time the app
/// starts. The account itself stays signed in, so syncing and the data on
/// this device are kept.
final rememberMeProvider = AsyncNotifierProvider<RememberMe, bool>(
  RememberMe.new,
);

class RememberMe extends AsyncNotifier<bool> {
  static const key = 'account.remember_me';

  @override
  Future<bool> build() async {
    try {
      return (await SharedPreferences.getInstance()).getBool(key) ?? true;
    } catch (_) {
      return true;
    }
  }

  Future<void> set(bool remember) async {
    state = AsyncData(remember);
    try {
      await (await SharedPreferences.getInstance()).setBool(key, remember);
    } catch (_) {
      // Not saved: it applies to this run only.
    }
  }
}

/// True once the password was typed in this run, so the app stays open
/// even when "Remember me" is off.
final unlockedProvider = NotifierProvider<Unlocked, bool>(Unlocked.new);

class Unlocked extends Notifier<bool> {
  @override
  bool build() => false;

  void unlock() => state = true;
}
