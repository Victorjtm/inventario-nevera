import 'package:shared_preferences/shared_preferences.dart';

/// Preferencias de cocina: personas, básicos y modo «solo con lo que tengo».
class CookingSettings {
  const CookingSettings();

  static const basicosPorDefecto = [
    'agua',
    'sal',
    'aceite de oliva',
    'pimienta negra',
    'azúcar',
    'harina',
    'vinagre',
  ];

  /// Aparato de cocina del usuario: se envía a la IA para adaptar la receta.
  static const nombreOlla = 'olla programable GM modelo H (referencia H 02032)';

  static const _kUsarOlla = 'cocina_usar_olla_gm';
  static const _kComensales = 'cocina_comensales';
  static const _kBasicos = 'cocina_basicos';
  static const _kSoloTengo = 'cocina_solo_tengo';

  Future<int> comensales() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_kComensales) ?? 2;
  }

  Future<void> setComensales(int n) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kComensales, n.clamp(1, 12));
  }

  Future<List<String>> basicos() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_kBasicos) ?? List.of(basicosPorDefecto);
  }

  Future<void> setBasicos(List<String> lista) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_kBasicos, lista);
  }

  Future<bool> soloLoQueTengo() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_kSoloTengo) ?? true;
  }

  Future<void> setSoloLoQueTengo(bool v) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kSoloTengo, v);
  }

  Future<bool> usarOlla() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_kUsarOlla) ?? false;
  }

  Future<void> setUsarOlla(bool v) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kUsarOlla, v);
  }
}
