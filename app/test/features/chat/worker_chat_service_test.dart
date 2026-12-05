import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/models/chat.dart';
import 'package:study_app/core/worker_client/worker_client.dart';
import 'package:study_app/core/worker_client/worker_models.dart';
import 'package:study_app/core/worker_client/worker_providers.dart';
import 'package:study_app/features/chat/data/chat_providers.dart';
import 'package:study_app/features/chat/data/worker_chat_service.dart';

/// Answers every request with [reply]; remembers what was sent.
class _Worker implements HttpClientAdapter {
  _Worker(this.reply);

  final ResponseBody Function() reply;
  final sent = <({String path, Map<String, Object?> body})>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final bytes = <int>[];
    await for (final chunk
        in requestStream ?? const Stream<Uint8List>.empty()) {
      bytes.addAll(chunk);
    }
    sent.add((
      path: options.uri.path,
      body: jsonDecode(utf8.decode(bytes)) as Map<String, Object?>,
    ));
    return reply();
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object body, [int status = 200]) => ResponseBody.fromString(
  jsonEncode(body),
  status,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);

void main() {
  WorkerClient client(_Worker worker) => WorkerClient(
    baseUrl: 'http://worker.test/',
    accessToken: () => 'tok',
    dio: Dio()..httpClientAdapter = worker,
    retryDelay: Duration.zero,
  );

  const lecture = '4b6f0c2e-8a1d-4f3b-9c7e-2d5a6b8e1f00';

  test(
    'asks the worker with the lectures and language, returns its answer',
    () async {
      final worker = _Worker(
        () => _json({
          'answer': 'A heap is a complete binary tree [1].',
          'citations': [
            {
              'lecture_id': lecture,
              'slide': 6,
              'quote': 'complete binary tree',
            },
          ],
          'grounded': true,
          'model': 'gemini',
        }),
      );
      final reply = await WorkerChatService(client(worker)).ask(
        courseId: 'c1',
        messages: const [ChatTurn(ChatRole.user, 'What is a heap?')],
        lectureIds: const [lecture],
        outputLanguage: 'ro',
      );
      expect(reply.answer, contains('heap'));
      expect(reply.grounded, isTrue);
      expect(reply.citations.single.slide, 6);
      final request = worker.sent.single;
      expect(request.path, '/v1/courses/c1/chat');
      expect(request.body['lecture_ids'], [lecture]);
      expect(request.body['output_language'], 'ro');
      expect((request.body['messages']! as List).single, {
        'role': 'user',
        'content': 'What is a heap?',
      });
    },
  );

  test('quota_exceeded comes through with retry_at, without a retry', () async {
    final worker = _Worker(
      () => _json({
        'error': {
          'code': 'quota_exceeded',
          'message': 'The AI daily limit is used up.',
          'retry_at': '2026-12-06T08:00:00Z',
        },
      }, 502),
    );
    await expectLater(
      WorkerChatService(client(worker)).ask(
        courseId: 'c1',
        messages: const [ChatTurn(ChatRole.user, 'q')],
        lectureIds: const [lecture],
        outputLanguage: 'en',
      ),
      throwsA(
        isA<WorkerException>()
            .having((e) => e.code, 'code', 'quota_exceeded')
            .having((e) => e.retryAt, 'retryAt', DateTime.utc(2026, 12, 6, 8)),
      ),
    );
    expect(worker.sent, hasLength(1));
    expect(chatErrorMessage('quota_exceeded'), contains('AI limit'));
  });

  test('outside demo mode the provider uses the worker', () {
    final container = ProviderContainer(
      overrides: [
        workerClientProvider.overrideWithValue(
          client(_Worker(() => _json({}))),
        ),
      ],
    );
    addTearDown(container.dispose);
    expect(container.read(chatServiceProvider), isA<WorkerChatService>());
  });
}
