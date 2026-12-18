import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// What this install is running, as request headers.
///
/// Sent on every authenticated call so support can answer "which version are
/// you on?" without asking the farmer to read it off their phone — and so a
/// bug report can be matched against the build it came from.
///
/// Read ONCE and cached. The values cannot change while the app is running:
/// a new version means a new process, and the phone does not become a
/// different handset mid-session. Asking the platform on every request would
/// be a channel call per API call for an answer that never moves.
///
/// Never throws. This decorates a request; it must not be able to stop one.
/// Anything that fails is simply left out, and the server treats a missing
/// header as "not reported" rather than overwriting what it already knows.
class DeviceHeaders {
  DeviceHeaders._();

  static Map<String, String>? _cached;

  /// The headers, or an empty map if they could not be read.
  static Future<Map<String, String>> get() async {
    final cached = _cached;
    if (cached != null) return cached;

    final headers = <String, String>{};

    try {
      final info = await PackageInfo.fromPlatform();
      if (info.version.isNotEmpty) {
        headers['X-App-Version'] = info.version;
      }
    } catch (e) {
      debugPrint('DeviceHeaders: package info failed: $e');
    }

    try {
      final plugin = DeviceInfoPlugin();

      if (Platform.isAndroid) {
        final a = await plugin.androidInfo;
        headers['X-Platform'] = 'android';
        // `release` is what a person calls the version — "14" — where
        // sdkInt is 34. The number support will be told over the phone.
        headers['X-OS-Version'] = a.version.release;
        headers['X-Device-Model'] = a.model;
        headers['X-Device-Manufacturer'] = a.manufacturer;
      } else if (Platform.isIOS) {
        final i = await plugin.iosInfo;
        headers['X-Platform'] = 'ios';
        headers['X-OS-Version'] = i.systemVersion;
        // `utsname.machine` is "iPhone16,1"; `model` is the friendlier
        // "iPhone". Sent as the machine string because it identifies the
        // exact handset, which is what a device-specific bug needs.
        headers['X-Device-Model'] = i.utsname.machine;
        headers['X-Device-Manufacturer'] = 'Apple';
      }
    } catch (e) {
      debugPrint('DeviceHeaders: device info failed: $e');
    }

    // Blank values would be sent as empty headers and the server would
    // ignore them anyway; dropped here so the request stays small.
    headers.removeWhere((_, v) => v.trim().isEmpty);

    _cached = headers;
    return headers;
  }
}
