import 'dart:io';

/// Open [url] in the user's default browser. Uses rundll32 on Windows so URLs
/// with query strings (`&`) aren't mangled by cmd. Returns false if it couldn't
/// be launched.
Future<bool> openExternalUrl(String url) async {
  try {
    if (Platform.isWindows) {
      await Process.start('rundll32', ['url.dll,FileProtocolHandler', url]);
    } else if (Platform.isMacOS) {
      await Process.start('open', [url]);
    } else {
      await Process.start('xdg-open', [url]);
    }
    return true;
  } catch (_) {
    return false;
  }
}
