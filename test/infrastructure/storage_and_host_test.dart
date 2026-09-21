import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_voice_chat/domain/credentials/credentials.dart';
import 'package:smart_voice_chat/domain/failure.dart';
import 'package:smart_voice_chat/infrastructure/credentials/secure_credential_store.dart';
import 'package:smart_voice_chat/platform/audio/native_background_voice_host.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the credential adapter round-trips through the mocked secure-storage platform', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final first = SecureCredentialStore();
    expect(await first.read(), isNull);
    await first.write(ApiCredential.parse('test-only-key'));
    final reloaded = SecureCredentialStore();
    expect((await reloaded.read())!.storageValue, 'test-only-key');
    await reloaded.delete();
    expect(await first.read(), isNull);
  });

  test(
    'invalid stored values are errors, not fresh-install defaults',
    () async {
      FlutterSecureStorage.setMockInitialValues({'openai_api_key': ''});
      await expectLater(
        SecureCredentialStore().read(),
        throwsA(
          isA<AppFailure>().having((e) => e.kind, 'kind', FailureKind.storage),
        ),
      );
    },
  );

  test('OpenAI and Gemini use independent secure slots, preserving the original OpenAI key', () async {
    FlutterSecureStorage.setMockInitialValues({
      'openai_api_key': 'existing-openai-test-key',
    });
    final openai = SecureCredentialStore();
    final gemini = SecureCredentialStore(
      storageKey: SecureCredentialStore.geminiKey,
    );
    expect((await openai.read())!.storageValue, 'existing-openai-test-key');
    expect(await gemini.read(), isNull);
    await gemini.write(ApiCredential.parse('gemini-test-key'));
    expect((await openai.read())!.storageValue, 'existing-openai-test-key');
    expect((await gemini.read())!.storageValue, 'gemini-test-key');
    await openai.delete();
    expect(await openai.read(), isNull);
    expect((await gemini.read())!.storageValue, 'gemini-test-key');
  });

  test(
    'native lifecycle calls use the shared channel without credentials',
    () async {
      const channel = MethodChannel('smartvoicechat-test-background-host');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      final host = NativeBackgroundVoiceHost(channel: channel);
      try {
        await host.initialize();
        await host.prepare();
        await host.begin();
        await host.connected();
        await host.setMuted(true);
        await host.end();
        expect(calls.map((call) => call.method), [
          'initialize',
          'prepare',
          'begin',
          'connected',
          'setMuted',
          'end',
        ]);
        expect(calls.map((call) => call.arguments), [
          null,
          null,
          null,
          null,
          true,
          null,
        ]);
      } finally {
        await host.dispose();
        messenger.setMockMethodCallHandler(channel, null);
      }
    },
  );

  test(
    'native permission errors are surfaced without echoing native details',
    () async {
      const channel = MethodChannel('smartvoicechat-test-background-failure');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(
          code: 'notifications_required',
          message: 'Untrusted native detail: test-only-key',
        );
      });
      final host = NativeBackgroundVoiceHost(channel: channel);
      try {
        await expectLater(
          host.prepare(),
          throwsA(
            isA<AppFailure>()
                .having(
                  (e) => e.message,
                  'permission guidance',
                  contains('notifications'),
                )
                .having(
                  (e) => e.message,
                  'redacted',
                  isNot(contains('test-only-key')),
                ),
          ),
        );
      } finally {
        await host.dispose();
        messenger.setMockMethodCallHandler(channel, null);
      }
    },
  );
}
