// Internal only — typed reads shared by the remote config providers.

/// Typed getters over a map of decoded JSON values.
///
/// Numbers and booleans are read as they are; strings are never converted.
mixin ConfigValues {
  /// The current values.
  final Map<String, Object?> values = {};

  /// Sets the values to exactly [defaults] plus [latest]. A `null` in [latest]
  /// leaves the default.
  void replaceValues(
      Map<String, Object?> defaults, Map<String, Object?> latest) {
    values
      ..clear()
      ..addAll(defaults)
      ..addAll({
        for (final e in latest.entries)
          if (e.value != null) e.key: e.value,
      });
  }

  /// Returns the value for [key] if it is a [T], otherwise `null`.
  T? getValue<T>(String key) {
    final v = values[key];
    if (v is T) return v;
    return null;
  }

  /// Returns the string for [key], or `null`.
  String? getString(String key) => getValue<String>(key);

  /// Returns the whole number for [key], or `null`.
  int? getInt(String key) {
    final v = values[key];
    if (v is int) return v;
    // 2^53: the largest range where a double still identifies one integer.
    if (v is double &&
        v.isFinite &&
        v.abs() <= 9007199254740992.0 &&
        v == v.truncateToDouble()) {
      return v.toInt();
    }
    return null;
  }

  /// Returns the boolean for [key], or `null`.
  bool? getBool(String key) => getValue<bool>(key);

  /// Returns the number for [key] as a double, or `null`.
  double? getDouble(String key) {
    final v = values[key];
    return v is num ? v.toDouble() : null;
  }
}
