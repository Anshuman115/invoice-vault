import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import 'portal_script_runner.dart';

class OfflineWebViewPlatform extends WebViewPlatform {
  late OfflineWebViewController controller;

  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) => controller = OfflineWebViewController(params);

  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) => _OfflineNavigationDelegate(params);

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) => _OfflineWebViewWidget(params);
}

class OfflineWebViewController extends PlatformWebViewController {
  OfflineWebViewController(super.params) : super.implementation();

  final scripts = <String>[];
  final requestedUrls = <Uri>[];
  JavaScriptMode? javaScriptMode;
  JavaScriptChannelParams? _channel;
  _OfflineNavigationDelegate? _navigation;
  Map<String, Object?> _document = {};
  final _pending = <({String source, Completer<void> completion})>[];

  @override
  Future<void> setJavaScriptMode(JavaScriptMode mode) async {
    javaScriptMode = mode;
  }

  @override
  Future<void> addJavaScriptChannel(JavaScriptChannelParams params) async {
    _channel = params;
  }

  @override
  Future<void> setPlatformNavigationDelegate(
    PlatformNavigationDelegate handler,
  ) async {
    _navigation = handler as _OfflineNavigationDelegate;
  }

  @override
  Future<void> loadRequest(LoadRequestParams params) async {
    requestedUrls.add(params.uri);
    final url = params.uri.toString();
    _navigation!.onPageStarted!(url);
    _navigation!.onProgress!(100);
    _navigation!.onPageFinished!(url);
  }

  @override
  Future<void> runJavaScript(String javaScript) {
    scripts.add(javaScript);
    final completion = Completer<void>();
    _pending.add((source: javaScript, completion: completion));
    return completion.future;
  }

  Future<void> completeNextScript() async {
    final pending = _pending.removeAt(0);
    try {
      final result = await executePortalScripts(
        fixture: _document,
        steps: [
          {'action': 'run', 'script': pending.source},
          {'action': 'tick'},
        ],
      );
      final values = result['values'] as Map<String, dynamic>;
      _document = {
        'benefit': values['benefit'],
        'amount': values['amount'],
        'description': values['description'],
        'attached': (values['attachments'] as int) > 0,
      };
      for (final message in result['messages'] as List) {
        _channel!.onMessageReceived(
          JavaScriptMessage(message: jsonEncode(message)),
        );
      }
    } finally {
      pending.completion.complete();
    }
  }
}

class _OfflineNavigationDelegate extends PlatformNavigationDelegate {
  _OfflineNavigationDelegate(super.params) : super.implementation();

  NavigationRequestCallback? onNavigationRequest;
  PageEventCallback? onPageStarted;
  PageEventCallback? onPageFinished;
  ProgressCallback? onProgress;
  WebResourceErrorCallback? onWebResourceError;

  @override
  Future<void> setOnNavigationRequest(
    NavigationRequestCallback callback,
  ) async {
    onNavigationRequest = callback;
  }

  @override
  Future<void> setOnPageStarted(PageEventCallback callback) async {
    onPageStarted = callback;
  }

  @override
  Future<void> setOnPageFinished(PageEventCallback callback) async {
    onPageFinished = callback;
  }

  @override
  Future<void> setOnProgress(ProgressCallback callback) async {
    onProgress = callback;
  }

  @override
  Future<void> setOnWebResourceError(WebResourceErrorCallback callback) async {
    onWebResourceError = callback;
  }
}

class _OfflineWebViewWidget extends PlatformWebViewWidget {
  _OfflineWebViewWidget(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
