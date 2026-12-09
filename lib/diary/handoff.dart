import 'dart:async';

import 'package:flutter/services.dart';

/// Text to and from other apps (Handoff.kt): the people questions handed
/// to a chat app, and the list that comes back, shared to Me or copied.
abstract final class Handoff {
  static const _channel = MethodChannel('me/handoff');
  static bool _listening = false;

  static final _events = StreamController<HandoffEvent>.broadcast();

  /// Something was shared to Me, or Me's window is back in focus (the
  /// moment the clipboard can be read).
  static Stream<HandoffEvent> get events {
    _listen();
    return _events.stream;
  }

  static void _listen() {
    if (_listening) return;
    _listening = true;
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'shared':
          _events.add(HandoffEvent.shared);
        case 'focus':
          _events.add(HandoffEvent.focus);
      }
      return null;
    });
  }

  /// The chat apps Me knows, by package, and what to call them.
  static const assistants = {
    'com.openai.chatgpt': 'ChatGPT',
    'com.anthropic.claude': 'Claude',
    'com.google.android.apps.bard': 'Gemini',
  };

  /// Which of [assistants] are on this phone, in their order.
  static Future<List<String>> installedAssistants() async {
    _listen();
    try {
      return [...?await _channel.invokeListMethod<String>('assistants')];
    } catch (_) {
      return const [];
    }
  }

  /// Hands [text] to [app] (a package), or to the share sheet. True if it
  /// went to that app itself.
  static Future<bool> send(String text, {String? app}) async {
    _listen();
    try {
      return await _channel.invokeMethod<bool>('send', {'text': text, 'app': app}) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Brings [app] forward as it was left. False if it isn't there.
  static Future<bool> open(String app) async {
    try {
      return await _channel.invokeMethod<bool>('open', {'app': app}) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Whether [text] looks like a list of people for Me: an assistant's
  /// reply or family's people, not the instructions themselves.
  static bool looksLikeList(String? text) {
    if (text == null || text.length < 20) return false;
    if (text.contains('# Help me fill in')) return false;
    return RegExp(r'"me"\s*:\s*"(lines|people)"').hasMatch(text);
  }

  /// Text someone shared to Me since it was last asked, once.
  static Future<String?> takeShared() async {
    _listen();
    try {
      return await _channel.invokeMethod<String>('takeShared');
    } catch (_) {
      return null;
    }
  }

  /// What's on the clipboard, if it's text.
  static Future<String?> clipboard() async {
    try {
      return (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    } catch (_) {
      return null;
    }
  }
}

enum HandoffEvent { shared, focus }
