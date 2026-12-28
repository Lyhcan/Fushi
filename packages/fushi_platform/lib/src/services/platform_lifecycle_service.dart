abstract class PlatformLifecycleService {
  Future<void> restartApp();
  Future<void> exitApp();
  Future<void> moveTaskToBack();
  Future<bool> moveTaskToBackUntilStopped();
  bool get supportsRestart;
}
