# SmartVoiceChat

A native Flutter application for Windows, Android, and iOS with two alternative
voice providers: GPT-Live-1 with GPT-6 Astra, or Gemini 3.8 Live Extended Thinking.

**Status:** The user reported the OpenAI version working on Windows and Android.
Version 0.2.0 adds Gemini and keyless first launch. Live Gemini audio/grounding
acceptance still requires a user-provided Gemini key and physical-device checks.
iOS builds and full background/device acceptance remain pending.
Automated development checks do not make paid OpenAI calls.
See `docs\implementation-plan.md` for the approved scope and remaining gates.

## Toolchain and setup

The toolchain is pinned in `tool\toolchain.json`: Flutter 3.47.4, Dart 3.13.3.
Application dependencies are locked in `pubspec.lock`.

For this Windows workspace, the approved SDK was installed under
`%USERPROFILE%\sdks\flutter-smartvoicechat`. The wrapper below uses that SDK,
an SDK already on PATH, or the root supplied through `FLUTTER_SDK`. It does
not permanently change PATH or enable Windows Developer Mode.

```powershell
.\scripts\flutter.ps1 pub get
.\scripts\flutter.ps1 run -d windows
```

Windows native plugins require symlink support, normally supplied by Developer
Mode, plus Visual Studio's C++ desktop workload and a Windows SDK. Developer Mode
is now enabled on this development machine. The wrapper does not change system
settings or bypass a disabled symlink prerequisite.
Google Search attribution uses a native WebView. Windows builds also need NuGet;
the wrapper detects the user-local installation at
`%USERPROFILE%\sdks\nuget-smartvoicechat`. Windows machines running the app need the
Microsoft Edge WebView2 Runtime to display Google's search suggestions.

To build and run the standalone Windows release from the project root:

```powershell
.\scripts\flutter.ps1 build windows --release
Set-Location '.\build\windows\x64\runner\Release'
.\smart_voice_chat.exe
```

After building, you can also open that folder in File Explorer and double-click
`smart_voice_chat.exe`; Flutter does not need to be running. Keep the executable
with all adjacent DLLs and the `data` folder rather than copying just the EXE.

Android requires a configured Android SDK, compatible JDK, and accepted SDK
licenses. On September 15, 2026, the user authorized installing these prerequisites
and accepting the required licenses. The local installations are:

- `%USERPROFILE%\sdks\jdk-smartvoicechat`: Eclipse Temurin JDK 17.
- `%USERPROFILE%\sdks\android-smartvoicechat`: Android command-line tools, SDK 36,
  build tools, platform tools, and the pinned NDK.

The wrapper uses these installations when `JAVA_HOME`/`ANDROID_HOME` are not
already configured, honors `ANDROID_SDK_ROOT`, and restores the caller's
environment afterward. Exact versions are recorded in `tool\toolchain.json`.
Android Studio and an emulator are not required for building an APK.

```powershell
.\scripts\flutter.ps1 build apk --debug
.\scripts\flutter.ps1 build apk --release
```

A successful debug build writes `build\app\outputs\flutter-apk\app-debug.apk`.
The optimized build writes `build\app\outputs\flutter-apk\app-release.apk`.
Both currently use this development machine's debug signing key for direct
testing, not Play Store publication. Keep that local signing key for compatible
future APK updates; do not commit it.

### Install on an Android phone

Use `build\app\outputs\flutter-apk\app-release.apk` for phone installation.
The APK supports Android 7.0/API 24 or newer, with ARM64, ARMv7, and x86-64
libraries in one package. Version 0.2.1 (build 4) retains the Android media-volume
fix and both providers, and adds actionable Gemini quota/connection diagnostics.

1. Copy the APK from the computer to the phone, for example over USB file transfer.
2. Open it using the phone's file manager and follow Android's installation
   prompts. If asked, allow installs from that file manager. Device or work-profile
   policies may restrict sideloading; do not disable Play Protect to work around them.
3. Open SmartVoiceChat, add the desired provider's key in Settings, and select that
   provider. Allow microphone and notification access when starting a conversation.
   Allow Bluetooth access if using a headset.

The key saved on Windows is not included in the APK or synchronized to the phone.
To update the installed Android version, install the new APK over it without
uninstalling; the package ID, signing key, and local credential/settings storage
are unchanged. Fully close the previous app before updating. Physical-device
volume, microphone routing, interruptions, and locked-screen behavior need to be
checked again with the updated build.

iOS requires macOS/Xcode; device distribution also requires the owner's signing
configuration.

On a configured Mac, use `flutter pub get` followed by
`flutter build ios --simulator --debug --no-codesign`. Open the Runner workspace
in Xcode to configure a development team for a physical device.

The Android application ID and iOS bundle ID are `ai.usefulapps.smartvoicechat`.
The Windows product/display name is `SmartVoiceChat`.

## First run and settings

The app opens directly to the conversation screen without asking for any key.
Providers without a saved key are disabled, and starting the selected provider
requires its key. Settings remain available even when neither provider is configured.

Open **Settings > OpenAI** or **Settings > Gemini** to add, replace, or remove that
provider's API key. Enter keys only in the app, never in source, configuration files,
command-line arguments, or chat with a coding assistant.

- Each provider has an independent encrypted slot: `openai_api_key` and
  `gemini_api_key`. Existing OpenAI keys are reused without reentry.
- Original settings migrate to the new schema, preserving Astra effort. Saved
  Fast mode maps to the Fast service tier when on and Standard when off. Existing
  provider selections are preserved; Gemini can be selected after its key is added.
- The selector is locked during connection, active conversation, and shutdown.
  End the conversation, wait for cleanup, and then switch. A cleanup failure that
  might leave native audio running requires closing the app before switching.
- Switching clears the prior transcript/task view; it does not send one provider's
  conversation history or API key to the other.
- Editing the inactive provider's key does not end the active conversation.
  Changing/removing the active provider's key first stops that conversation.

- Save checks the model metadata endpoint without starting voice or reasoning.
  A successful metadata check does not establish billing or inference access.
- A restricted key or missing model listing requires explicit acknowledgment
  before it is saved; invalid authentication is never bypassed.
- Keys are stored through `flutter_secure_storage`. Preferences never contain them.
- Failed replacement validation leaves the existing key intact. Local removal
  does not revoke the key with its provider.
- Astra effort choices are `low`, `medium`, `high`, `xhigh`, and `max`. The app
  defaults to `medium`, with the Standard service tier.
- **Service tier** is independent of reasoning effort and offers **Standard**
  (`default`), **Fast** (`fast`), and **Ultrafast** (`ultrafast`). The configured
  value is sent as `service_tier` on each direct Astra request. Fast and Ultrafast
  require confirmation of higher API pricing; availability and pricing are
  project/model dependent.
- Gemini has separate `low`, `medium`, and `high` thinking levels, defaulting to
  `medium`. Its thinking setting is fixed for the conversation; Astra service
  tiers do not apply to Gemini.
- Astra changes apply to subsequent reasoning requests. Gemini changes require an
  ended conversation. Unsupported options are errors, not silent downgrades.

## Conversation and background behavior

Start a conversation while the app is visible. Starting uses the selected
provider's API balance. Muting does not end the session or necessarily stop billing.

For OpenAI, microphone and speaker audio use WebRTC with the Live API. Live delegates tasks
to the on-device coordinator, which assembles timestamped transcript context and
calls Astra through the Responses API. Completed, concise facts return through
`session.commentary.append`; raw token deltas and reasoning traces do not.

### OpenAI web access

Astra requests enable OpenAI's hosted `web_search` tool with live external web
access. The model can search when a question needs current/external information
or the user explicitly asks to look something up; self-contained reasoning does
not require a search. The Live prompt delegates these requests instead of claiming
that the app cannot browse. No separate search API key or app backend is required.

The reasoning panel shows search progress and preserves the provider's URL
annotations as clickable inline citations and source links. Other consulted pages
are listed separately, not represented as cited evidence. Only HTTP(S) source
links can open, and only after the user clicks; the browser receives no API-key
headers. Spoken results omit citation control markers.

Search can add API charges and latency. Queries are derived from conversation
context; do not include secrets in questions intended for web lookup. Errors are
surfaced without silent tool removal or automatic request replay.

After updating, stop and rebuild/relaunch the app, then start a **new conversation**
so its startup prompt is refreshed. A hot reload alone cannot register the new
native URL-launching plugin.

```powershell
.\scripts\flutter.ps1 run -d windows
```

Hosted-tool contract:
`https://developers.openai.com/api/docs/guides/tools-web-search`

### Gemini live voice and reasoning

The alternative uses `models/gemini-3.8-live-extended-thinking` through the Gemini
Developer API's `v1alpha` Live WebSocket endpoint. This is not a Vertex AI
service-account flow. The Gemini key is sent in the `x-goog-api-key` header only
to Google's endpoint; authenticated HTTP/WebSocket upgrades do not follow redirects.

Gemini receives 16 kHz mono PCM16 microphone frames and returns 24 kHz mono PCM16
audio. `record` supplies capture; `flutter_soloud` supplies bounded, interruptible
streaming playback. The original OpenAI WebRTC path remains separate. Gemini
handles its own reasoning and never invokes Astra or sends data to OpenAI.

The app waits for `setupComplete` before sending input, handles server
interruptions by discarding queued audio, and sends `audioStreamEnd` when muted.
Ending stops capture/playback, closes the WebSocket, and then releases native
background hosting. Connection expiry/loss is explicit; there is no automatic
paid-session restart.

Gemini's `interactionStatus` controls its activity indicator. `turnComplete`
can finish a filler utterance while extended thinking continues; it does not end
the conversation or incorrectly clear the thinking indicator. Raw model thought
parts are not displayed. Gemini caption timestamps are local receipt times, not
word-aligned server audio timestamps. Reported token counts are usage snapshots,
not a final-bill guarantee.

Google Search grounding is enabled as requested. The Gemini panel displays
provider-supplied source links and Google's returned Search Suggestions HTML.
The HTML view disables JavaScript, local file/content access, and caching; source
navigation opens HTTP(S) links explicitly in the user's browser. On Windows this
requires WebView2. Search can add latency and charges.

**Audio caveat:** echo cancellation support differs between the capture paths.
Gemini requests available native echo/noise processing, but the Windows recorder
does not provide the WebRTC path's software echo canceller. Use headphones if the
assistant hears its own speaker output. Verify speaker, wired, Bluetooth,
interruption, and locked-screen behavior on each physical device.

Protocol references:
`https://ai.google.dev/gemini-api/docs/live-api`
`https://ai.google.dev/gemini-api/docs/live-api/thinking`
`https://ai.google.dev/api/live`
`https://ai.google.dev/gemini-api/docs/grounding`

### Gemini startup diagnostics

Version 0.2.1 preserves the WebSocket close code and redacted server reason when
Google rejects setup, instead of showing every closure as a generic network error.
The error card's **Copy connection details** action copies a bounded in-memory
diagnostic report. Reports omit keys, audio, transcripts, and request instructions.
Provider error text is retained only before setup completes; raw runtime close
messages are not retained because they could contain conversation data.

An authorized setup-only reproduction on September 18, 2026 received HTTP 101,
then WebSocket 1011 with Google's message: "You exceeded your current quota, please
check your plan and billing details." No `setupComplete` arrived, and no microphone
or conversation content was sent. This is a Google project/model quota rejection,
not evidence of a local playback failure. The app now identifies this condition
even when Google returns it as WebSocket 1011 rather than HTTP 429.

Check the project associated with the Gemini key in Google AI Studio: its active
model limits, usage, and billing state. Quotas are project-scoped, not unique to
each key. The app cannot enable quota, change billing, or bypass provider limits.
There is no automatic retry or silent change to the selected model/thinking/tools.
Model setup and audio acceptance still require a successful retry after the
project's quota issue is resolved.

For explicit developer troubleshooting only, `tool\gemini_startup_probe.dart` is
a single-connection Windows diagnostic entry point. It reads the saved key inside
the app, waits up to 26 seconds for setup plus a short observation period, and
closes within a further 3 seconds. It never starts microphone capture or sends a
user turn, but a setup request may incur provider charges. Run it only with the
key owner's authorization:

```powershell
.\scripts\flutter.ps1 build windows --debug --target .\tool\gemini_startup_probe.dart
.\build\windows\x64\runner\Debug\smart_voice_chat.exe --output 'C:\path\to\new-report.json'
```

The report path must not already exist. Restore the normal debug entry point
afterward with `.\scripts\flutter.ps1 build windows --debug --target .\lib\main.dart`.

Quota and billing references:
`https://ai.google.dev/gemini-api/docs/rate-limits`
`https://ai.google.dev/gemini-api/docs/billing`

### Native session hosting

An existing conversation can continue while locked or backgrounded:

| Platform | Native host |
| --- | --- |
| Android | One retained Flutter engine, a microphone/playback foreground service, scoped CPU wake locks, and an ongoing notification with Stop. No boot receiver or sticky service restart. |
| iOS | One app-owned headless-capable Flutter engine, background audio mode, and provider-specific recording/playback session setup. |
| Windows | The normal desktop runtime continues while minimized/locked if the PC is awake; close/suspend events request session shutdown. |

Android requests microphone and notification permissions before capture. Bluetooth
access supports headset routing; denying it produces a visible warning. Calls,
headset removal, permission changes, network loss, or OS process termination may
end a session. There is no automatic new session or replay after failure.

Android assistant speech uses **Media volume**, not the call-volume slider.
For OpenAI, WebRTC is initialized with media/speech playback attributes before opening the
microphone, native audio focus uses the matching media stream, and the activity
binds its hardware volume buttons to that stream. Microphone echo/noise processing
remains enabled; the app does not set or synchronize system volume levels.
Gemini uses media-classified PCM playback and normal recording audio mode, with
the same native focus and hardware-volume targeting. Provider switching waits
for the old Android foreground service to stop before another session can start.

Normal Android media routing selects the speaker or connected headphones.
Bluetooth headsets may use the phone's microphone instead of their call microphone;
the app no longer forces Bluetooth call routing. Headset removal still ends an
active conversation. Verify volume up/down while the assistant speaks, between
responses, after returning to the app, and while it runs with the screen locked.

End conversation disables local input/output delivery, cancels remaining backend
delivery, requests graceful Live closure, and releases resources. An acknowledgment
of returned facts is not proof they were spoken. Cancellation cannot erase usage
already incurred or facts already delivered to the voice model.

No audio or transcript is saved to disk by the app. Audio/text still goes to the
selected provider for processing; disabling local history is not a zero-retention promise.
OS-backed storage protects keys at rest, not on a compromised running device.
An active session holds its credential in memory so reasoning does not need to
read a locked iOS Keychain item.

## Development checks

After dependencies have been resolved:

```powershell
.\scripts\flutter.ps1 analyze --no-pub
.\scripts\flutter.ps1 test --no-pub
```

`--no-pub` uses the already resolved packages; run `pub get` first after dependency
changes. Native builds still require their platform toolchains.
Tests use synthetic credentials, fake stores/voice hosts, and intercepted HTTP
clients and a loopback WebSocket server; they do not contact AI providers or capture
the microphone.

The WebView package is pinned to `6.2.0-beta.3` because the last stable version
uses a removed Android Gradle 9 ProGuard configuration. A Windows CMake
compatibility definition is scoped only to its C++17 WinRT headers; it does not
relax application compiler checks or modify dependency caches.

The manually triggered workflow in `.github\workflows\ci.yml` uses the pinned
Flutter Git revision. Shared checks run by default; native development artifacts
are an explicit workflow input. Start CI manually from GitHub Actions; pushing
commits does not trigger this workflow.
CI builds do not substitute for real-device background/audio acceptance.

## Remaining native acceptance

Before calling v1 ready, complete these on Windows, an Android device, and an iOS
device using a user-authorized API key:

1. Build and launch the target; verify secure key persistence across process exit,
   replacement, deletion, permission denial, and storage failure.
2. Verify microphone/speaker audio, echo behavior, and a delegated Astra answer
   with each enabled effort/tier combination.
3. Lock the screen or switch apps during both speech and reasoning. Verify that
   answers return to the same session, not a second coordinator.
4. Exercise Android notification Stop and Activity recreation; exercise iOS audio
   interruption/headset removal; exercise Windows minimize/lock/close/sleep.
5. Confirm capture stops, failed/partial results are not reported as success,
   missing final usage is disclosed, and no request is replayed automatically.
6. With both keys configured, verify OpenAI -> end -> Gemini -> end -> OpenAI,
   including background service release, preserved settings, fresh transcript
   views, and separate usage. Confirm no provider change is possible during
   connection or shutdown.
7. Ask Gemini a multi-step question and a current web question. Confirm speech,
   extended-thinking status, interruption, source links, and Google attribution.

Store publishing, release signing, incoming calls, background microphone startup,
cloud sync, and an application backend remain outside this v1 implementation.

## Architecture and source layout

The diagrams are `docs\architecture.png`, `docs\architecture.svg`, and the editable
`docs\architecture.mmd`.

- `lib\domain`: credentials/settings contracts, transcript state, and coordination.
- `lib\infrastructure`: secure storage, preferences, OpenAI Live/WebRTC and
  Responses/SSE, plus Gemini WebSocket/protocol/credential adapters.
- `lib\platform\audio`: the shared native-host channel and Gemini PCM audio path.
- `lib\features`: onboarding, chat, captions, reasoning results, and settings.
- `android`, `ios`, `windows`: native host and application integration.
