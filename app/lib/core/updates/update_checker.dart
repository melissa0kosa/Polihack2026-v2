import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

/// A version as `MAJOR.MINOR.PATCH`, compared number by number.
@immutable
class AppVersion implements Comparable<AppVersion> {
  const AppVersion(this.major, this.minor, this.patch);

  /// Reads `1.2.3`, `v1.2.3`, `1.2` or `1.2.3+4` / `1.2.3-beta` (the suffix is ignored).
  /// Null when it isn't a version.
  static AppVersion? tryParse(String? value) {
    final m = RegExp(r'^[vV]?(\d+)\.(\d+)(?:\.(\d+))?(?:[-+].*)?$')
        .firstMatch(value?.trim() ?? '');
    if (m == null) return null;
    return AppVersion(
      int.parse(m[1]!),
      int.parse(m[2]!),
      int.parse(m[3] ?? '0'),
    );
  }

  final int major;
  final int minor;
  final int patch;

  @override
  int compareTo(AppVersion other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    return patch.compareTo(other.patch);
  }

  bool operator >(AppVersion other) => compareTo(other) > 0;

  @override
  bool operator ==(Object other) =>
      other is AppVersion && compareTo(other) == 0;

  @override
  int get hashCode => Object.hash(major, minor, patch);

  @override
  String toString() => '$major.$minor.$patch';
}

/// A published installer newer than the running app.
@immutable
class AppUpdate {
  const AppUpdate({required this.version, required this.downloadUrl});

  final AppVersion version;

  /// The `Sparq-Setup-…` installer, or the release page when it has no such asset.
  /// "Download" opens it in the browser; nothing is installed by the app.
  final String downloadUrl;

  @override
  bool operator ==(Object other) =>
      other is AppUpdate &&
      other.version == version &&
      other.downloadUrl == downloadUrl;

  @override
  int get hashCode => Object.hash(version, downloadUrl);

  @override
  String toString() => 'AppUpdate($version, $downloadUrl)';
}

/// Tells the user when a newer Sparq installer is out (#260).
///
/// Asks GitHub for the latest release at most once a day; in between it answers from what it
/// stored last time, so the banner still shows on every start. "Not now" ([skip]) hides that
/// version until a newer one comes out. Offline, rate-limited or any other error means no
/// update: [check] never throws, and it never blocks startup.
///
/// Per device, in a small JSON file in the app's data folder (like the upload switch).
class UpdateChecker {
  UpdateChecker({
    Dio? dio,
    Future<String> Function()? currentVersion,
    Future<Directory> Function()? directory,
    DateTime Function()? clock,
    bool? supported,
  }) : _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 10),
               receiveTimeout: const Duration(seconds: 10),
             ),
           ),
       _currentVersion = currentVersion ?? _platformVersion,
       _directory = directory ?? getApplicationSupportDirectory,
       _clock = clock ?? DateTime.now,
       _supported = supported ?? defaultSupported;

  /// Only Windows has an installer for now, and only release builds ask (so tests and
  /// `flutter run` never call GitHub). `--dart-define=UPDATE_CHECK=true` turns it on in a debug
  /// build, to try the banner.
  static bool get defaultSupported =>
      !kIsWeb &&
      Platform.isWindows &&
      (kReleaseMode || const bool.fromEnvironment('UPDATE_CHECK'));

  static const releasesUrl =
      'https://api.github.com/repos/melissa0kosa/Polihack2026-v2/releases/latest';
  static const installerPrefix = 'Sparq-Setup-';
  static const checkEvery = Duration(days: 1);

  final Dio _dio;
  final Future<String> Function() _currentVersion;
  final Future<Directory> Function() _directory;
  final DateTime Function() _clock;
  final bool _supported;

  static Future<String> _platformVersion() async =>
      (await PackageInfo.fromPlatform()).version;

  /// The newer release, or null when there is none, it was skipped, or anything failed.
  Future<AppUpdate?> check() async {
    if (!_supported) return null;
    try {
      final current = AppVersion.tryParse(await _currentVersion());
      if (current == null) return null;
      var state = await _load();
      final checkedAt = state.checkedAt;
      final now = _clock().toUtc();
      if (checkedAt == null ||
          now.difference(checkedAt) >= checkEvery ||
          now.isBefore(checkedAt)) {
        final latest = await _fetchLatest();
        // A failed request is retried at the next start, not after a day.
        if (latest == null) return _newer(state, current);
        state = state.copyWith(
          checkedAt: now,
          latest: latest.version.toString(),
          downloadUrl: latest.downloadUrl,
        );
        await _save(state);
      }
      return _newer(state, current);
    } catch (e) {
      debugPrint('Update check failed: $e');
      return null;
    }
  }

  /// "Not now": hides [update] until a newer version is out.
  Future<void> skip(AppUpdate update) async {
    try {
      await _save((await _load()).copyWith(skipped: update.version.toString()));
    } catch (e) {
      debugPrint('Update skip not saved: $e');
    }
  }

  AppUpdate? _newer(_State state, AppVersion current) {
    final latest = AppVersion.tryParse(state.latest);
    final url = state.downloadUrl;
    if (latest == null || url == null || !(latest > current)) return null;
    final skipped = AppVersion.tryParse(state.skipped);
    if (skipped != null && !(latest > skipped)) return null;
    return AppUpdate(version: latest, downloadUrl: url);
  }

  Future<AppUpdate?> _fetchLatest() async {
    try {
      final response = await _dio.get<Object?>(
        releasesUrl,
        options: Options(
          headers: {'Accept': 'application/vnd.github+json'},
          responseType: ResponseType.json,
        ),
      );
      final data = response.data;
      if (data is! Map) return null;
      final version = AppVersion.tryParse(data['tag_name'] as String?);
      if (version == null) return null;
      String? url;
      for (final asset in (data['assets'] as List?) ?? const []) {
        if (asset is Map &&
            '${asset['name']}'.startsWith(installerPrefix) &&
            asset['browser_download_url'] is String) {
          url = asset['browser_download_url'] as String;
          break;
        }
      }
      url ??= data['html_url'] as String?;
      if (url == null || !url.startsWith('https://')) return null;
      return AppUpdate(version: version, downloadUrl: url);
    } catch (e) {
      // Offline, rate-limited (403/429), no release yet (404), unexpected JSON.
      debugPrint('Update check: no release info: $e');
      return null;
    }
  }

  Future<File> get _file async => File(
    '${(await _directory()).path}${Platform.pathSeparator}update_check.json',
  );

  Future<_State> _load() async {
    try {
      final file = await _file;
      if (!await file.exists()) return const _State();
      final json = jsonDecode(await file.readAsString());
      if (json is! Map) return const _State();
      return _State(
        checkedAt: DateTime.tryParse('${json['checked_at']}')?.toUtc(),
        latest: json['latest'] as String?,
        downloadUrl: json['download_url'] as String?,
        skipped: json['skipped'] as String?,
      );
    } catch (e) {
      debugPrint('Update check state unreadable, starting over: $e');
      return const _State();
    }
  }

  Future<void> _save(_State state) async {
    final file = await _file;
    await file.parent.create(recursive: true);
    await file.writeAsString(
      jsonEncode({
        'checked_at': state.checkedAt?.toIso8601String(),
        'latest': state.latest,
        'download_url': state.downloadUrl,
        'skipped': state.skipped,
      }),
    );
  }
}

class _State {
  const _State({this.checkedAt, this.latest, this.downloadUrl, this.skipped});

  final DateTime? checkedAt;
  final String? latest;
  final String? downloadUrl;
  final String? skipped;

  _State copyWith({
    DateTime? checkedAt,
    String? latest,
    String? downloadUrl,
    String? skipped,
  }) => _State(
    checkedAt: checkedAt ?? this.checkedAt,
    latest: latest ?? this.latest,
    downloadUrl: downloadUrl ?? this.downloadUrl,
    skipped: skipped ?? this.skipped,
  );
}

final updateCheckerProvider = Provider<UpdateChecker>((ref) => UpdateChecker());

/// For the banner: the newer installer, or null (none, skipped, not Windows, or the check
/// failed). Never an error. [skip] is "Not now".
///
/// ```dart
/// final update = ref.watch(availableUpdateProvider).value;
/// if (update != null) ... 'Sparq ${update.version} is available'
/// // Download: launchUrl(Uri.parse(update.downloadUrl))
/// // Not now:  ref.read(availableUpdateProvider.notifier).skip()
/// ```
final availableUpdateProvider =
    AsyncNotifierProvider<AvailableUpdate, AppUpdate?>(AvailableUpdate.new);

class AvailableUpdate extends AsyncNotifier<AppUpdate?> {
  @override
  Future<AppUpdate?> build() => ref.read(updateCheckerProvider).check();

  /// Hides the shown update until a newer version is out.
  Future<void> skip() async {
    final update = state.value;
    state = const AsyncData(null);
    if (update != null) await ref.read(updateCheckerProvider).skip(update);
  }
}
