import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../di.dart';

/// Private files (signed forms, reference signatures). On a server they live in
/// the `signed-forms` storage bucket; standalone, on this device only.
class StoredFiles {
  StoredFiles(this.ref);
  final Ref ref;
  static const bucket = 'signed-forms';

  static String mimeOf(String fileName) {
    final n = fileName.toLowerCase();
    if (n.endsWith('.pdf')) return 'application/pdf';
    if (n.endsWith('.png')) return 'image/png';
    return 'image/jpeg';
  }

  static String extOf(String mime) => mime == 'application/pdf' ? 'pdf' : (mime == 'image/png' ? 'png' : 'jpg');

  Future<void> put(String key, Uint8List bytes, String mime) async {
    final c = ref.read(supabaseProvider);
    if (c != null) {
      await c.storage.from(bucket).uploadBinary(key, bytes, fileOptions: FileOptions(contentType: mime, upsert: true));
    } else {
      ref.read(storeProvider).setMeta('file:$key', base64Encode(bytes));
    }
  }

  Future<Uint8List?> get(String key) async {
    final c = ref.read(supabaseProvider);
    if (c != null) return c.storage.from(bucket).download(key);
    final raw = ref.read(storeProvider).meta('file:$key');
    return raw == null || raw.isEmpty ? null : base64Decode(raw);
  }
}

final storedFilesProvider = Provider((ref) => StoredFiles(ref));

/// Bytes of a stored file, cached per key (for previews).
final storedFileProvider = FutureProvider.family<Uint8List?, String>((ref, key) => ref.read(storedFilesProvider).get(key));
