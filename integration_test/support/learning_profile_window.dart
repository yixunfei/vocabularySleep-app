import 'dart:io';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'learning_page_profile_support.dart';

/// Focus the real test window; never inject a synthetic lifecycle event.
Future<void> focusProfileWindow(WidgetTester tester) async {
  if (Platform.isWindows &&
      WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
    final command =
        r'''
Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class ProfileWindowFocus {
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr window);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr window, int command);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
}
"@
$profileWindow = (Get-Process -Id PROFILE_PROCESS_ID -ErrorAction Stop).MainWindowHandle
if ($profileWindow -eq 0) { throw 'Profile process has no window' }
[ProfileWindowFocus]::ShowWindow($profileWindow, 9) | Out-Null
[ProfileWindowFocus]::SetForegroundWindow($profileWindow) | Out-Null
if ([ProfileWindowFocus]::GetForegroundWindow() -ne $profileWindow) { throw 'Profile window is not foreground' }
'''
            .replaceAll('PROFILE_PROCESS_ID', '$pid');
    final result = await Process.run('powershell', [
      '-NoProfile',
      '-NonInteractive',
      '-Command',
      command,
    ]);
    if (result.exitCode != 0) {
      throw StateError('Cannot focus profile window: ${result.stderr}');
    }
  }
  await profileUntil(
    tester,
    // A fresh integration binding can have no lifecycle event yet. The
    // actual Windows foreground check above covers that initial null state.
    () =>
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed,
  );
}
