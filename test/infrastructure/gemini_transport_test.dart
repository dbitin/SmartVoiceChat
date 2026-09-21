import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_voice_chat/domain/credentials/credentials.dart';
import 'package:smart_voice_chat/domain/failure.dart';
import 'package:smart_voice_chat/infrastructure/gemini/gemini_transport.dart';

void main() {
  test(
    'Google quota close after setup is sent does not trigger retries',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final transport = GeminiWebSocket(
        connectionEndpoint: Uri.parse('ws://127.0.0.1:${server.port}/live'),
      );
      var requests = 0;
      WebSocket? peer;
      server.listen((request) async {
        requests++;
        peer = await WebSocketTransformer.upgrade(request);
        peer!.listen(
          (_) => peer!.close(
            1011,
            'You exceeded your current quota, please check your plan and billing details.',
          ),
        );
      });
      final failure = expectLater(
        transport.messages.first,
        throwsA(
          isA<AppFailure>()
              .having((error) => error.kind, 'kind', FailureKind.service)
              .having(
                (error) => error.message,
                'recovery',
                contains('Google AI Studio'),
              )
              .having((error) => error.message, 'close code', contains('1011')),
        ),
      );
      try {
        await transport.connect(ApiCredential.parse('synthetic-gemini-key'));
        transport.send({
          'setup': {'model': 'models/test'},
        });
        await failure;
        expect(requests, 1);
      } finally {
        await transport.close();
        await peer?.close();
        await server.close(force: true);
      }
    },
  );

  test(
    'server setup rejection exposes its close code and redacted reason',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final transport = GeminiWebSocket(
        connectionEndpoint: Uri.parse('ws://127.0.0.1:${server.port}/live'),
      );
      WebSocket? peer;
      server.listen((request) async {
        peer = await WebSocketTransformer.upgrade(request);
        peer!.listen(
          (_) => peer!.close(
            1007,
            'Unsupported setup field. Key synthetic-gemini-key',
          ),
        );
      });
      final failure = expectLater(
        transport.messages.first,
        throwsA(
          isA<AppFailure>()
              .having(
                (error) => error.message,
                'code',
                contains('WebSocket 1007'),
              )
              .having(
                (error) => error.message,
                'reason',
                contains('Unsupported setup field'),
              )
              .having(
                (error) => error.message,
                'redacted',
                isNot(contains('synthetic-gemini-key')),
              )
              .having(
                (error) => error.diagnostics,
                'report',
                contains('server_closed'),
              ),
        ),
      );
      try {
        await transport.connect(ApiCredential.parse('synthetic-gemini-key'));
        transport.send({
          'setup': {'model': 'models/test'},
        });
        await failure;
      } finally {
        await transport.close();
        await peer?.close();
        await server.close(force: true);
      }
    },
  );

  test('shutdown releases the upgraded socket even when a peer ignores its close frame', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final transport = GeminiWebSocket(
      connectionEndpoint: Uri.parse('ws://127.0.0.1:${server.port}/live'),
    );
    final disconnected = Completer<void>();
    Socket? peer;
    server.listen((request) async {
      final nonce = request.headers.value('Sec-WebSocket-Key')!;
      request.response
        ..statusCode = HttpStatus.switchingProtocols
        ..headers.set(HttpHeaders.connectionHeader, 'Upgrade')
        ..headers.set(HttpHeaders.upgradeHeader, 'websocket')
        ..headers.set(
          'Sec-WebSocket-Accept',
          base64Encode(
            sha1
                .convert(
                  ascii.encode(
                    '$nonce'
                    '258EAFA5-E914-47DA-95CA-C5AB0DC85B11',
                  ),
                )
                .bytes,
          ),
        );
      peer = await request.response.detachSocket();
      peer!.listen(
        (_) {},
        onDone: () {
          if (!disconnected.isCompleted) disconnected.complete();
        },
      );
    });
    try {
      await transport.connect(ApiCredential.parse('synthetic-gemini-key'));
      try {
        await transport.close();
      } on TimeoutException {
        // A missing close acknowledgment is allowed, but a live socket is not.
      }
      await disconnected.future.timeout(const Duration(seconds: 2));
    } finally {
      peer?.destroy();
      await server.close(force: true);
    }
  });

  test('WebSocket handshake authenticates only to the requested host and rejects redirects', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final endpoint = Uri.parse('ws://127.0.0.1:${server.port}/live');
    final transport = GeminiWebSocket(connectionEndpoint: endpoint);
    var requests = 0;
    server.listen((request) async {
      requests++;
      expect(request.headers.value('x-goog-api-key'), 'synthetic-gemini-key');
      expect(request.uri.query, isEmpty);
      request.response
        ..statusCode = HttpStatus.temporaryRedirect
        ..headers.set(HttpHeaders.locationHeader, '/redirected');
      await request.response.close();
    });
    try {
      await expectLater(
        transport.connect(ApiCredential.parse('synthetic-gemini-key')),
        throwsA(isA<AppFailure>()),
      );
      expect(requests, 1);
    } finally {
      await transport.close();
      await server.close(force: true);
    }
  });

  test(
    'verified upgraded sockets exchange JSON without credentials in messages',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final transport = GeminiWebSocket(
        connectionEndpoint: Uri.parse('ws://127.0.0.1:${server.port}/live'),
      );
      final received = Completer<String>();
      WebSocket? serverSocket;
      server.listen((request) async {
        serverSocket = await WebSocketTransformer.upgrade(request);
        serverSocket!.listen((message) {
          received.complete(message as String);
          serverSocket!.add('{"setupComplete":{}}');
        });
      });
      final response = transport.messages.first;
      try {
        await transport.connect(ApiCredential.parse('synthetic-gemini-key'));
        transport.send({
          'setup': {'model': 'models/test'},
        });
        expect(jsonDecode(await received.future), {
          'setup': {'model': 'models/test'},
        });
        expect(await response, '{"setupComplete":{}}');
      } finally {
        await transport.close();
        await serverSocket?.close();
        await server.close(force: true);
      }
    },
  );
}
