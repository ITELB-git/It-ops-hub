import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

/// Minimal Excel (.xlsx) reader / writer: text and numbers, one table per
/// sheet, first row = headers. Enough for import / export of ITMS data
/// without a heavy dependency.
abstract final class Xlsx {
  static String _esc(String s) =>
      const HtmlEscape(HtmlEscapeMode.element).convert(s).replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '');

  static String _col(int i) {
    var n = i + 1;
    var s = '';
    while (n > 0) {
      final m = (n - 1) % 26;
      s = String.fromCharCode(65 + m) + s;
      n = (n - 1) ~/ 26;
    }
    return s;
  }

  /// Builds a workbook. Sheet names are limited to 31 characters by Excel.
  static Uint8List write(Map<String, List<List<Object?>>> sheets, {bool rtl = true}) {
    final names = sheets.keys.map((n) => n.length > 31 ? n.substring(0, 31) : n).toList();
    final a = Archive();
    void add(String path, String content) {
      final b = utf8.encode(content);
      a.add(ArchiveFile(path, b.length, b));
    }

    add(
      '[Content_Types].xml',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
          '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
          '<Default Extension="xml" ContentType="application/xml"/>'
          '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
          '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>'
          '${[for (var i = 0; i < names.length; i++) '<Override PartName="/xl/worksheets/sheet${i + 1}.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'].join()}'
          '</Types>',
    );
    add(
      '_rels/.rels',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
          '</Relationships>',
    );
    add(
      'xl/workbook.xml',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets>'
          '${[for (var i = 0; i < names.length; i++) '<sheet name="${_esc(names[i])}" sheetId="${i + 1}" r:id="rId${i + 1}"/>'].join()}'
          '</sheets></workbook>',
    );
    add(
      'xl/_rels/workbook.xml.rels',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '${[for (var i = 0; i < names.length; i++) '<Relationship Id="rId${i + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet${i + 1}.xml"/>'].join()}'
          '<Relationship Id="rId${names.length + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
          '</Relationships>',
    );
    // Style 1 = bold header with a light fill.
    add(
      'xl/styles.xml',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
          '<fonts count="2"><font><sz val="11"/><name val="Calibri"/></font><font><b/><sz val="11"/><name val="Calibri"/></font></fonts>'
          '<fills count="3"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill>'
          '<fill><patternFill patternType="solid"><fgColor rgb="FFDBEAFE"/></patternFill></fill></fills>'
          '<borders count="1"><border/></borders><cellStyleXfs count="1"><xf/></cellStyleXfs>'
          '<cellXfs count="2"><xf fontId="0" fillId="0"/><xf fontId="1" fillId="2" applyFont="1" applyFill="1"/></cellXfs>'
          '</styleSheet>',
    );
    var i = 0;
    for (final rows in sheets.values) {
      i++;
      final sb = StringBuffer(
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
        '<sheetViews><sheetView workbookViewId="0"${rtl ? ' rightToLeft="1"' : ''}><pane ySplit="1" topLeftCell="A2" state="frozen"/></sheetView></sheetViews>',
      );
      final width = rows.fold<int>(0, (m, r) => r.length > m ? r.length : m);
      if (width > 0) sb.write('<cols><col min="1" max="$width" width="22" customWidth="1"/></cols>');
      sb.write('<sheetData>');
      for (var r = 0; r < rows.length; r++) {
        sb.write('<row r="${r + 1}">');
        for (var c = 0; c < rows[r].length; c++) {
          final v = rows[r][c];
          if (v == null || '$v'.isEmpty) continue;
          final ref = '${_col(c)}${r + 1}';
          final style = r == 0 ? ' s="1"' : '';
          if (v is num) {
            sb.write('<c r="$ref"$style><v>$v</v></c>');
          } else {
            sb.write('<c r="$ref" t="inlineStr"$style><is><t xml:space="preserve">${_esc('$v')}</t></is></c>');
          }
        }
        sb.write('</row>');
      }
      sb.write('</sheetData></worksheet>');
      add('xl/worksheets/sheet$i.xml', sb.toString());
    }
    return Uint8List.fromList(ZipEncoder().encode(a));
  }

  static int _colIndex(String ref) {
    var n = 0;
    for (final ch in ref.codeUnits) {
      if (ch < 65 || ch > 90) break;
      n = n * 26 + (ch - 64);
    }
    return n - 1;
  }

  /// Reads every sheet as rows of text (sheet name -> rows).
  static Map<String, List<List<String>>> read(Uint8List bytes) {
    final a = ZipDecoder().decodeBytes(bytes);
    String? file(String p) {
      final f = a.findFile(p);
      return f == null ? null : utf8.decode(f.content as List<int>);
    }

    final shared = <String>[];
    final ss = file('xl/sharedStrings.xml');
    if (ss != null) {
      for (final si in XmlDocument.parse(ss).findAllElements('si')) {
        shared.add(si.findAllElements('t').map((t) => t.innerText).join());
      }
    }
    final rels = <String, String>{};
    final relXml = file('xl/_rels/workbook.xml.rels');
    if (relXml != null) {
      for (final r in XmlDocument.parse(relXml).findAllElements('Relationship')) {
        rels[r.getAttribute('Id')!] = r.getAttribute('Target')!;
      }
    }
    final out = <String, List<List<String>>>{};
    final wb = XmlDocument.parse(file('xl/workbook.xml')!);
    for (final s in wb.findAllElements('sheet')) {
      final rid = s.attributes.firstWhere((x) => x.name.local == 'id').value;
      var target = rels[rid] ?? '';
      target = target.startsWith('/') ? target.substring(1) : 'xl/$target';
      final xml = file(target);
      if (xml == null) continue;
      final rows = <List<String>>[];
      for (final row in XmlDocument.parse(xml).findAllElements('row')) {
        final cells = <String>[];
        for (final c in row.findElements('c')) {
          final idx = _colIndex(c.getAttribute('r') ?? '');
          final t = c.getAttribute('t');
          String v;
          if (t == 'inlineStr') {
            v = c.findAllElements('t').map((e) => e.innerText).join();
          } else {
            final raw = c.getElement('v')?.innerText ?? '';
            v = t == 's' ? (int.tryParse(raw) != null && int.parse(raw) < shared.length ? shared[int.parse(raw)] : '') : raw;
            if (t != 's' && v.endsWith('.0')) v = v.substring(0, v.length - 2);
          }
          final at = idx < 0 ? cells.length : idx;
          while (cells.length < at) {
            cells.add('');
          }
          if (at == cells.length) {
            cells.add(v.trim());
          } else {
            cells[at] = v.trim();
          }
        }
        if (cells.any((x) => x.isNotEmpty)) rows.add(cells);
      }
      out[s.getAttribute('name') ?? 'Sheet${out.length + 1}'] = rows;
    }
    return out;
  }

  /// Simple CSV (comma or semicolon, quotes) for files saved from Excel as CSV.
  static List<List<String>> readCsv(String text) {
    final sep = text.split('\n').first.contains(';') && !text.split('\n').first.contains(',') ? ';' : ',';
    final rows = <List<String>>[];
    var row = <String>[];
    final cell = StringBuffer();
    var q = false;
    for (var i = 0; i < text.length; i++) {
      final ch = text[i];
      if (q) {
        if (ch == '"' && i + 1 < text.length && text[i + 1] == '"') {
          cell.write('"');
          i++;
        } else if (ch == '"') {
          q = false;
        } else {
          cell.write(ch);
        }
      } else if (ch == '"') {
        q = true;
      } else if (ch == sep) {
        row.add(cell.toString().trim());
        cell.clear();
      } else if (ch == '\n' || ch == '\r') {
        if (ch == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
        row.add(cell.toString().trim());
        cell.clear();
        if (row.any((x) => x.isNotEmpty)) rows.add(row);
        row = <String>[];
      } else {
        cell.write(ch);
      }
    }
    row.add(cell.toString().trim());
    if (row.any((x) => x.isNotEmpty)) rows.add(row);
    if (rows.isNotEmpty && rows.first.isNotEmpty) rows.first[0] = rows.first[0].replaceFirst('\uFEFF', '');
    return rows;
  }
}
