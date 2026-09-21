import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../../domain/credentials/credentials.dart';
import '../../domain/failure.dart';
import 'gemini_http.dart';
import 'gemini_diagnostics.dart';

abstract interface class GeminiTransport {
  Stream<Object> get messages;
  Future<void> connect(ApiCredential credential);
  void send(Map<String, Object?> message);
  Future<void> close();
}

class GeminiWebSocket implements GeminiTransport {
  GeminiWebSocket({Uri? connectionEndpoint, GeminiDiagnostics? diagnostics})
    : _endpoint = connectionEndpoint ?? endpoint,
      _diagnostics = diagnostics ?? GeminiDiagnostics();

  static final endpoint = Uri.parse(
    'wss://generativelanguage.googleapis.com/ws/'
    'google.ai.generativelanguage.v1alpha.GenerativeService.BidiGenerateContent',
  );
  final Uri _endpoint;
  final GeminiDiagnostics _diagnostics;

  final _http = HttpClient()..connectionTimeout = const Duration(seconds: 20);
  final _messages = StreamController<Object>.broadcast(sync: true);
  WebSocket? _socket;
  Socket? _upgradedSocket;
  StreamSubscription<Object?>? _subscription;
  bool _closed = false;
  Future<void>? _closing;

  @override
  Stream<Object> get messages => _messages.stream;

  @override
  Future<void> connect(ApiCredential credential) async {
    if (_closed) throw cancelledFailure;
    _diagnostics.begin(credential);
    try {
      final socket = await _upgrade(credential)
          .timeout(const Duration(seconds: 25));
      if (_closed) {
        await socket.close();
        throw cancelledFailure;
      }
      _socket = socket;
      _diagnostics.record('websocket_opened');
      socket.pingInterval = const Duration(seconds: 10);
      _subscription = socket.listen(
        (message) {
          if (_closed) return;
          if (message is String || message is List<int>) {
            _diagnostics.received(message);
            _messages.add(message);
          } else {
            _messages.addError(const FormatException('Invalid Gemini frame.'));
          }
        },
        onError: (Object error) {
          if (!_closed) {
            _diagnostics.record(
              'transport_error',
              detail: error.runtimeType.toString(),
            );
            _messages.addError(
              _diagnostics.attach(geminiTransportFailure(error)),
            );
          }
        },
        onDone: () {
          if (!_closed) {
            _messages.addError(
              _diagnostics.serverClosed(socket.closeCode, socket.closeReason),
            );
            unawaited(_messages.close());
          }
        },
      );
    } on Object catch (error, stack) {
      Error.throwWithStackTrace(
        _closed
            ? cancelledFailure
            : _diagnostics.attach(geminiTransportFailure(error)),
        stack,
      );
    }
  }

  Future<WebSocket> _upgrade(ApiCredential credential) async {
    final uri = _endpoint.replace(
      scheme: _endpoint.scheme == 'wss' ? 'https' : 'http',
    );
    final request = await _http.getUrl(uri);
    request.followRedirects = false;
    final random = Random.secure();
    final nonce = base64Encode(
      List<int>.generate(16, (_) => random.nextInt(256)),
    );
    request.headers
      ..set('x-goog-api-key', credential.storageValue)
      ..set(HttpHeaders.connectionHeader, 'Upgrade')
      ..set(HttpHeaders.upgradeHeader, 'websocket')
      ..set('Sec-WebSocket-Key', nonce)
      ..set('Sec-WebSocket-Version', '13');
    final response = await request.close();
    _diagnostics.record('http_upgrade_response', code: response.statusCode);
    if (response.statusCode != HttpStatus.switchingProtocols) {
      throw geminiFailure(code: response.statusCode);
    }
    final expected = base64Encode(
      sha1
          .convert(
            ascii.encode(
              '$nonce'
              '258EAFA5-E914-47DA-95CA-C5AB0DC85B11',
            ),
          )
          .bytes,
    );
    final connection = response.headers[HttpHeaders.connectionHeader] ?? [];
    if (response.headers.value('Sec-WebSocket-Accept') != expected ||
        response.headers.value(HttpHeaders.upgradeHeader)?.toLowerCase() !=
            'websocket' ||
        !connection
            .expand((value) => value.toLowerCase().split(','))
            .any((value) => value.trim() == 'upgrade')) {
      throw const FormatException('Invalid Gemini WebSocket upgrade.');
    }
    final socket = await response.detachSocket();
    if (_closed) {
      socket.destroy();
      throw cancelledFailure;
    }
    _upgradedSocket = socket;
    return WebSocket.fromUpgradedSocket(
      socket,
      serverSide: false,
      compression: CompressionOptions.compressionOff,
      maxPayloadLength: 4 * 1024 * 1024,
    );
  }

  @override
  void send(Map<String, Object?> message) {
    if (_closed || _socket?.readyState != WebSocket.open) {
      throw const AppFailure(
        FailureKind.network,
        'The Gemini connection is not open.',
      );
    }
    if (message.containsKey('setup')) _diagnostics.sentSetup(message);
    _socket!.add(jsonEncode(message));
  }

  @override
  Future<void> close() {
    if (!_closed) _diagnostics.record('client_close_requested');
    _closed = true;
    return _closing ??= _close();
  }

  Future<void> _close() async {
    try {
      await _socket
          ?.close(WebSocketStatus.normalClosure)
          .timeout(const Duration(seconds: 3));
    } finally {
      _upgradedSocket?.destroy();
      _upgradedSocket = null;
      _http.close(force: true);
      await _subscription?.cancel();
      if (!_messages.isClosed) unawaited(_messages.close());
      _socket = null;
      _diagnostics.forgetCredential();
    }
  }
}
