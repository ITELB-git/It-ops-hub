import 'en_strings.dart';

/// The app's interface language.
///
/// The code is written in Arabic. In English, text is translated where it is
/// shown (see [Text] in text.dart and [tr]) using the table built from
/// i18n/en.json, so stored data, comparisons and printed company forms keep
/// their Arabic values.
class I18n {
  I18n._();

  static const supported = ['ar', 'en'];
  static String _lang = 'ar';
  static String get lang => _lang;
  static bool get isEnglish => _lang == 'en';
  static set lang(String value) {
    final v = supported.contains(value) ? value : 'ar';
    if (v != _lang) _cache.clear();
    _lang = v;
  }

  static final _arabic = RegExp(r'[\u0600-\u06FF]');
  static final _arabicLetter = RegExp(r'[\u0621-\u064A]');
  static final _cache = <String, String>{};
  static List<(RegExp, String, int, int)>? _templates;

  /// Splits composed text such as "جديد • 5" into pieces to translate.
  static final _separators = RegExp(r'\s*(?:[•·|،,:\n()/]|—|–| - )\s*');

  /// [text] in the current language.
  static String t(String text) {
    if (_lang == 'ar' || text.isEmpty || !_arabic.hasMatch(text)) return text;
    final hit = _cache[text];
    if (hit != null) return hit;
    if (_cache.length > 5000) _cache.clear();
    final out = _translate(text, 0);
    // Arabic comma between translated parts.
    return _cache[text] = identical(out, text) ? out : out.replaceAll('، ', ', ');
  }

  static String _translate(String text, int depth) {
    final exact = enStrings[text];
    if (exact != null) return exact;
    final trimmed = text.trim();
    if (trimmed.isEmpty) return text;
    if (trimmed != text) {
      final e = enStrings[trimmed];
      if (e != null) return text.replaceFirst(trimmed, e);
    }
    if (depth > 3) return text;
    if (trimmed.contains('\n')) {
      return text.split('\n').map((line) => _translate(line, depth + 1)).join('\n');
    }
    for (final (re, en, groups, fixed) in _compiled()) {
      final m = re.firstMatch(trimmed);
      if (m == null) continue;
      // With little fixed text ("{0} مدير"), take the match only when the
      // values are numbers or codes, not Arabic words such as a name.
      final values = [
        for (var i = 1; i <= groups; i++) _arabic.hasMatch(m.group(i) ?? '') ? _translate(m.group(i)!, depth + 1) : m.group(i) ?? '',
      ];
      if (fixed < 8 && values.any(_arabicLetter.hasMatch)) continue;
      var out = en;
      for (var i = 0; i < groups; i++) {
        out = out.replaceAll('{$i}', values[i]);
      }
      return trimmed == text ? out : text.replaceFirst(trimmed, out);
    }
    var changed = false;
    final joined = text.splitMapJoin(
      _separators,
      onMatch: (m) => m[0]!,
      onNonMatch: (piece) {
        if (piece.isEmpty || !_arabic.hasMatch(piece)) return piece;
        final e = enStrings[piece.trim()];
        if (e == null) return piece;
        changed = true;
        return piece.replaceFirst(piece.trim(), e);
      },
    );
    return changed ? joined : text;
  }

  static List<(RegExp, String, int, int)> _compiled() {
    final list = _templates;
    if (list != null) return list;
    final built = <(RegExp, String, int, int)>[];
    final ph = RegExp(r'\{(\d+)\}');
    for (final e in enTemplates.entries) {
      final buf = StringBuffer('^');
      var last = 0, groups = 0;
      final literal = StringBuffer();
      for (final m in ph.allMatches(e.key)) {
        final lit = e.key.substring(last, m.start);
        literal.write(lit);
        buf
          ..write(RegExp.escape(lit))
          ..write('(.*?)');
        groups++;
        last = m.end;
      }
      final tail = e.key.substring(last);
      literal.write(tail);
      buf
        ..write(RegExp.escape(tail))
        ..write(r'$');
      // A template must hold some fixed text, or it would match anything.
      final fixed = literal.toString().trim();
      if (fixed.length < 2) continue;
      built.add((RegExp(buf.toString(), dotAll: true), e.value, groups, fixed.length));
    }
    // Most specific first.
    built.sort((a, b) => b.$4.compareTo(a.$4));
    return _templates = built;
  }
}

/// [text] in the interface language. Use it where Flutter shows a plain
/// String itself (labelText, hintText, tooltip...); [Text] does it already.
String tr(String text) => I18n.t(text);

/// Nullable form of [tr].
String? trn(String? text) => text == null ? null : I18n.t(text);
