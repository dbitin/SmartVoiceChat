import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/ui_actions.dart';
import '../../domain/failure.dart';
import '../../domain/settings/preferences.dart';

class KeyEditor extends ConsumerStatefulWidget {
  const KeyEditor({
    super.key,
    this.onSaved,
    this.replacing = false,
    required this.provider,
  });
  final VoiceProvider provider;
  final VoidCallback? onSaved;
  final bool replacing;

  @override
  ConsumerState<KeyEditor> createState() => _KeyEditorState();
}

class _KeyEditorState extends ConsumerState<KeyEditor> {
  final _input = TextEditingController();
  bool _visible = false;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _input.clear();
    _input.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final input = _input.text;
    try {
      try {
        await ref
            .read(appControllerProvider.notifier)
            .saveKey(input, provider: widget.provider);
      } on CredentialAccessWarning catch (warning) {
        if (!mounted) return;
        final accepted = await confirmAction(
          context,
          title: 'Limited key verification',
          message: warning.message,
          confirm: 'Save anyway',
        );
        if (!accepted || !mounted) return;
        await ref
            .read(appControllerProvider.notifier)
            .saveKey(
              input,
              provider: widget.provider,
              allowLimitedVerification: true,
            );
      }
      if (!mounted) return;
      _input.clear();
      widget.onSaved?.call();
    } on Object catch (error) {
      if (mounted) setState(() => _error = AppFailure.from(error).message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        widget.replacing
            ? 'Replace your ${widget.provider.label} API key'
            : 'Add a ${widget.provider.label} API key',
        style: Theme.of(context).textTheme.headlineSmall,
      ),
      const SizedBox(height: 12),
      Text(
        'Your key is encrypted in this device\'s secure storage. '
        'It is sent only to ${widget.provider == VoiceProvider.openai ? 'OpenAI' : 'Google'} '
        'for authentication, not to an app server.',
      ),
      const SizedBox(height: 20),
      TextField(
        key: const Key('api-key-input'),
        controller: _input,
        enabled: !_saving,
        obscureText: !_visible,
        keyboardType: TextInputType.visiblePassword,
        autocorrect: false,
        enableSuggestions: false,
        enableIMEPersonalizedLearning: false,
        onSubmitted: (_) => _save(),
        decoration: InputDecoration(
          labelText: '${widget.provider.label} API key',
          border: const OutlineInputBorder(),
          errorText: _error,
          errorMaxLines: 5,
          suffixIcon: IconButton(
            tooltip: _visible ? 'Hide API key' : 'Show API key',
            onPressed: _saving
                ? null
                : () => setState(() => _visible = !_visible),
            icon: Icon(_visible ? Icons.visibility_off : Icons.visibility),
          ),
        ),
      ),
      const SizedBox(height: 16),
      FilledButton.icon(
        key: const Key('save-api-key'),
        onPressed: _saving ? null : _save,
        icon: _saving
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.lock_outline),
        label: Text(_saving ? 'Checking and saving...' : 'Save key securely'),
      ),
      const SizedBox(height: 12),
      Text(
        'Saving checks authentication without starting a paid conversation. '
        'Model access and billing can still fail when a conversation starts. '
        'You can replace or remove the key in Settings.',
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ],
  );
}
