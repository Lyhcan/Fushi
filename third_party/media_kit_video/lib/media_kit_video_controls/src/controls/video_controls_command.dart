import 'package:flutter/foundation.dart';

/// Host-driven visibility commands for vendored mobile and desktop controls.
enum VideoControlsCommand {
  toggle,
  show,
  hide,
  keepAlive,
}

/// Monotonic command signal so repeated commands (e.g. back-to-back `toggle`)
/// always notify listeners without losing edges or replaying stale commands on
/// freshly mounted controls states.
class VideoControlsCommandSignal extends ChangeNotifier {
  VideoControlsCommand? _lastCommand;
  int _serial = 0;

  VideoControlsCommand? get lastCommand => _lastCommand;
  int get serial => _serial;

  void send(VideoControlsCommand command) {
    _lastCommand = command;
    _serial++;
    notifyListeners();
  }

  void toggle() => send(VideoControlsCommand.toggle);
  void show() => send(VideoControlsCommand.show);
  void hide() => send(VideoControlsCommand.hide);
  void keepAlive() => send(VideoControlsCommand.keepAlive);
}
