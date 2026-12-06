import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';

import '../../features/sources/data/moodle_auth.dart';

/// A Moodle failure, mapped to what the Sources screen shows ([code]). [moodleCode] is Moodle's
/// own `errorcode`, for logs.
class MoodleException implements Exception {
  const MoodleException(this.code, [this.moodleCode, this.message]);

  final MoodleErrorCode code;
  final String? moodleCode;
  final String? message;

  @override
  String toString() => 'MoodleException($code, $moodleCode, $message)';
}

/// What a site says about itself before anyone signs in (`tool_mobile_get_public_config`).
class MoodlePublicConfig {
  const MoodlePublicConfig({
    required this.siteName,
    required this.mobileServiceEnabled,
    required this.usesSso,
  });

  final String? siteName;
  final bool mobileServiceEnabled;

  /// True when users log in on a web page (SSO: `typeoflogin` 2 or 3), so username and
  /// password cannot be sent to `token.php`.
  final bool usesSso;
}

class MoodleSiteInfo {
  const MoodleSiteInfo({
    required this.userId,
    this.siteName,
    this.userFullName,
    this.username,
  });

  final int userId;
  final String? siteName;
  final String? userFullName;

  /// The Moodle username (contracts §2.18).
  final String? username;
}

class MoodleCourse {
  const MoodleCourse({
    required this.id,
    required this.fullName,
    this.shortName,
  });

  final int id;
  final String fullName;
  final String? shortName;
}

/// A file in a course (a resource or a file inside a folder module).
class MoodleFile {
  const MoodleFile({
    required this.fileName,
    required this.fileUrl,
    required this.size,
    required this.modified,
    this.mimeType,
    this.moduleId,
    this.section = 0,
  });

  final String fileName;

  /// Download address without the token (contracts §2.2 `moodle_file_url`).
  final String fileUrl;
  final int size;
  final DateTime modified;
  final String? mimeType;
  final int? moduleId;

  /// Course section number (week / topic), for ordering.
  final int section;
}

/// Moodle Web Services client (issue #16): the same API the Moodle mobile app uses
/// (`service=moodle_mobile_app`).
class MoodleClient {
  MoodleClient(String siteUrl, {Dio? dio})
    : siteUrl = siteUrl.endsWith('/')
          ? siteUrl.substring(0, siteUrl.length - 1)
          : siteUrl,
      _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 60),
            ),
          ) {
    _dio.options.validateStatus = (_) => true;
  }

  final String siteUrl;
  final Dio _dio;

  /// Checks that a Moodle is there and how users log in.
  Future<MoodlePublicConfig> publicConfig() async {
    final response = await _send(
      () => _dio.post<Object?>(
        '$siteUrl/lib/ajax/service-nologin.php',
        data: jsonEncode([
          {
            'index': 0,
            'methodname': 'tool_mobile_get_public_config',
            'args': {},
          },
        ]),
        options: Options(
          contentType: 'application/json',
          responseType: ResponseType.plain,
        ),
      ),
    );
    final body = _json(response.data);
    if (response.statusCode != 200 || body is! List || body.isEmpty) {
      throw const MoodleException(MoodleErrorCode.siteNotFound);
    }
    final first = body.first;
    if (first is! Map || first['error'] == true) {
      // Moodle older than 3.2, or the mobile plugin is missing.
      throw const MoodleException(MoodleErrorCode.servicesDisabled);
    }
    final data = first['data'];
    if (data is! Map) {
      throw const MoodleException(MoodleErrorCode.siteNotFound);
    }
    final typeOfLogin = (data['typeoflogin'] as num?)?.toInt() ?? 1;
    return MoodlePublicConfig(
      siteName: data['sitename'] as String?,
      mobileServiceEnabled: (data['enablemobilewebservice'] as num?) != 0,
      usesSso: typeOfLogin != 1,
    );
  }

  /// Exchanges username and password for a token. The password is sent once and never kept.
  Future<String> login(String username, String password) async {
    final response = await _send(
      () => _dio.post<Object?>(
        '$siteUrl/login/token.php',
        data: {
          'username': username,
          'password': password,
          'service': 'moodle_mobile_app',
        },
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          responseType: ResponseType.plain,
        ),
      ),
    );
    final body = _json(response.data);
    if (body is! Map) {
      throw MoodleException(
        response.statusCode == 404
            ? MoodleErrorCode.siteNotFound
            : MoodleErrorCode.unknown,
      );
    }
    final token = body['token'];
    if (token is String && token.isNotEmpty) return token;
    throw _error(body);
  }

  Future<MoodleSiteInfo> siteInfo(String token) async {
    final body = await _call(token, 'core_webservice_get_site_info');
    if (body is! Map || body['userid'] is! num) {
      throw const MoodleException(MoodleErrorCode.unknown);
    }
    return MoodleSiteInfo(
      userId: (body['userid'] as num).toInt(),
      siteName: body['sitename'] as String?,
      userFullName: body['fullname'] as String?,
      username: body['username'] as String?,
    );
  }

  Future<List<MoodleCourse>> courses(String token, int userId) async {
    final body = await _call(token, 'core_enrol_get_users_courses', {
      'userid': '$userId',
    });
    if (body is! List) return const [];
    return [
      for (final c in body)
        if (c is Map && c['id'] is num)
          MoodleCourse(
            id: (c['id'] as num).toInt(),
            fullName: _plain(c['fullname'] as String? ?? 'Course ${c['id']}'),
            shortName: c['shortname'] as String?,
          ),
    ];
  }

  /// Every file in the course, in section and module order.
  Future<List<MoodleFile>> courseFiles(String token, int courseId) async {
    final body = await _call(token, 'core_course_get_contents', {
      'courseid': '$courseId',
    });
    if (body is! List) return const [];
    final files = <MoodleFile>[];
    for (final section in body) {
      if (section is! Map) continue;
      final number = (section['section'] as num?)?.toInt() ?? 0;
      for (final module in (section['modules'] as List?) ?? const []) {
        if (module is! Map) continue;
        if (module['uservisible'] == false) continue;
        for (final c in (module['contents'] as List?) ?? const []) {
          if (c is! Map || c['type'] != 'file') continue;
          if (c['isexternalfile'] == true) continue;
          final url = c['fileurl'];
          final name = c['filename'];
          if (url is! String || name is! String || name.isEmpty) continue;
          files.add(
            MoodleFile(
              fileName: name,
              fileUrl: _withoutToken(url),
              size: (c['filesize'] as num?)?.toInt() ?? 0,
              modified: DateTime.fromMillisecondsSinceEpoch(
                ((c['timemodified'] as num?)?.toInt() ?? 0) * 1000,
                isUtc: true,
              ),
              mimeType: c['mimetype'] as String?,
              moduleId: (module['id'] as num?)?.toInt(),
              section: number,
            ),
          );
        }
      }
    }
    return files;
  }

  /// Downloads [fileUrl] to [target] (written to a temp file first, then renamed, so a
  /// half-finished download is never mistaken for the file).
  Future<void> download(String token, String fileUrl, File target) async {
    final uri = Uri.parse(fileUrl);
    final withToken = uri.replace(
      queryParameters: {...uri.queryParameters, 'token': token},
    );
    final partial = File('${target.path}.part');
    await target.parent.create(recursive: true);
    try {
      final response = await _send(
        () => _dio.download(withToken.toString(), partial.path),
      );
      if (response.statusCode != 200) {
        throw MoodleException(
          MoodleErrorCode.unknown,
          'http_${response.statusCode}',
        );
      }
      // Moodle answers errors (bad token, no access) with a JSON body and status 200.
      final type = response.headers.value(Headers.contentTypeHeader) ?? '';
      if (type.contains('json')) {
        final body = _json(await partial.readAsString());
        throw body is Map
            ? _error(body)
            : const MoodleException(MoodleErrorCode.unknown);
      }
      if (await target.exists()) await target.delete();
      await partial.rename(target.path);
    } finally {
      if (await partial.exists()) await partial.delete();
    }
  }

  // ---------------------------------------------------------------------------

  Future<Object?> _call(
    String token,
    String function, [
    Map<String, String> args = const {},
  ]) async {
    final response = await _send(
      () => _dio.post<Object?>(
        '$siteUrl/webservice/rest/server.php',
        data: {
          'wstoken': token,
          'wsfunction': function,
          'moodlewsrestformat': 'json',
          ...args,
        },
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          responseType: ResponseType.plain,
        ),
      ),
    );
    if (response.statusCode == 404) {
      throw const MoodleException(MoodleErrorCode.siteNotFound);
    }
    final body = _json(response.data);
    if (body is Map &&
        (body['exception'] != null || body['errorcode'] != null)) {
      throw _error(body);
    }
    return body;
  }

  Future<Response<T>> _send<T>(Future<Response<T>> Function() request) async {
    try {
      return await request();
    } on DioException catch (e) {
      if (e.error is MoodleException) throw e.error! as MoodleException;
      final offline = switch (e.type) {
        DioExceptionType.connectionTimeout ||
        DioExceptionType.receiveTimeout ||
        DioExceptionType.sendTimeout ||
        DioExceptionType.connectionError => true,
        DioExceptionType.unknown => e.error is SocketException,
        _ => false,
      };
      throw MoodleException(
        offline ? MoodleErrorCode.network : MoodleErrorCode.unknown,
        e.type.name,
        e.message,
      );
    } on SocketException catch (e) {
      throw MoodleException(MoodleErrorCode.network, 'socket', e.message);
    }
  }

  static Object? _json(Object? data) {
    if (data is! String) return data;
    try {
      return jsonDecode(data);
    } on FormatException {
      return null;
    }
  }

  static MoodleException _error(Map<Object?, Object?> body) {
    final code = body['errorcode'] as String?;
    final message = (body['error'] ?? body['message']) as String?;
    final mapped = switch (code) {
      'invalidlogin' ||
      'invalidtoken' ||
      'usernamenotfound' ||
      'accessexception' => MoodleErrorCode.invalidLogin,
      'enablewsdescription' ||
      'servicenotavailable' ||
      'webservicesnotenabled' => MoodleErrorCode.servicesDisabled,
      _ => MoodleErrorCode.unknown,
    };
    return MoodleException(mapped, code, message);
  }

  /// Removes a token Moodle may have put in the URL.
  static String _withoutToken(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.queryParameters.containsKey('token')) return url;
    final query = {...uri.queryParameters}..remove('token');
    return uri
        .replace(queryParameters: query.isEmpty ? null : query)
        .toString();
  }

  /// Course names may contain HTML entities and multilang tags.
  static String _plain(String text) => text
      .replaceAll(RegExp(r'<[^>]*>'), '')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .trim();
}
