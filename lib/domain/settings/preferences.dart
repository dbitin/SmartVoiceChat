import '../failure.dart';

enum VoiceProvider {
  openai('OpenAI', 'GPT-Live-1 + Astra', 'GPT-Live'),
  gemini('Gemini', 'Gemini 3.8 Live Extended Thinking', 'Gemini');

  const VoiceProvider(this.label, this.description, this.assistantLabel);
  final String label;
  final String description;
  final String assistantLabel;
}

enum GeminiThinking {
  low('Low'),
  medium('Medium'),
  high('High');

  const GeminiThinking(this.label);
  final String label;
}

enum ReasoningEffort {
  low('Low'),
  medium('Medium'),
  high('High'),
  xhigh('Extra high'),
  max('Maximum');

  const ReasoningEffort(this.label);
  final String label;
}

enum ServiceTier {
  standard('Standard', 'default'),
  fast('Fast', 'fast'),
  ultrafast('Ultrafast', 'ultrafast');

  const ServiceTier(this.label, this.apiValue);
  final String label;
  final String apiValue;
}

abstract final class Models {
  static const voice = 'gpt-live-1';
  static const reasoning = 'gpt-6-astra';
  static const efforts = ReasoningEffort.values;
  static const gemini = 'gemini-3.8-live-extended-thinking';
}

class Preferences {
  const Preferences({
    this.effort = ReasoningEffort.medium,
    this.serviceTier = ServiceTier.standard,
    this.provider = VoiceProvider.openai,
    this.geminiThinking = GeminiThinking.medium,
  });

  final ReasoningEffort effort;
  final ServiceTier serviceTier;
  final VoiceProvider provider;
  final GeminiThinking geminiThinking;

  Preferences copyWith({
    ReasoningEffort? effort,
    ServiceTier? serviceTier,
    VoiceProvider? provider,
    GeminiThinking? geminiThinking,
  }) => Preferences(
    effort: effort ?? this.effort,
    serviceTier: serviceTier ?? this.serviceTier,
    provider: provider ?? this.provider,
    geminiThinking: geminiThinking ?? this.geminiThinking,
  );

  Map<String, Object> toJson() => {
    'schemaVersion': 3,
    'effort': effort.name,
    'serviceTier': serviceTier.name,
    'provider': provider.name,
    'geminiThinking': geminiThinking.name,
  };

  factory Preferences.fromJson(Map<String, Object?> value) {
    final effort = Models.efforts
        .where((candidate) => candidate.name == value['effort'])
        .firstOrNull;
    final version = value['schemaVersion'];
    final serviceTier = version == 1 || version == 2
        ? switch (value['fastMode']) {
            true => ServiceTier.fast,
            false => ServiceTier.standard,
            _ => null,
          }
        : ServiceTier.values
              .where((tier) => tier.name == value['serviceTier'])
              .firstOrNull;
    final provider = version == 1
        ? VoiceProvider.openai
        : VoiceProvider.values
              .where((p) => p.name == value['provider'])
              .firstOrNull;
    final thinking = version == 1
        ? GeminiThinking.medium
        : GeminiThinking.values
              .where((t) => t.name == value['geminiThinking'])
              .firstOrNull;
    if ((version != 1 && version != 2 && version != 3) ||
        effort == null ||
        serviceTier == null ||
        provider == null ||
        thinking == null) {
      throw const AppFailure(
        FailureKind.storage,
        'Saved preferences are not supported. Reset preferences to continue; '
        'this will not remove your API keys.',
      );
    }
    return Preferences(
      effort: effort,
      serviceTier: serviceTier,
      provider: provider,
      geminiThinking: thinking,
    );
  }
}

abstract interface class SettingsStore {
  Future<Preferences> read();
  Future<void> write(Preferences preferences);
}
