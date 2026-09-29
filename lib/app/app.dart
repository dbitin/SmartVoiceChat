import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/failure.dart';
import '../features/chat/chat_screen.dart';
import '../features/settings/settings_panel.dart';
import 'providers.dart';
import 'ui_actions.dart';

class SmartVoiceChatApp extends StatelessWidget {
  const SmartVoiceChatApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'SmartVoiceChat',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff147d92)),
      useMaterial3: true,
    ),
    darkTheme: ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xff69d1de),
        brightness: Brightness.dark,
      ),
      useMaterial3: true,
    ),
    home: const _Home(),
  );
}

class _Home extends ConsumerWidget {
  const _Home();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final configuration = ref.watch(appControllerProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('SmartVoiceChat'),
        actions: [
          if (configuration.hasValue)
            IconButton(
              tooltip: 'Settings',
              onPressed: () => showDialog<void>(
                context: context,
                builder: (context) => Dialog(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: 580,
                      maxHeight: 760,
                    ),
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(24, 16, 8, 0),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'Settings',
                                  style: Theme.of(context).textTheme.titleLarge,
                                ),
                              ),
                              IconButton(
                                tooltip: 'Close settings',
                                onPressed: () => Navigator.pop(context),
                                icon: const Icon(Icons.close),
                              ),
                            ],
                          ),
                        ),
                        const Expanded(child: SettingsPanel()),
                      ],
                    ),
                  ),
                ),
              ),
              icon: const Icon(Icons.settings_outlined),
            ),
        ],
      ),
      body: configuration.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stack) => Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.error_outline, size: 48),
                  const SizedBox(height: 16),
                  Text(
                    AppFailure.from(error).message,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: () => ref.invalidate(appControllerProvider),
                    child: const Text('Retry initialization'),
                  ),
                  TextButton(
                    onPressed: () async {
                      final accepted = await confirmAction(
                        context,
                        title: 'Reset preferences?',
                        message:
                            'Restore Medium effort and the Standard service tier. '
                            'Your API keys will not be deleted.',
                        confirm: 'Reset preferences',
                      );
                      if (accepted && context.mounted) {
                        await uiAction(
                          context,
                          ref
                              .read(appControllerProvider.notifier)
                              .resetPreferences,
                        );
                      }
                    },
                    child: const Text('Reset nonsecret preferences'),
                  ),
                ],
              ),
            ),
          ),
        ),
        data: (value) => ChatScreen(configuration: value),
      ),
    );
  }
}
