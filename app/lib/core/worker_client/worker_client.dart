import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../models/chat.dart';
import '../models/note.dart';
import '../models/quiz.dart';
import 'worker_models.dart';

/// Returns the current Supabase access token, or null when signed out.
typedef AccessTokenProvider = FutureOr<String?> Function();

/// MIME types the worker accepts (contracts §3.2), by file extension.
const workerMimeTypes = {
  'pdf': 'application/pdf',
  'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  'mp3': 'audio/mpeg',
  'm4a': 'audio/mp4',
  'ogg': 'audio/ogg',
  'opus': 'audio/ogg',
  'wav': 'audio/wav',
  'mp4': 'video/mp4',
};

/// The MIME type for [fileName], or null if the worker does not support it.
String? workerMimeTypeFor(String fileName) {
  final dot = fileName.lastIndexOf('.');
  if (dot < 0) return null;
  return workerMimeTypes[fileName.substring(dot + 1).toLowerCase()];
}

/// Client for the worker HTTP API (contracts §3).
///
/// Every failure is thrown as a [WorkerException] with the contract error
/// code; network problems use `network_error` / `timeout`. GET requests are
/// retried on network errors and 5xx responses; uploads are not.
/// How long the app waits for plan advice (contracts §3.3: the worker answers within 20 s).
const planAdviceTimeout = Duration(seconds: 30);

/// The worker's answer to `POST /v1/plan/advice`: review weights by lecture id, course
/// weights by course id (v10, only when other exams overlap) and 1–2 sentences of advice.
class PlanAdvice {
  const PlanAdvice({
    required this.weights,
    required this.text,
    this.courseWeights = const {},
  });

  final Map<String, double> weights;

  /// `course_weights` (contracts §3.3, v10): multiplies that plan's required rate when
  /// overlapping plans share a day (§2.11). Empty when the answer has none.
  final Map<String, double> courseWeights;
  final String text;
}

class WorkerClient {
  WorkerClient({
    required String baseUrl,
    required this.accessToken,
    Dio? dio,
    this.retries = 2,
    this.retryDelay = const Duration(seconds: 1),
  }) : _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 10),
               receiveTimeout: const Duration(seconds: 60),
             ),
           ) {
    final url = baseUrl.trim();
    try {
      final parsed = Uri.parse(url);
      if (!parsed.hasScheme || parsed.host.isEmpty) {
        throw FormatException('no scheme or host', url);
      }
      _dio.options.baseUrl = url.endsWith('/')
          ? url.substring(0, url.length - 1)
          : url;
    } on Object catch (e) {
      // A bad WORKER_URL must not stop the app from opening (#252): processing stays off
      // and every call fails like an unreachable worker, so lectures wait instead of failing.
      _configError =
          'The worker address "$baseUrl" is not valid '
          '(${e is FormatException ? e.message : e}).';
      debugPrint('Worker: $_configError');
    }
    // Errors are mapped by status code below, never thrown by dio for 4xx/5xx.
    _dio.options.validateStatus = (_) => true;
  }

  final Dio _dio;

  /// Why the worker can't be used, when its address (`WORKER_URL`) is not a valid URL; null
  /// when it is fine. Every call then throws `network_error` with this message (#252).
  String? get configError => _configError;
  String? _configError;

  /// Supplies the Supabase access token for each request.
  final AccessTokenProvider accessToken;
  final int retries;
  final Duration retryDelay;

  /// Uploads a lecture file and starts processing (`POST /v1/lectures`).
  /// Uploading again with the same lecture id re-processes it.
  Future<UploadResult> uploadLecture({
    required String filePath,
    required String fileName,
    required UploadMetadata metadata,
    String? mimeType,
    void Function(int sent, int total)? onProgress,
    CancelToken? cancelToken,
  }) async {
    final mime = mimeType ?? workerMimeTypeFor(fileName);
    if (mime == null) {
      throw WorkerException(
        'unsupported_file_type',
        'Only PDF, PPTX, MP3, MP4, OGG and WAV files are supported.',
      );
    }
    final MultipartFile file;
    try {
      file = await MultipartFile.fromFile(
        filePath,
        filename: fileName,
        contentType: DioMediaType.parse(mime),
      );
    } on FileSystemException {
      throw const WorkerException(
        'file_not_found',
        'The lecture file could not be read. It may have been moved or deleted.',
      );
    }
    final form = FormData.fromMap({
      'file': file,
      'metadata': jsonEncode(metadata.toJson()),
    });
    final response = await _send(
      () async => _dio.post<Object?>(
        '/v1/lectures',
        data: form,
        options: await _auth(Options(sendTimeout: const Duration(minutes: 10))),
        onSendProgress: onProgress,
        cancelToken: cancelToken,
      ),
      retry: false,
    );
    return UploadResult.fromJson(_jsonMap(response));
  }

  /// Current state of a job (`GET /v1/jobs/{job_id}`).
  Future<WorkerJob> getJob(String jobId) async =>
      WorkerJob.fromJson(_jsonMap(await _get('/v1/jobs/$jobId')));

  /// Polls a job until it is ready or failed, emitting every state.
  ///
  /// [interval]: contracts §3.3 asks for 3 s while the lecture is visible and
  /// 15 s otherwise. Network errors while polling are retried; the stream ends
  /// with an error only for non-retryable problems or after [timeout].
  Stream<WorkerJob> watchJob(
    String jobId, {
    Duration interval = const Duration(seconds: 3),
    Duration timeout = const Duration(minutes: 30),
  }) async* {
    final deadline = DateTime.now().add(timeout);
    while (true) {
      WorkerJob? job;
      try {
        job = await getJob(jobId);
      } on WorkerException catch (e) {
        if (!e.isRetryable) rethrow;
      }
      if (job != null) {
        yield job;
        if (job.isFinished) return;
      }
      if (DateTime.now().isAfter(deadline)) {
        throw const WorkerException(
          'timeout',
          'The lecture is taking too long to process.',
        );
      }
      await Future<void>.delayed(interval);
    }
  }

  /// The note plus the lecture fields set by the worker.
  Future<({WorkerLectureInfo lecture, Note note})> getNotes(
    String lectureId,
  ) async {
    final json = _jsonMap(await _get('/v1/lectures/$lectureId/notes'));
    return (
      lecture: WorkerLectureInfo.fromJson(
        json['lecture']! as Map<String, Object?>,
      ),
      note: Note.fromJson(json['note']! as Map<String, Object?>),
    );
  }

  /// Flashcards as contract JSON (contracts §2.6). Parsed by the flashcard
  /// model once it exists (#10).
  Future<List<Map<String, Object?>>> getFlashcards(String lectureId) async {
    final json = _jsonMap(await _get('/v1/lectures/$lectureId/flashcards'));
    return [
      for (final item in json['flashcards']! as List<Object?>)
        if (item is Map<String, Object?>) item,
    ];
  }

  Future<List<QuizQuestion>> getQuiz(String lectureId) async {
    final json = _jsonMap(await _get('/v1/lectures/$lectureId/quiz'));
    return [
      for (final item in json['questions']! as List<Object?>)
        if (item is Map<String, Object?>) QuizQuestion.fromJson(item),
    ];
  }

  /// PNG bytes of one slide, or null when the lecture has no such slide.
  Future<Uint8List?> getSlide(String lectureId, int slide) async {
    final response = await _send(
      () async => _dio.get<List<int>>(
        '/v1/lectures/$lectureId/slides/$slide',
        options: await _auth(Options(responseType: ResponseType.bytes)),
      ),
      allowNotFound: true,
    );
    if (response.statusCode == 404) return null;
    final data = response.data;
    return data is List<int> ? Uint8List.fromList(data) : null;
  }

  /// Asks a question about the course's lectures
  /// (`POST /v1/courses/{course_id}/chat`, contracts §3.3).
  ///
  /// [messages] is the conversation so far, oldest first, ending with the
  /// user's question. It is trimmed with [ChatTurn.forRequest] (last 12 turns,
  /// each at most 4000 characters), so normal use never gets a 400 for length.
  /// [lectureIds]: the course's live, ready lectures (or one, for "ask this
  /// lecture"); the app always sends them so deleted lectures are never cited.
  ///
  /// Not retried: the worker already retries the model for up to 50 s, so the
  /// caller shows a retry button instead. Errors: `not_found` (no processed
  /// lectures), `not_ready` (lectures need re-processing for chat),
  /// `generation_failed` (model unavailable or too slow), plus the client's
  /// `network_error` / `timeout` / `unauthorized`.
  Future<ChatReply> chat(
    String courseId, {
    required List<ChatTurn> messages,
    List<String>? lectureIds,
    String outputLanguage = 'en',
    CancelToken? cancelToken,
  }) async {
    final turns = ChatTurn.forRequest(messages);
    if (turns.isEmpty || turns.last.role != ChatRole.user) {
      throw const WorkerException(
        'invalid_request',
        'The last chat message must be a question from the user.',
      );
    }
    final response = await _send(
      () async => _dio.post<Object?>(
        '/v1/courses/$courseId/chat',
        data: {
          'messages': [for (final turn in turns) turn.toJson()],
          'lecture_ids': lectureIds,
          'output_language': outputLanguage,
        },
        options: await _auth(Options(contentType: Headers.jsonContentType)),
        cancelToken: cancelToken,
      ),
      retry: false,
    );
    final json = _jsonMap(response);
    if (json case {
      'answer': String _,
      'grounded': bool _,
      'citations': List<Object?> _,
    }) {
      try {
        return ChatReply.fromJson(json);
      } on Object {
        // fall through: a citation did not parse
      }
    }
    throw WorkerException(
      'invalid_response',
      'Unexpected chat response from the worker.',
      statusCode: response.statusCode,
    );
  }

  /// Optional AI advice for a study plan (`POST /v1/plan/advice`, contracts §3.3, #174).
  /// [summary] is the plan summary (`StudyPlanRepository.adviceSummary`). Not retried: the
  /// caller asks at most once per plan per day and keeps the plan without advice on any error.
  /// Waits up to [planAdviceTimeout]. Errors: `quota_exceeded` (with `retryAt`),
  /// `generation_failed`, `invalid_response`, plus `network_error` / `timeout` /
  /// `unauthorized`.
  Future<PlanAdvice> planAdvice(Map<String, Object?> summary) async {
    final response = await _send(
      () async => _dio.post<Object?>(
        '/v1/plan/advice',
        data: summary,
        options: await _auth(
          Options(
            contentType: Headers.jsonContentType,
            receiveTimeout: planAdviceTimeout,
          ),
        ),
      ),
      retry: false,
    );
    final json = _jsonMap(response);
    if (json case {
      'advice_text': String text,
      'weights': List<Object?> weights,
    }) {
      return PlanAdvice(
        weights: {
          for (final w in weights)
            if (w case {'lecture_id': String id, 'factor': num factor})
              id: factor.toDouble(),
        },
        courseWeights: {
          if (json['course_weights'] case final List<Object?> courseWeights)
            for (final w in courseWeights)
              if (w case {'course_id': String id, 'factor': num factor})
                id: factor.toDouble(),
        },
        text: text,
      );
    }
    throw WorkerException(
      'invalid_response',
      'Unexpected plan advice from the worker.',
      statusCode: response.statusCode,
    );
  }

  // --- internals ------------------------------------------------------------

  Future<Response<Object?>> _get(String path) => _send(
    () async => _dio.get<Object?>(path, options: await _auth(Options())),
  );

  Future<Options> _auth(Options options) async {
    final token = await accessToken();
    if (token == null || token.isEmpty) {
      throw const WorkerException('unauthorized', 'Not signed in.');
    }
    return options.copyWith(headers: {'Authorization': 'Bearer $token'});
  }

  Future<Response<T>> _send<T>(
    Future<Response<T>> Function() request, {
    bool retry = true,
    bool allowNotFound = false,
  }) async {
    final badConfig = _configError;
    if (badConfig != null) throw WorkerException('network_error', badConfig);
    for (var attempt = 0; ; attempt++) {
      try {
        final response = await request();
        final status = response.statusCode ?? 0;
        if (status >= 200 && status < 300) return response;
        if (allowNotFound && status == 404) return response;
        final error = _errorFrom(response);
        // A used-up AI quota does not come back within seconds: retrying only spends calls.
        if (retry &&
            status >= 500 &&
            error.code != 'quota_exceeded' &&
            attempt < retries) {
          await Future<void>.delayed(retryDelay * (attempt + 1));
          continue;
        }
        throw error;
      } on DioException catch (e) {
        if (e.type == DioExceptionType.cancel) {
          throw const WorkerException(
            'cancelled',
            'The request was cancelled.',
          );
        }
        final timedOut =
            e.type == DioExceptionType.connectionTimeout ||
            e.type == DioExceptionType.sendTimeout ||
            e.type == DioExceptionType.receiveTimeout;
        if (retry && attempt < retries) {
          await Future<void>.delayed(retryDelay * (attempt + 1));
          continue;
        }
        throw WorkerException(
          timedOut ? 'timeout' : 'network_error',
          timedOut
              ? 'The worker did not answer in time.'
              : 'Could not reach the worker. Check your connection.',
        );
      }
    }
  }

  static WorkerException _errorFrom(Response<Object?> response) {
    final status = response.statusCode;
    Object? body = response.data;
    if (body is List<int>) {
      try {
        body = jsonDecode(utf8.decode(body));
      } on FormatException {
        body = null;
      }
    } else if (body is String) {
      try {
        body = jsonDecode(body);
      } on FormatException {
        body = null;
      }
    }
    if (body case {'error': final Map<Object?, Object?> error}
        when error['code'] is String && error['message'] is String) {
      return WorkerException.fromErrorJson(error, statusCode: status);
    }
    return WorkerException(
      status != null && status >= 500 ? 'internal_error' : 'invalid_response',
      'Unexpected worker response ($status).',
      statusCode: status,
    );
  }

  static Map<String, Object?> _jsonMap(Response<Object?> response) {
    var data = response.data;
    if (data is String) {
      try {
        data = jsonDecode(data);
      } on FormatException {
        data = null;
      }
    }
    if (data is Map<String, Object?>) return data;
    throw WorkerException(
      'invalid_response',
      'Unexpected worker response.',
      statusCode: response.statusCode,
    );
  }
}
