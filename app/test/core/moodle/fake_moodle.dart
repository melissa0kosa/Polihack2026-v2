import 'dart:convert';
import 'dart:io';

/// A tiny Moodle on localhost that answers like the real one (shapes taken from
/// sandbox.moodledemo.net).
class FakeMoodle {
  FakeMoodle._(this._server);

  static Future<FakeMoodle> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final moodle = FakeMoodle._(server);
    server.listen(moodle._handle);
    return moodle;
  }

  final HttpServer _server;

  String get url => 'http://localhost:${_server.port}';

  // --- Site behaviour, changeable per test -----------------------------------
  int typeOfLogin = 1;
  int mobileService = 1;
  bool isMoodle = true;
  String username = 'student';
  String password = 'sandbox24';
  String token = 'tok-1234567890abcdef1234';
  String? loginErrorCode;

  /// Whether site info includes `username`, as real Moodle sites do.
  bool siteInfoHasUsername = true;

  /// Courses for core_enrol_get_users_courses.
  List<Map<String, Object?>> courses = [
    {'id': 2, 'shortname': 'ALG', 'fullname': 'Algorithms &amp; Data'},
  ];

  /// core_course_get_contents per course id.
  Map<int, List<Map<String, Object?>>> contents = {};

  /// Bytes served for file downloads, by path.
  Map<String, List<int>> files = {};

  final requests = <String>[];
  final downloads = <Uri>[];

  Future<void> close() => _server.close(force: true);

  Future<void> _handle(HttpRequest request) async {
    final path = request.uri.path;
    requests.add(path);
    final body = await utf8.decodeStream(request);
    final form =
        request.method == 'POST' &&
            (request.headers.contentType?.mimeType ==
                'application/x-www-form-urlencoded')
        ? Uri.splitQueryString(body)
        : <String, String>{};
    final response = request.response;

    void json(Object? value, [int status = 200]) {
      response
        ..statusCode = status
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(value));
    }

    if (!isMoodle) {
      response
        ..statusCode = 404
        ..write('<html>Not found</html>');
    } else if (path == '/lib/ajax/service-nologin.php') {
      json([
        {
          'error': false,
          'data': {
            'sitename': 'Fake Moodle',
            'typeoflogin': typeOfLogin,
            'enablemobilewebservice': mobileService,
          },
        },
      ]);
    } else if (path == '/login/token.php') {
      if (mobileService == 0) {
        json({
          'error': 'Web services are disabled',
          'errorcode': 'enablewsdescription',
        });
      } else if (loginErrorCode != null) {
        json({'error': 'Nope', 'errorcode': loginErrorCode});
      } else if (form['username'] == username &&
          form['password'] == password &&
          form['service'] == 'moodle_mobile_app') {
        json({'token': token, 'privatetoken': 'private'});
      } else {
        json({
          'error': 'Invalid login, please try again',
          'errorcode': 'invalidlogin',
        });
      }
    } else if (path == '/webservice/rest/server.php') {
      if (form['wstoken'] != token) {
        json({
          'exception': r'core\exception\moodle_exception',
          'errorcode': 'invalidtoken',
          'message': 'Invalid token - token not found',
        });
      } else {
        switch (form['wsfunction']) {
          case 'core_webservice_get_site_info':
            json({
              'sitename': 'Fake Moodle',
              'fullname': 'Sam Student',
              'userid': 4,
              'siteurl': url,
              if (siteInfoHasUsername) 'username': username,
            });
          case 'core_enrol_get_users_courses':
            json(form['userid'] == '4' ? courses : <Object>[]);
          case 'core_course_get_contents':
            json(contents[int.parse(form['courseid']!)] ?? <Object>[]);
          default:
            json({
              'exception': 'dml_missing_record_exception',
              'errorcode': 'invalidrecord',
              'message': 'Can not find data record in database table external_functions.',
            });
        }
      }
    } else if (path.startsWith('/webservice/pluginfile.php')) {
      downloads.add(request.uri);
      final bytes = files['/${request.uri.pathSegments.join('/')}'];
      if (request.uri.queryParameters['token'] != token) {
        json({'error': 'Invalid token', 'errorcode': 'invalidtoken'});
      } else if (bytes == null) {
        response.statusCode = 404;
      } else {
        response.headers.contentType = ContentType('application', 'pdf');
        response.add(bytes);
      }
    } else {
      response.statusCode = 404;
    }
    await response.close();
  }

  /// A resource module with one file, as core_course_get_contents returns it.
  Map<String, Object?> resource(
    int moduleId,
    String fileName, {
    int timeModified = 1700000000,
    String mime = 'application/pdf',
    bool visible = true,
  }) {
    final path =
        '/webservice/pluginfile.php/$moduleId/mod_resource/content/1/$fileName';
    files.putIfAbsent(path, () => utf8.encode('content of $fileName'));
    return {
      'id': moduleId,
      'name': fileName,
      'modname': 'resource',
      'uservisible': visible,
      'contents': [
        {
          'type': 'file',
          'filename': fileName,
          'filepath': '/',
          'filesize': files[path]!.length,
          'fileurl':
              '$url${path.split('/').map(Uri.encodeComponent).join('/')}?forcedownload=1',
          'timemodified': timeModified,
          'mimetype': mime,
        },
      ],
    };
  }
}
