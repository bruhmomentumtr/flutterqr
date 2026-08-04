/// Uygulama genelinde kullanılan kalıcı ayarlar.
/// SharedPreferences'a yazılır/okunur (uygulama başlangıcında yüklenir).
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:shared_preferences/shared_preferences.dart';

class AppSettings extends ChangeNotifier {
  AppSettings._();
  static final AppSettings instance = AppSettings._();

  static const _kThemeMode = 'themeMode';
  static const _kHaptic = 'haptic';
  static const _kAutoCopy = 'autoCopy';

  ThemeMode _themeMode = ThemeMode.system;
  ThemeMode get themeMode => _themeMode;

  bool _hapticEnabled = true;
  bool get hapticEnabled => _hapticEnabled;

  bool _autoCopyReceived = true;
  bool get autoCopyReceived => _autoCopyReceived;

  bool _loaded = false;
  bool get isLoaded => _loaded;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final tm = prefs.getString(_kThemeMode);
    _themeMode = switch (tm) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    _hapticEnabled = prefs.getBool(_kHaptic) ?? true;
    _autoCopyReceived = prefs.getBool(_kAutoCopy) ?? true;
    _loaded = true;
    notifyListeners();
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    _themeMode = mode;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kThemeMode, mode.name);
  }

  Future<void> setHaptic(bool v) async {
    _hapticEnabled = v;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kHaptic, v);
  }

  Future<void> setAutoCopy(bool v) async {
    _autoCopyReceived = v;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kAutoCopy, v);
  }
}
