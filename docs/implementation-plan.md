# SmartVoiceChat implementation plan

Date: September 14, 2026
Status: Dual-provider integration; Gemini startup blocked by Google quota; iOS builds pending

## Goal

Build a Flutter application for Windows, iOS, and Android that combines
GPT-Live-1 voice conversation with GPT-6 Astra reasoning. Follow the proposed
architecture in `architecture.mmd`, `architecture.svg`, and `architecture.png`.
The September 18 extension adds Gemini 3.8 Live Extended Thinking as an alternative
standalone voice/reasoning provider.

Implementation starts only after approval. Approval does not authorize paid
API calls by automated tests, administrative installations, license acceptance,
repository publishing, store submissions, or adding an application backend.
Ask separately when one of those becomes necessary.

## Proposed v1 scope

- One native Flutter/Dart codebase, with Riverpod for application state.
- Direct, user-owned provider API credentials; no application server or shared key.
- Keyless first launch; providers without keys are disabled. Separate OpenAI and
  Gemini secure key sections in Settings support add/replace/remove.
- GPT-Live-1 over WebRTC with client-managed delegation.
- GPT-6 Astra through a separate, streaming Responses API adapter.
- Hosted web search for current/external information, with search progress and
  clickable provider citations (requested September 15, 2026).
- Model-specific reasoning options: `low`, `medium`, `high`, `xhigh`, and `max`.
- Independent Service tier selector: Standard (`default`), Fast (`fast`), and
  Ultrafast (`ultrafast`), replacing the Fast-mode switch (September 29, 2026).
- App defaults: `medium` reasoning and the Standard service tier. Legacy Fast mode
  migrates to Fast when on and Standard when off.
- Changes to reasoning options apply to subsequent requests, not requests in flight.
- Start/end conversation, mute, current transcript, connection/reasoning status,
  and understandable errors.
- Transcript and task context in memory only; no saved audio or conversation history.
- Background/lock-screen continuation of conversations that the user starts while
  the app is foregrounded. Keep both voice transport and Astra coordination alive;
  background audio alone is not sufficient.
- Android ongoing-session notification with an explicit Stop action.
- No automatic microphone start on launch, boot, or background restart.
- Provider switching requires an ended conversation and completed native cleanup.
- Gemini uses its own live audio/reasoning with separate thinking settings and
  Google Search grounding; it never delegates to Astra.

Defer accounts, cloud synchronization, custom tools/MCP, telephony, offline
inference, persistent conversation history, subscriptions, and store publishing.

## Decisions already confirmed

- The user approved implementation and subsequently confirmed the revised
  background/lock-screen lifecycle contract.
- User-local Flutter SDK installation and required project dependencies are allowed.
- On September 15, 2026, the user additionally approved installing a user-local
  JDK and Android SDK/build tools/NDK and accepting their required licenses.
  Administrative changes, IDE/emulator installation, paid API calls, publishing,
  and installing on a phone were not authorized.
- Native application identifier: `ai.usefulapps.smartvoicechat`.
- Display name: `SmartVoiceChat`; Dart package name: `smart_voice_chat`.
- On September 16, 2026, the user chose normal Android media volume rather than
  retaining call-audio routing, with the Bluetooth microphone tradeoff disclosed.
- On September 18, the user requested Gemini 3.8 Live Extended Thinking,
  separate provider keys, no first-launch credential prompt, and inactive-only
  provider switching. Google Search grounding was explicitly approved as part
  of the Gemini integration.

## Initial environment and prerequisites

- The workspace currently contains architecture documents, not an application.
- Git is available, but this directory is not a Git repository.
- Flutter, Dart, Java, and ADB were not found on PATH. This does not establish
  whether SDKs exist elsewhere on the machine.
- Visual Studio with the C++ tool component was detected. Validate the complete
  Windows toolchain after Flutter is available.
- Reuse an existing Flutter installation if the user supplies its path.
  Otherwise, install a pinned stable Flutter SDK in a user-local, non-admin
  directory under the granted permission. Use process-local PATH settings initially.
- Android development requires its own SDK/JDK setup. Discover or request those
  prerequisites rather than installing a large IDE or accepting licenses silently.
- iOS compilation and device validation require a macOS/Xcode environment.
  Generate the iOS target here, but do not represent a Windows build as iOS validation.

## Execution progress

- Installed Flutter 3.47.4 / Dart 3.13.3 in the approved user-local SDK directory.
  CI pins the verified Flutter revision in `tool\toolchain.json`.
- Created all three platform targets and the shared app, credential/settings flow,
  Live/WebRTC adapter, Responses/SSE adapter, and task/context coordinator.
- Added Android retained-engine/service hosting, iOS retained-engine/background
  audio, and Windows close/suspend integration.
- Added synthetic unit/widget/HTTP coverage, a local Windows command wrapper,
  setup documentation, and manually triggered CI definitions.
- Windows native-plugin setup encountered the symlink prerequisite. The user
  explicitly chose to leave Developer Mode disabled and continue source work.
  No system setting or privilege workaround was used.
- On September 15, 2026, Developer Mode was enabled and a Windows build was
  present. The user reported the app working on Windows. This does not establish
  mobile or complete lock-screen/interruption acceptance.
- The September 15 web-access fix enables hosted `web_search`, removes the
  backend's no-web instruction, delegates current-information requests from Live,
  and retains search progress and clickable source attribution.
- Android SDK/JDK installation and required license acceptance were approved and
  completed on September 15, 2026. The Flutter wrapper detects these user-local
  installations without permanent environment changes.
- Google's newest command-line SDK manager crashed during component installation.
  The required packages were installed using the verified Java-based command-line
  tools 19.0 instead; application SDK/NDK targets did not change.
- Android debug and optimized APKs were built on September 15, 2026. Both use the
  local development signing key; the optimized APK disables debugging and is the
  recommended phone artifact at `build\app\outputs\flutter-apk\app-release.apk`.
- APK signing, alignment, package ID, launcher, Android 7.0/API 24 minimum, and
  ARM64/ARMv7/x86-64 packaged runtimes were verified. Background-host classes and
  permissions were confirmed in the debug APK. No phone installation was performed.
- Gradle installed the additional required Android 35 platform and CMake 3.22.1
  under the authorized SDK setup. These versions are recorded with the toolchain.
- On September 16, 2026, the user reported Android working except for hardware
  volume control. Version 0.1.1+2 sets media playback at WebRTC initialization,
  matches Android audio focus and hardware volume targeting, and leaves normal
  media device routing to the OS without disabling microphone voice processing.
  The signing key and application/storage identifiers remain unchanged for updates.
- The optimized 0.1.1+2 Android APK was rebuilt and its update-compatible signature,
  version, alignment, and compiled media-volume button binding were verified.
  Physical speaker/headset and locked-screen volume behavior still needs checking
  on the user's phone; no phone was connected or installed by the assistant.
- macOS/Xcode and mobile devices are not available in this Windows environment.
- iOS binaries, Android/iOS phone behavior, full OS-store persistence,
  Bluetooth/audio behavior, and cross-platform background acceptance remain pending.
  Build and synthetic checks are not substitutes for these gates.
- No API key was requested through chat, no automated paid OpenAI request was made,
  and no repository, workflow, or application artifact was published.

## September 18 dual-provider integration

- Version 0.2.0+3 preserves the existing OpenAI secure-storage slot and migrates
  original settings without resetting Astra effort or Fast mode.
- Gemini connects to the Developer API's v1alpha Live endpoint with the model
  `gemini-3.8-live-extended-thinking`; credentials use headers, never query strings.
  Authenticated upgrades refuse redirects and validate the WebSocket accept value.
- Native microphone capture and interruptible PCM playback reuse the app's
  background host. Gemini activity honors `interactionStatus`, not utterance-only
  completion events. No Gemini event can start an Astra request.
- Search grounding preserves source URLs and Google's returned attribution HTML
  using a script-disabled native WebView. Native WebView dependency compatibility
  is addressed through a pinned upstream prerelease, not edits to package caches.
- Missing keys disable only the corresponding provider. Switching is rejected
  during connection, active use, and shutdown at both controller and UI layers.
  Failed native cleanup also blocks starting a different audio engine.
- Android service shutdown now acknowledges completion before a new provider
  starts. Media volume and the prior Bluetooth-routing choice are retained.
- Shared tests use fake credentials/audio and loopback transport, not real AI
  requests. Live Gemini model access, speaker/headset echo behavior, grounding,
  and locked-screen continuation remain physical-device acceptance tasks.
- A signature-verified user-local NuGet installation was required for Windows
  WebView builds; the wrapper exposes it only within the build process.
- Windows and Android optimized 0.2.0+3 bundles were built. The Windows window
  was launched and closed without starting a conversation; the Android package
  retains the existing application ID/signing certificate and includes the PCM
  runtime for all three supported ABIs.
- Live Google API calls, microphone/speaker quality for Gemini, and Google Search
  attribution on real sessions were not exercised with a real API key. These
  acceptance items remain distinct from code, protocol, and build verification.

## September 18 Gemini startup diagnosis

- The user reported an immediate generic Gemini connection closure on Windows.
  The previous build retained neither session logs nor the WebSocket close reason.
- The user authorized at most four setup-only connections of at most 30 seconds
  each, using the saved key inside the app without exposing it, capturing microphone
  audio, or sending user speech/history.
- Exactly one live probe was run. Google accepted the HTTP upgrade (101), then
  closed the socket with 1011 and a current-quota/plan/billing error before
  `setupComplete`. No further live requests were made after identifying the quota rejection.
- Version 0.2.1+4 reports this as a project/model quota issue rather than a generic
  network failure. Redacted startup stages, close codes, and server reasons can
  be copied from the error card. Runtime conversation content is not retained.
- The chosen model, High thinking setting, and Google Search configuration were
  not changed. Resolving Google project/model quota or billing is an external
  prerequisite; the app cannot bypass it. A complete Gemini voice session is
  still unverified pending that prerequisite.

## Implementation sequence

| Phase | Work | Exit condition |
| --- | --- | --- |
| 0. Approval and toolchain | Confirm the revised background lifecycle contract. Establish the Flutter SDK, record its version, and inspect Windows/Android prerequisites. Recheck the exact Live and Responses contracts before writing adapters. | Approval is recorded; available build targets and external blockers are explicit. |
| 1. Application foundation | Scaffold Windows, Android, and iOS targets using `ai.usefulapps.smartvoicechat`, while preserving `docs`. Add the app shell, adaptive layouts, navigation, theme, dependency composition, and core/background-host interfaces. Add dependencies through Flutter tooling and retain the application lockfile. | A runnable Windows shell exists, with all three native target projects and no API calls on startup. |
| 2. Credentials and settings | Implement separate secure provider keys, keyless first launch, add/replace/remove actions, persisted provider settings, and cost/permission messaging. | Saved keys survive relaunch; missing keys disable only their providers; failed replacement preserves the old key. Provider switching waits for completed shutdown. |
| 3. Native voice and background slice | Implement microphone permission handling, Live session creation, WebRTC audio/data channels, transcript collection, mute, graceful shutdown, and platform background hosts. Establish Android service/engine ownership and iOS background audio before UI polish. | The real voice path and native background hosts are wired end-to-end. User-authorized device sessions demonstrate foreground-to-locked/background continuation; unavailable-device acceptance remains explicitly pending. |
| 4. Astra delegation | Add streaming Responses requests and the conversation coordinator. Correlate delegation IDs with timestamped context, apply effort/tier settings, process answers, and return bounded facts to Live. | A delegated request reaches Astra with the selected options and returns to the correct live conversation without blocking audio. |
| 5. Reliability and platform integration | Handle interruptions, audio focus, Bluetooth/device changes, background/foreground transitions, notification Stop, Activity recreation, network loss, authorization/rate-limit failures, key changes, cancellation, and stale results. Configure platform permissions and secure-storage behavior. | Background execution preserves one session/coordinator rather than duplicating it. Failure and stop paths remain explicit and safe; no automatic replay of potentially billable work occurs. |
| 6. Delivery and platform acceptance | Complete automated coverage, build the available targets, prepare local development artifacts and setup instructions, and add CI definitions without publishing or triggering remote work. Track actual-device acceptance separately for each platform. | Verified behavior and remaining platform/device/signing blockers are recorded accurately. Do not mark all-platform delivery complete while a target remains unverified. |

Work in small runnable increments. Do not build the full polished interface before
the native voice path is established. A platform/toolchain blocker should not stop
independent shared-Dart work, but it must not be hidden or called complete.

## Component boundaries

Use narrow interfaces at I/O boundaries rather than a large orchestration framework:

- `CredentialStore`: read, write, and remove the user-owned key.
- `SettingsStore`: persist only nonsecret preferences.
- `VoiceSession`: Live session setup, WebRTC, audio controls, and typed events.
- `BackgroundVoiceHost`: user-initiated native audio/service activation, retained
  runtime ownership, background controls, interruptions, and resource cleanup.
- `ReasoningClient`: per-request Responses configuration, streaming, and abort.
- `ConversationCoordinator`: independent voice/reasoning state, context, task IDs,
  cancellation, and safe result delivery.

Suggested layout:

```text
lib\
  main.dart
  app\                    # Composition, providers, theme, navigation
  features\
    onboarding\
    chat\
    settings\
  domain\
    credentials\
    settings\
    conversation\
  infrastructure\
    credentials\          # OS-backed secure storage adapter
    settings\             # Nonsecret local preferences adapter
    openai\
      live\               # Session HTTP client, WebRTC, event decoding
      responses\          # Request configuration, SSE decoding, errors
  platform\
    audio\                # Background host and native audio lifecycle bridge
test\
  domain\
  infrastructure\
  features\
integration_test\
windows\
android\
ios\
docs\
```

Keep plugin and HTTP dependencies out of domain logic. Inject fake transports and
stores for automated coverage; do not ship a pretend-success implementation in
place of an unavailable real adapter.

## Important behavior contracts

### Credentials and privacy

- Check secure storage on startup, not a separate "has completed onboarding" flag.
- Validate credentials without starting paid voice/reasoning work. Distinguish
  invalid authentication from restricted-key permissions, network errors, and
  access/billing failures; a metadata check is not proof that inference is available.
- Do not enforce an unnecessarily narrow API-key prefix or length.
- Do not overwrite a valid saved key when replacement validation fails.
- Stop the old authenticated session when switching/removing credentials.
- Keep secrets out of preferences, source files, analytics, logs, crash reports,
  transcript state, and exception messages shown to the user.
- Read the credential while the app is foregrounded and retain an in-memory
  credential snapshot only for the active session. Background reasoning must not
  depend on reading a Keychain item after the phone locks. Release the active
  credential reference on session end; do not weaken at-rest accessibility merely
  to enable background reads.
- Configure platform storage and backup behavior intentionally; at-rest encryption
  does not protect a key from a compromised running device.
- Clearly disclose that conversation audio/text is processed remotely by the selected
  provider, OpenAI or Google.
  Local history being off is not a claim of zero provider retention.

### Background and lock-screen lifecycle

- A user starts a conversation in the foreground after microphone permission.
  Switching apps or locking the screen does not intentionally stop that session.
- Android: use a microphone-capable foreground service, declared service permissions,
  an ongoing notification, and a Stop action. Start it while the Activity is visible,
  before transitioning into the background. Permission/start failures are visible.
- Keep the Android Flutter engine and conversation coordinator independent of
  Activity lifetime while a session is active. Use one retained/cached engine with
  explicit ownership, not duplicate UI/background coordinators. Prove this with
  Activity recreation and notification-control coverage before relying on it.
- iOS: configure legitimate background audio through `UIBackgroundModes: audio`
  and an active `AVAudioSession` using `playAndRecord`/`voiceChat`, coordinated with
  WebRTC. Handle route changes and interruption notifications.
- Windows: continue while minimized or locked if the machine is awake. Closing
  the app ends the session. System sleep, process termination, and OS restrictions
  are not supported continuation mechanisms.
- Retain session/task state at application/runtime scope, not widget or frame-ticker
  scope. Resume UI observation of the same session when the user returns.
- Keep Android notification content generic; do not expose transcripts or credentials
  on the lock screen. Stop must end capture and cancel pending result delivery even
  when the UI is not visible.
- Release audio focus, foreground-service state, and any narrowly scoped power
  resources on every exit path. Do not start a fresh paid session automatically.
- Calls, alarms, permission revocation, network failure, force-stop, and OS process
  termination can interrupt or end a session. Report that honestly and require a
  user action for a fresh session; do not promise unstoppable background execution.
- Do not add PushKit, incoming-call infrastructure, boot receivers, artificial silent
  audio, or battery-policy bypasses simply to keep the process alive.
- Background hosting must remain active for Astra streaming and result delivery,
  not just for the microphone and speaker.

### Voice protocol

- Use the Live API's own HTTPS/WebRTC contract, not an older Realtime handshake.
- Create the data channel and event handlers before the SDP exchange.
- Wait for `session.started` before sending session commands.
- Keep media on WebRTC tracks; do not send WebSocket-style audio payloads on
  the data channel.
- Maintain timestamped input/output transcripts independently of task state.
- Mute disables microphone delivery; it is not the same as ending the billed session.
- On end, prevent further microphone delivery immediately, request graceful
  session closure, and release resources after finalization or a bounded timeout.
- A lost connection without final usage must be shown as unconfirmed finalization.

### Reasoning protocol

- Select `delegation.type: client` for the Live session.
- `session.delegation.created` supplies metadata and an ID, not task text.
  Assemble the relevant transcript/context, accounting for late or fragmented events.
- Snapshot the selected effort/tier for each request. Do not silently change an
  unsupported setting or confuse requested tier with an effective tier reported by
  the API.
- Parse streamed Responses data across arbitrary network chunk boundaries.
  Treat incomplete output and terminal failures differently from completed answers.
- Associate every task with both a delegation ID and the current session generation.
  Suppress duplicate work and reject stale results after interruption or session change.
- Request transport abort for canceled tasks and prevent further local delivery.
  Do not promise that cancellation eliminates server-side charges.
- Return concise facts with `session.commentary.append` and the original
  `delegation_id`, respecting its documented 500-token append limit.
- Do not send every token delta, internal reasoning trace, or large unbounded answer
  to the voice model. Implement an explicit bounded-result policy and surface errors.
- Never automatically replay a potentially billable request after an ambiguous failure.

## Acceptance coverage

Automated tests use fake transports and synthetic data only. Paid API usage requires
the user's explicit action; keys should be entered in the app, not supplied in chat.

| Area | Required cases |
| --- | --- |
| Onboarding | Empty storage, valid save, authentication error, restricted permissions, offline validation, storage failure, relaunch, replacement failure, and deletion. |
| Settings | Correct effort choices; `medium`/Fast-off defaults; independent effort/tier; persistence; changes affecting only future requests. |
| Stream decoding | Fragmented UTF-8/JSON/SSE frames, multiple events per chunk, terminal success, refusal/error/incomplete output, cancellation, and interrupted streams. |
| Live lifecycle | Commands gated on startup, transcript assembly, permission denial, mute/end distinction, closure timeout, and disposal. |
| Delegation | Metadata-only events, context alignment, repeated IDs, overlapping tasks, corrections, stale completions, session replacement, and bounded result delivery. |
| Privacy | No secret in preferences or logs; no persisted audio/history by default; synthetic-only fixtures. |
| Native behavior | Real microphone/speaker, echo and interruptions, device switching/Bluetooth, key persistence, and Windows minimize/lock behavior. |
| Background behavior | Android notification Stop, Activity recreation without duplicate sessions, iOS background/lock audio, Astra streaming while locked, UI reattachment, permission failures, interruption, and process termination without automatic restart. |

Use the smallest relevant test selector during each phase. At the delivery gate,
run formatting, static analysis, the automated suite, and the supported platform
builds. Real-service and hardware acceptance remain separate from mocked tests.

Windows is the first locally runnable target. Android device acceptance and iOS
macOS/device acceptance must be completed where the required environments exist;
otherwise, record them as pending with concrete prerequisites.

## Execution authorization

The revised lifecycle contract is approved: continue an explicitly started
conversation while backgrounded or locked, with native platform hosting and an
Android Stop notification, but no automatic background microphone start/restart or
guarantee of continuation after force-stop, system sleep, or OS interruption.

Proceed with the approved user-local Flutter setup and implementation. The separate
authorization boundaries at the beginning of this document still apply.

## Reference documents

Architecture-specific references are also retained in `architecture.mmd`.

```text
https://docs.flutter.dev/install/manual
https://docs.flutter.dev/platform-integration/windows/setup
https://docs.flutter.dev/platform-integration/android/setup
https://docs.flutter.dev/platform-integration/ios/setup
https://developer.android.com/develop/background-work/services/fgs/service-types
https://developer.android.com/develop/background-work/services/fgs/restrictions-bg-start
https://docs.flutter.dev/add-to-app/android/add-flutter-screen
https://api.flutter.dev/javadoc/io/flutter/embedding/android/FlutterActivity.html
https://developer.apple.com/documentation/bundleresources/information-property-list/uibackgroundmodes
https://developer.apple.com/documentation/avfaudio/avaudiosession/category-swift.struct/playandrecord
https://developer.apple.com/documentation/avfaudio/avaudiosession/mode-swift.struct/voicechat
https://developers.openai.com/api/docs/models/gpt-6-astra
https://developers.openai.com/api/docs/guides/live-delegation
https://developers.openai.com/api/reference/typescript/resources/live
https://developers.openai.com/api/docs/guides/voice-webrtc?api=live
https://developers.openai.com/api/docs/guides/tools-web-search
https://ai.google.dev/gemini-api/docs/live-api
https://ai.google.dev/gemini-api/docs/live-api/thinking
https://ai.google.dev/api/live
https://ai.google.dev/gemini-api/docs/grounding
https://help.openai.com/en/articles/5112595-best-practices-for-api-key-safety
```
