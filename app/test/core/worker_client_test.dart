import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/models/chat.dart';
import 'package:study_app/core/models/note.dart';
import 'package:study_app/core/models/quiz.dart';
import 'package:study_app/core/worker_client/lecture_processor.dart';
import 'package:study_app/core/worker_client/worker_client.dart';
import 'package:study_app/core/worker_client/worker_models.dart';
import 'package:study_app/core/worker_client/worker_slide_image_loader.dart';

const lectureId = '4b6f0c2e-8a1d-4f3b-9c7e-2d5a6b8e1f00';
const courseId = '9d1e7a40-2c3b-4e5f-8a9b-0c1d2e3f4a5b';
const jobId = 'e2a1c9b8-7d6f-4e5a-9b8c-1d2e3f4a5b6c';

/// A fake worker: each request is answered by [handler].
class FakeWorker implements HttpClientAdapter {
  FakeWorker(this.handler);

  final FutureOr<ResponseBody> Function(RequestOptions options, String body)
  handler;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final bytes = <int>[];
    if (requestStream != null) {
      await for (final chunk in requestStream) {
        bytes.addAll(chunk);
      }
    }
    return handler(options, latin1.decode(bytes));
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody json(Object body, [int status = 200]) => ResponseBody.fromString(
  jsonEncode(body),
  status,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);

ResponseBody error(int status, String code, [String message = 'boom']) => json({
  'error': {'code': code, 'message': message},
}, status);

Map<String, Object?> job(String status, {String stage = 'done', Map? error}) =>
    {
      'job_id': jobId,
      'lecture_id': lectureId,
      'status': status,
      'stage': stage,
      'progress': status == 'ready' ? 1.0 : 0.35,
      'error': error,
    };

final noteJson = {
  'lecture': {
    'id': lectureId,
    'suggested_title': 'Heaps and Priority Queues',
    'source_language': 'ro',
    'output_language': 'en',
    'slide_count': 34,
    'duration_sec': null,
    'estimated_minutes': 68,
  },
  'note': {
    'id': '1f2e3d4c-5b6a-4978-8695-a4b3c2d1e0f9',
    'lecture_id': lectureId,
    'language': 'en',
    'verified': true,
    'model': 'gemini-3.7-flash',
    'generated_at': '2026-12-05T14:03:00Z',
    'content': {
      'summary': {
        'text': 'Heaps.',
        'citations': [
          {'lecture_id': lectureId, 'slide': 2},
        ],
      },
      'sections': [],
      'key_concepts': [],
      'glossary': [],
      'exam_topics': [],
    },
  },
};

final quizJson = {
  'lecture_id': lectureId,
  'questions': [
    {
      'id': '0c9b8a7d-6e5f-4a3b-9c2d-1e0f9a8b7c6d',
      'lecture_id': lectureId,
      'course_id': courseId,
      'question': 'Where is the minimum?',
      'options': [
        for (final id in ['a', 'b', 'c', 'd']) {'id': id, 'text': 'opt $id'},
      ],
      'correct_option_id': 'a',
      'explanation': 'Root.',
      'topic': 'Heaps',
      'concept_id': 'k1',
      'bloom_level': 'apply',
      'difficulty': 'easy',
      'citations': [],
    },
  ],
};

/// Answers the happy path; [jobStates] are returned by successive job polls.
FakeWorker happyWorker({List<Map<String, Object?>>? jobStates}) {
  final states = [
    ...(jobStates ?? [job('ready')]),
  ];
  return FakeWorker((o, body) {
    final path = o.path;
    if (o.method == 'POST' && path == '/v1/lectures') {
      return json({
        'job_id': jobId,
        'lecture_id': lectureId,
        'status': 'queued',
      }, 202);
    }
    if (path == '/v1/jobs/$jobId') {
      return json(states.length > 1 ? states.removeAt(0) : states.first);
    }
    if (path.endsWith('/notes')) return json(noteJson);
    if (path.endsWith('/flashcards')) {
      return json({
        'lecture_id': lectureId,
        'flashcards': [
          {'id': 'c1', 'front': 'Q?', 'back': 'A.'},
        ],
      });
    }
    if (path.endsWith('/quiz')) return json(quizJson);
    if (path.endsWith('/slides/1')) {
      return ResponseBody.fromBytes([0x89, 0x50, 0x4E, 0x47], 200);
    }
    if (path.contains('/slides/')) return error(404, 'not_found');
    return error(404, 'not_found');
  });
}

WorkerClient clientFor(FakeWorker worker, {String? token = 'tok'}) {
  final dio = Dio()..httpClientAdapter = worker;
  return WorkerClient(
    baseUrl: 'http://worker.test/',
    accessToken: () => token,
    dio: dio,
    retryDelay: Duration.zero,
  );
}

UploadMetadata meta() => const UploadMetadata(
  lectureId: lectureId,
  courseId: courseId,
  title: 'Lecture 5.pdf',
  orderIndex: 4,
  outputLanguage: 'en',
);

class RecordingSink implements ProcessedLectureSink {
  final events = <String>[];
  WorkerLectureInfo? info;
  Note? note;
  List<Map<String, Object?>>? flashcards;
  List<QuizQuestion>? quiz;
  WorkerException? failure;

  @override
  Future<void> lectureQueued(String lectureId, String jobId) async =>
      events.add('queued $jobId');

  @override
  Future<void> lectureProgress(String lectureId, WorkerJob job) async =>
      events.add('progress ${job.stage.name}');

  @override
  Future<void> lectureReady({
    required WorkerLectureInfo lecture,
    required Note note,
    required List<Map<String, Object?>> flashcards,
    required List<QuizQuestion> quiz,
  }) async {
    events.add('ready');
    info = lecture;
    this.note = note;
    this.flashcards = flashcards;
    this.quiz = quiz;
  }

  @override
  Future<void> lectureFailed(String lectureId, WorkerException error) async {
    events.add('failed ${error.code}');
    failure = error;
  }

  @override
  Future<void> lectureDuplicate(String lectureId, String duplicateOf) async =>
      events.add('duplicate of $duplicateOf');
}

void main() {
  late Directory tmp;
  late File pdf;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('worker_client_test');
    pdf = File('${tmp.path}/lecture.pdf')..writeAsBytesSync([37, 80, 68, 70]);
  });
  tearDown(() => tmp.delete(recursive: true));

  group('WorkerClient', () {
    test('upload sends multipart file, metadata and bearer token', () async {
      final worker = happyWorker();
      final result = await clientFor(worker).uploadLecture(
        filePath: pdf.path,
        fileName: 'lecture.pdf',
        metadata: meta(),
      );
      expect(result.jobId, jobId);
      final request = worker.requests.single;
      expect(request.uri.toString(), 'http://worker.test/v1/lectures');
      expect(request.headers['Authorization'], 'Bearer tok');
      final form = request.data as FormData;
      expect(form.files.single.value.filename, 'lecture.pdf');
      expect(form.files.single.value.contentType.toString(), 'application/pdf');
      final metadata =
          jsonDecode(form.fields.single.value) as Map<String, Object?>;
      expect(metadata['lecture_id'], lectureId);
      expect(metadata['order_index'], 4);
      expect(metadata['source_language'], 'auto');
      expect(
        metadata.containsKey('compare_lecture_ids'),
        isFalse,
        reason: 'omitted when there is nothing to compare (#140)',
      );
    });

    test('compare_lecture_ids are sent, at most 200 (#140)', () {
      final ids = [for (var i = 0; i < 250; i++) 'l$i'];
      final json = UploadMetadata(
        lectureId: lectureId,
        courseId: 'c1',
        title: 't',
        orderIndex: 0,
        outputLanguage: 'en',
        compareLectureIds: ids,
      ).toJson();
      expect(json['compare_lecture_ids'], ids.take(200).toList());
    });

    test('a duplicate job is finished and names the original (#140)', () {
      final parsed = WorkerJob.fromJson({
        ...job('duplicate'),
        'duplicate_of': 'l-original',
      });
      expect(parsed.status, WorkerJobStatus.duplicate);
      expect(parsed.duplicateOf, 'l-original');
      expect(parsed.isFinished, isTrue);
    });

    test('unsupported files are rejected before uploading', () async {
      final worker = happyWorker();
      await expectLater(
        clientFor(worker).uploadLecture(
          filePath: pdf.path,
          fileName: 'notes.docx',
          metadata: meta(),
        ),
        throwsA(
          isA<WorkerException>().having(
            (e) => e.code,
            'code',
            'unsupported_file_type',
          ),
        ),
      );
      expect(worker.requests, isEmpty);
    });

    test('signed out: no request, unauthorized', () async {
      final worker = happyWorker();
      await expectLater(
        clientFor(worker, token: null).getJob(jobId),
        throwsA(
          isA<WorkerException>().having((e) => e.code, 'code', 'unauthorized'),
        ),
      );
      expect(worker.requests, isEmpty);
    });

    test(
      'contract errors become WorkerException with code and status',
      () async {
        final worker = FakeWorker(
          (o, _) => error(409, 'not_ready', 'Still processing.'),
        );
        await expectLater(
          clientFor(worker).getNotes(lectureId),
          throwsA(
            isA<WorkerException>()
                .having((e) => e.code, 'code', 'not_ready')
                .having((e) => e.statusCode, 'status', 409)
                .having((e) => e.message, 'message', 'Still processing.'),
          ),
        );
        expect(worker.requests, hasLength(1)); // 4xx is not retried
      },
    );

    test('GETs retry 5xx and network errors, then give up', () async {
      var calls = 0;
      final flaky = FakeWorker((o, _) {
        calls++;
        if (calls == 1) {
          throw DioException.connectionError(
            requestOptions: o,
            reason: 'refused',
          );
        }
        if (calls == 2) return error(503, 'internal_error');
        return json(job('processing', stage: 'generating_notes'));
      });
      final job1 = await clientFor(flaky).getJob(jobId);
      expect(job1.stage, WorkerJobStage.generatingNotes);
      expect(calls, 3);

      final down = FakeWorker(
        (o, _) =>
            throw DioException.connectionError(requestOptions: o, reason: 'x'),
      );
      await expectLater(
        clientFor(down).getJob(jobId),
        throwsA(
          isA<WorkerException>()
              .having((e) => e.code, 'code', 'network_error')
              .having((e) => e.isRetryable, 'retryable', isTrue),
        ),
      );
      expect(down.requests, hasLength(3));
    });

    test('uploads are not retried', () async {
      final worker = FakeWorker((o, _) => error(500, 'internal_error'));
      await expectLater(
        clientFor(worker).uploadLecture(
          filePath: pdf.path,
          fileName: 'lecture.pdf',
          metadata: meta(),
        ),
        throwsA(isA<WorkerException>()),
      );
      expect(worker.requests, hasLength(1));
    });

    test('results are parsed into app models', () async {
      final client = clientFor(happyWorker());
      final (:lecture, :note) = await client.getNotes(lectureId);
      expect(lecture.suggestedTitle, 'Heaps and Priority Queues');
      expect(lecture.estimatedMinutes, 68);
      expect(lecture.durationSec, isNull);
      expect(note.verified, isTrue);
      expect(note.content.summary!.citations.single.slide, 2);

      final quiz = await client.getQuiz(lectureId);
      expect(quiz.single.options, hasLength(4));
      expect(quiz.single.bloomLevel, BloomLevel.apply);

      final cards = await client.getFlashcards(lectureId);
      expect(cards.single['front'], 'Q?');
    });

    test('slides: bytes, or null when missing', () async {
      final client = clientFor(happyWorker());
      expect(await client.getSlide(lectureId, 1), [0x89, 0x50, 0x4E, 0x47]);
      expect(await client.getSlide(lectureId, 99), isNull);
    });

    test('mime types follow the contract', () {
      expect(workerMimeTypeFor('Lecture 1.PDF'), 'application/pdf');
      expect(workerMimeTypeFor('rec.m4a'), 'audio/mp4');
      expect(workerMimeTypeFor('README'), isNull);
      expect(workerMimeTypeFor('a.docx'), isNull);
    });

    test('failed job carries the contract error', () {
      final failed = WorkerJob.fromJson(
        job(
          'failed',
          stage: 'generating_notes',
          error: {'code': 'generation_failed', 'message': 'quota'},
        ),
      );
      expect(failed.isFinished, isTrue);
      expect(failed.error!.code, 'generation_failed');
    });
  });

  group('quota_exceeded (#154, contract v5)', () {
    test('a failed job carries retry_at', () {
      final failed = WorkerJob.fromJson(
        job(
          'failed',
          stage: 'generating_notes',
          error: {
            'code': 'quota_exceeded',
            'message': 'The AI daily limit is used up.',
            'retry_at': '2026-12-06T08:00:00Z',
          },
        ),
      );
      expect(failed.error!.code, 'quota_exceeded');
      expect(failed.error!.retryAt, DateTime.utc(2026, 12, 6, 8));
    });

    test('retry_at is absent or unreadable: null', () {
      for (final retryAt in [null, 'soon', 42]) {
        final failed = WorkerJob.fromJson(
          job(
            'failed',
            error: {
              'code': 'quota_exceeded',
              'message': 'm',
              'retry_at': retryAt,
            },
          ),
        );
        expect(failed.error!.retryAt, isNull);
      }
    });

    test('an HTTP quota_exceeded is not retried and keeps retry_at', () async {
      final worker = FakeWorker(
        (o, _) => json({
          'error': {
            'code': 'quota_exceeded',
            'message': 'limit',
            'retry_at': '2026-12-06T08:00:00Z',
          },
        }, 503),
      );
      await expectLater(
        clientFor(worker).getJob(jobId),
        throwsA(
          isA<WorkerException>()
              .having((e) => e.code, 'code', 'quota_exceeded')
              .having(
                (e) => e.retryAt,
                'retryAt',
                DateTime.utc(2026, 12, 6, 8),
              ),
        ),
      );
      expect(worker.requests, hasLength(1));
    });
  });

  group('WorkerClient.chat', () {
    final answerJson = {
      'answer': 'Breaking one condition prevents deadlock [1].',
      'citations': [
        {
          'lecture_id': lectureId,
          'slide': null,
          'start_sec': 31.2,
          'end_sec': 74.0,
          'quote': 'If you break any one of these four conditions',
        },
      ],
      'grounded': true,
      'model': 'gemini-3.7-flash',
    };

    test('posts the conversation and parses the answer', () async {
      late Map<String, Object?> sent;
      final worker = FakeWorker((options, body) {
        sent = options.data as Map<String, Object?>;
        return json(answerJson);
      });
      final answer = await clientFor(worker).chat(
        courseId,
        messages: const [
          ChatTurn(ChatRole.user, 'What are the four conditions?'),
          ChatTurn(ChatRole.assistant, 'Mutual exclusion, hold and wait…'),
          ChatTurn(ChatRole.user, 'How does prevention use them?'),
        ],
        lectureIds: const [lectureId],
        outputLanguage: 'ro',
      );
      final request = worker.requests.single;
      expect(request.method, 'POST');
      expect(
        request.uri.toString(),
        'http://worker.test/v1/courses/$courseId/chat',
      );
      expect(request.headers['Authorization'], 'Bearer tok');
      expect(sent['lecture_ids'], [lectureId]);
      expect(sent['output_language'], 'ro');
      expect((sent['messages']! as List).last, {
        'role': 'user',
        'content': 'How does prevention use them?',
      });
      expect(answer.grounded, isTrue);
      expect(answer.answer, contains('[1]'));
      expect(answer.citations.single.startSec, 31.2);
      expect(answer.citations.single.lectureId, lectureId);
    });

    test('sends at most 12 turns, starting with a user turn, each cut to 4000 characters', () async {
      late Map<String, Object?> sent;
      final worker = FakeWorker((options, body) {
        sent = options.data as Map<String, Object?>;
        return json({
          'answer': 'Not covered.',
          'citations': <Object?>[],
          'grounded': false,
          'model': 'm',
        });
      });
      final history = [
        for (var i = 0; i < 20; i++)
          i.isEven
              ? ChatTurn(ChatRole.user, 'question $i')
              : ChatTurn(ChatRole.assistant, 'x' * 5000),
        const ChatTurn(ChatRole.assistant, '   '), // empty turns are skipped
        const ChatTurn(ChatRole.user, 'last question'),
      ];
      final answer = await clientFor(worker).chat(courseId, messages: history);
      final messages = (sent['messages']! as List).cast<Map<String, Object?>>();
      expect(messages.length, lessThanOrEqualTo(12));
      expect(messages.first['role'], 'user'); // never starts mid-exchange
      expect(messages.last['content'], 'last question');
      expect(
        messages.every((m) => (m['content']! as String).length <= 4000),
        isTrue,
      );
      expect(sent['lecture_ids'], isNull);
      expect(answer.grounded, isFalse);
      expect(answer.citations, isEmpty);
    });

    test(
      'a conversation not ending with a user question is not sent',
      () async {
        final worker = FakeWorker((options, body) => json(answerJson));
        for (final messages in [
          const <ChatTurn>[],
          const [
            ChatTurn(ChatRole.user, 'q'),
            ChatTurn(ChatRole.assistant, 'a'),
          ],
          const [ChatTurn(ChatRole.user, '  ')],
        ]) {
          await expectLater(
            clientFor(worker).chat(courseId, messages: messages),
            throwsA(
              isA<WorkerException>().having(
                (e) => e.code,
                'code',
                'invalid_request',
              ),
            ),
          );
        }
        expect(worker.requests, isEmpty);
      },
    );

    test('contract errors are passed through and never retried', () async {
      for (final (status, code) in [
        (404, 'not_found'),
        (409, 'not_ready'),
        (502, 'generation_failed'),
      ]) {
        final worker = FakeWorker((options, body) => error(status, code));
        await expectLater(
          clientFor(worker)
              .chat(courseId, messages: const [ChatTurn(ChatRole.user, 'q')]),
          throwsA(
            isA<WorkerException>()
                .having((e) => e.code, 'code', code)
                .having((e) => e.statusCode, 'status', status),
          ),
        );
        expect(worker.requests, hasLength(1));
      }
    });

    test('malformed answers become invalid_response', () async {
      final worker = FakeWorker(
        (options, body) => json({'answer': 'x', 'grounded': 'yes'}),
      );
      await expectLater(
        clientFor(worker)
            .chat(courseId, messages: const [ChatTurn(ChatRole.user, 'q')]),
        throwsA(
          isA<WorkerException>().having(
            (e) => e.code,
            'code',
            'invalid_response',
          ),
        ),
      );
    });

    test('signed out: unauthorized without a request', () async {
      final worker = FakeWorker((options, body) => json(answerJson));
      await expectLater(
        clientFor(
          worker,
          token: null,
        ).chat(courseId, messages: const [ChatTurn(ChatRole.user, 'q')]),
        throwsA(
          isA<WorkerException>().having((e) => e.code, 'code', 'unauthorized'),
        ),
      );
      expect(worker.requests, isEmpty);
    });
  });

  group('LectureProcessor', () {
    test('upload, poll until ready, deliver results', () async {
      final worker = happyWorker(
        jobStates: [
          job('queued', stage: 'queued'),
          job('processing', stage: 'generating_notes'),
          job('ready'),
        ],
      );
      final sink = RecordingSink();
      final ok = await LectureProcessor(
        client: clientFor(worker),
        sink: sink,
        pollInterval: Duration.zero,
      ).process(filePath: pdf.path, fileName: 'lecture.pdf', metadata: meta());

      expect(ok, isTrue);
      expect(sink.events, [
        'queued $jobId',
        'progress queued',
        'progress generatingNotes',
        'ready',
      ]);
      expect(sink.info!.slideCount, 34);
      expect(sink.quiz, hasLength(1));
      expect(sink.flashcards, hasLength(1));
    });

    test('a duplicate job ends in lectureDuplicate, without fetching results (#140)', () async {
      final worker = happyWorker(
        jobStates: [
          job('processing', stage: 'extracting'),
          {...job('duplicate'), 'duplicate_of': 'l-original'},
        ],
      );
      final sink = RecordingSink();
      final ok = await LectureProcessor(
        client: clientFor(worker),
        sink: sink,
        pollInterval: Duration.zero,
      ).process(filePath: pdf.path, fileName: 'lecture.pdf', metadata: meta());

      expect(ok, isTrue);
      expect(sink.events.last, 'duplicate of l-original');
      expect(sink.events, isNot(contains('ready')));
      expect(
        worker.requests.where((r) => r.uri.path.endsWith('/notes')),
        isEmpty,
      );
    });

    test(
      'a duplicate without duplicate_of is an unreadable response',
      () async {
        final worker = happyWorker(jobStates: [job('duplicate')]);
        final sink = RecordingSink();
        final ok =
            await LectureProcessor(
              client: clientFor(worker),
              sink: sink,
              pollInterval: Duration.zero,
            ).process(
              filePath: pdf.path,
              fileName: 'lecture.pdf',
              metadata: meta(),
            );
        expect(ok, isFalse);
        expect(sink.events.last, 'failed invalid_response');
      },
    );

    test('a failed job ends in lectureFailed with its code', () async {
      final worker = happyWorker(
        jobStates: [
          job(
            'failed',
            stage: 'extracting',
            error: {'code': 'extraction_failed', 'message': 'corrupt'},
          ),
        ],
      );
      final sink = RecordingSink();
      final ok = await LectureProcessor(
        client: clientFor(worker),
        sink: sink,
        pollInterval: Duration.zero,
      ).process(filePath: pdf.path, fileName: 'lecture.pdf', metadata: meta());
      expect(ok, isFalse);
      expect(sink.events.last, 'failed extraction_failed');
    });

    test('upload rejected by the worker never throws', () async {
      final sink = RecordingSink();
      final ok = await LectureProcessor(
        client: clientFor(
          FakeWorker((o, _) => error(413, 'file_too_large', 'Too big.')),
        ),
        sink: sink,
      ).process(filePath: pdf.path, fileName: 'lecture.pdf', metadata: meta());
      expect(ok, isFalse);
      expect(sink.failure!.code, 'file_too_large');
    });

    test('missing file and malformed results never throw', () async {
      final sink = RecordingSink();
      final processor = LectureProcessor(
        client: clientFor(happyWorker()),
        sink: sink,
        pollInterval: Duration.zero,
      );
      expect(
        await processor.process(
          filePath: '${tmp.path}/gone.pdf',
          fileName: 'gone.pdf',
          metadata: meta(),
        ),
        isFalse,
      );
      expect(sink.failure!.code, 'file_not_found');

      final broken = FakeWorker((o, _) {
        if (o.path.endsWith('/notes')) return json({'lecture': 'nope'});
        return happyWorker().handler(o, '');
      });
      final sink2 = RecordingSink();
      final ok = await LectureProcessor(
        client: clientFor(broken),
        sink: sink2,
        pollInterval: Duration.zero,
      ).resume(lectureId: lectureId, jobId: jobId);
      expect(ok, isFalse);
      expect(sink2.failure!.code, 'invalid_response');
    });

    test('polling survives a temporary network error', () async {
      var polls = 0;
      final worker = FakeWorker((o, _) {
        if (o.path == '/v1/jobs/$jobId') {
          polls++;
          if (polls <= 3) {
            // 3 failed attempts = one failed getJob (initial try + 2 retries)
            throw DioException.connectionError(requestOptions: o, reason: 'x');
          }
          return json(job('ready'));
        }
        return happyWorker().handler(o, '');
      });
      final sink = RecordingSink();
      final ok = await LectureProcessor(
        client: clientFor(worker),
        sink: sink,
        pollInterval: Duration.zero,
      ).resume(lectureId: lectureId, jobId: jobId);
      expect(ok, isTrue);
      expect(sink.events.last, 'ready');
    });
  });

  group('WorkerSlideImageLoader', () {
    test('caches slides and returns null when offline', () async {
      final worker = happyWorker();
      final loader = WorkerSlideImageLoader(clientFor(worker));
      expect(await loader.load(lectureId, 1), isNotNull);
      expect(await loader.load(lectureId, 1), isNotNull);
      expect(worker.requests, hasLength(1)); // second load from the cache

      final offline = WorkerSlideImageLoader(
        clientFor(
          FakeWorker(
            (o, _) => throw DioException.connectionError(
              requestOptions: o,
              reason: 'x',
            ),
          ),
        ),
      );
      expect(await offline.load(lectureId, 1), isNull);
      final signedOut = WorkerSlideImageLoader(
        clientFor(happyWorker(), token: null),
      );
      expect(await signedOut.load(lectureId, 1), isNull);
    });
  });

  group('planAdvice (#174)', () {
    test('posts the summary and reads weights and text', () async {
      late String sent;
      final worker = FakeWorker((o, body) {
        sent = body;
        expect(o.path, endsWith('/v1/plan/advice'));
        expect(o.method, 'POST');
        expect(o.headers['Authorization'], 'Bearer tok');
        return json({
          'weights': [
            {'lecture_id': lectureId, 'factor': 1.5},
            {'lecture_id': 42, 'factor': 'x'}, // malformed: skipped
          ],
          'course_weights': <Object?>[],
          'advice_text': 'Heaps needs another round.',
        });
      });
      final advice = await clientFor(worker)
          .planAdvice({'course_id': courseId, 'goal': 'exam'});
      expect(advice.weights, {lectureId: 1.5});
      expect(advice.courseWeights, isEmpty);
      expect(advice.text, 'Heaps needs another round.');
      expect(jsonDecode(sent), {'course_id': courseId, 'goal': 'exam'});
    });

    test('reads course_weights (v10), skips malformed ones', () async {
      final worker = FakeWorker(
        (o, _) => json({
          'weights': <Object?>[],
          'course_weights': [
            {'course_id': courseId, 'factor': 1.3},
            {'course_id': 'other', 'factor': 2},
            {'course_id': 7, 'factor': 1.0}, // malformed: skipped
            {'course_id': 'x'}, // no factor: skipped
          ],
          'advice_text': 'Algorithms is in 2 days.',
        }),
      );
      final advice = await clientFor(worker).planAdvice({});
      expect(advice.courseWeights, {courseId: 1.3, 'other': 2.0});
    });

    test('an answer without course_weights (before v10) has none', () async {
      for (final courseWeights in [null, 'nope']) {
        final worker = FakeWorker(
          (o, _) => json({
            'weights': <Object?>[],
            'course_weights': ?courseWeights,
            'advice_text': 'Fine.',
          }),
        );
        final advice = await clientFor(worker).planAdvice({});
        expect(advice.courseWeights, isEmpty);
        expect(advice.text, 'Fine.');
      }
    });

    test('quota_exceeded is not retried and carries retry_at', () async {
      final worker = FakeWorker(
        (o, _) => json({
          'error': {
            'code': 'quota_exceeded',
            'message': 'used up',
            'retry_at': '2026-12-08T08:00:00Z',
          },
        }, 502),
      );
      await expectLater(
        clientFor(worker).planAdvice({}),
        throwsA(
          isA<WorkerException>()
              .having((e) => e.code, 'code', 'quota_exceeded')
              .having(
                (e) => e.retryAt,
                'retryAt',
                DateTime.utc(2026, 12, 8, 8),
              ),
        ),
      );
      final failing = FakeWorker((o, _) => error(502, 'generation_failed'));
      await expectLater(
        clientFor(failing).planAdvice({}),
        throwsA(isA<WorkerException>()),
      );
      expect(failing.requests, hasLength(1)); // not retried
    });

    test('an unexpected answer is invalid_response', () async {
      final worker = FakeWorker((o, _) => json({'weights': 'nope'}));
      await expectLater(
        clientFor(worker).planAdvice({}),
        throwsA(
          isA<WorkerException>().having(
            (e) => e.code,
            'code',
            'invalid_response',
          ),
        ),
      );
    });
  });

  group('worker address (#252)', () {
    test('a leading space or trailing slash is fine', () async {
      final worker = happyWorker();
      final dio = Dio()..httpClientAdapter = worker;
      final client = WorkerClient(
        baseUrl: '  http://worker.test/ ',
        accessToken: () => 'tok',
        dio: dio,
      );
      expect(client.configError, isNull);
      await client.getQuiz(lectureId);
      expect(
        worker.requests.single.uri.toString(),
        startsWith('http://worker.test/v1/'),
      );
    });

    test(
      'a bad address does not throw: every call is a network error',
      () async {
        for (final bad in ['not a url', 'localhost:8000', '://x', '']) {
          final worker = happyWorker();
          final client = WorkerClient(
            baseUrl: bad,
            accessToken: () => 'tok',
            dio: Dio()..httpClientAdapter = worker,
          );
          expect(client.configError, contains('not valid'), reason: bad);
          await expectLater(
            client.getQuiz(lectureId),
            throwsA(
              isA<WorkerException>().having(
                (e) => e.code,
                'code',
                'network_error',
              ),
            ),
          );
          expect(worker.requests, isEmpty, reason: bad);
        }
      },
    );
  });
}
