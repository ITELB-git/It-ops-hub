import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

/// Lets the person choose where to save a file (all platforms).
Future<bool> saveBytes(String fileName, Uint8List bytes, {String mime = 'application/octet-stream'}) async {
  final uri = await FilePicker.saveFile(fileName: fileName, bytes: bytes, mimeType: mime, dialogTitle: 'حفظ الملف');
  return uri != null;
}

/// Opens a file and returns its name and bytes, or null if cancelled.
Future<(String, Uint8List)?> pickBytes(List<String> extensions, {String title = 'اختر ملفاً'}) async {
  final f = await FilePicker.pickFile(
    dialogTitle: title,
    type: extensions.isEmpty ? FileType.any : FileType.custom,
    allowedExtensions: extensions.isEmpty ? null : extensions,
  );
  if (f == null) return null;
  return (f.name, await f.readAsBytes());
}

const xlsxMime = 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
