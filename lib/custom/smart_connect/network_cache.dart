import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Lightweight per-network cache that remembers the last successful strategy ID
/// for Wi-Fi, cellular, or default networks using `SharedPreferences`.
class NetworkCache {
  static const wifiKey = 'wifi';
  static const cellularKey = 'cellular';
  static const defaultKey = 'default';

  static const keyPrefix = 'custom_smart_last_strategy_';

  const NetworkCache();

  /// Detects a lightweight network bucket (`wifi`, `cellular`, or `default`)
  /// using `dart:io` [NetworkInterface.list] without external packages.
  Future<String> detectNetworkKey() async {
    if (kIsWeb) return defaultKey;
    try {
      final interfaces = await NetworkInterface.list(
        includeLoopback: false,
        includeLinkLocal: false,
      );
      var hasWifi = false;
      var hasCellular = false;
      for (final iface in interfaces) {
        if (iface.addresses.isEmpty) continue;
        final name = iface.name.toLowerCase();
        if (_isVirtualOrTunnel(name)) continue;

        if (name.startsWith('wlan') || name.startsWith('en')) {
          hasWifi = true;
        } else if (_isCellularName(name)) {
          hasCellular = true;
        }
      }
      if (hasWifi) return wifiKey;
      if (hasCellular) return cellularKey;
      return defaultKey;
    } catch (_) {
      return defaultKey;
    }
  }

  /// Reads the last successful strategy ID cached for [networkKey], or null.
  Future<String?> getLastStrategyId(String networkKey) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final value = prefs.getString('$keyPrefix$networkKey');
      return (value == null || value.isEmpty) ? null : value;
    } catch (_) {
      return null;
    }
  }

  /// Saves [strategyId] as the last successful strategy for [networkKey].
  Future<void> saveLastStrategyId(String networkKey, String strategyId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('$keyPrefix$networkKey', strategyId);
    } catch (_) {
      // Ignore persistence failures so connection flow is never interrupted.
    }
  }

  /// Persian display label for a detected network key.
  static String labelFa(String networkKey) => switch (networkKey) {
    wifiKey => 'وای‌فای',
    cellularKey => 'اینترنت همراه',
    _ => 'شبکه فعلی',
  };

  static bool _isVirtualOrTunnel(String name) =>
      name.startsWith('tun') ||
      name.startsWith('tap') ||
      name.startsWith('wg') ||
      name.startsWith('ppp') ||
      name.startsWith('lo') ||
      name.startsWith('dummy');

  static bool _isCellularName(String name) =>
      name.startsWith('rmnet') ||
      name.startsWith('ccmni') ||
      name.startsWith('pdp') ||
      name.startsWith('cell') ||
      name.contains('rmnet') ||
      name.contains('ccmni') ||
      name.contains('pdp') ||
      name.contains('cell');
}
