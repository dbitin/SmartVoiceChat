import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/ui_actions.dart';
import '../../domain/conversation/contracts.dart';

class SearchSuggestions extends ConsumerStatefulWidget {
  const SearchSuggestions({super.key, required this.html});
  final String html;

  @override
  ConsumerState<SearchSuggestions> createState() => _SearchSuggestionsState();
}

class _SearchSuggestionsState extends ConsumerState<SearchSuggestions> {
  bool _failed = false;
  bool _checkingRuntime = Platform.isWindows;

  @override
  void initState() {
    super.initState();
    if (_checkingRuntime) _checkRuntime();
  }

  Future<void> _checkRuntime() async {
    try {
      final version = await WebViewEnvironment.getAvailableVersion();
      if (mounted) {
        setState(() {
          _failed = version == null;
          _checkingRuntime = false;
        });
      }
    } on Object {
      if (mounted) {
        setState(() {
          _failed = true;
          _checkingRuntime = false;
        });
      }
    }
  }

  Future<void> _open(WebUri? url) async {
    if (url == null) return;
    await uiAction(context, () async {
      final source = WebSource(
        url: Uri.parse(url.toString()),
        title: 'Google Search',
      );
      await ref.read(webSourceOpenerProvider)(source);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_checkingRuntime) {
      return const SizedBox(
        height: 48,
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_failed) {
      return const Text(
        'Google Search suggestions could not be displayed. '
        'On Windows, check that Microsoft Edge WebView2 Runtime is installed. '
        'The source links above remain available.',
      );
    }
    return SizedBox(
      height: 130,
      child: InAppWebView(
        key: ValueKey(widget.html),
        initialData: InAppWebViewInitialData(
          data:
              '<!doctype html><html><head>'
              '<meta name="viewport" content="width=device-width, initial-scale=1">'
              '<meta http-equiv="Content-Security-Policy" content="default-src \'none\'; '
              'style-src \'unsafe-inline\'; img-src https://www.gstatic.com data:; '
              'form-action \'none\'; base-uri \'none\'">'
              '</head><body>${widget.html}</body></html>',
          baseUrl: WebUri('https://www.google.com'),
        ),
        initialSettings: InAppWebViewSettings(
          javaScriptEnabled: false,
          incognito: true,
          cacheEnabled: false,
          transparentBackground: true,
          useShouldOverrideUrlLoading: true,
          mediaPlaybackRequiresUserGesture: true,
          allowFileAccess: false,
          allowContentAccess: false,
        ),
        shouldOverrideUrlLoading: (controller, navigation) async {
          final url = navigation.request.url;
          if (url?.toString() == 'about:blank') {
            return NavigationActionPolicy.ALLOW;
          }
          if (navigation.hasGesture != false) await _open(url);
          return NavigationActionPolicy.CANCEL;
        },
        onCreateWindow: (controller, action) async {
          if (action.hasGesture != false) await _open(action.request.url);
          return false;
        },
        onReceivedError: (controller, request, error) {
          if (mounted && request.isForMainFrame == true) {
            setState(() => _failed = true);
          }
        },
      ),
    );
  }
}
