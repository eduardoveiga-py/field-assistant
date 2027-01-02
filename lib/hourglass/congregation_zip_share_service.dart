import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:drift/drift.dart' as drift;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../core/app_logger.dart';
import '../database/app_database.dart';

/// Registro local de um link de compartilhamento somente-leitura ativo para um ZIP de Contas (S-27b).
class SharedZipLinkRecord {
  final String id;
  final String label;
  final String fileName;
  final String storagePath;
  final String signedUrl;
  final String sha256;
  final int sizeBytes;
  final DateTime createdAt;
  final DateTime expiresAt;
  final List<String> missingFiles;

  const SharedZipLinkRecord({
    required this.id,
    required this.label,
    required this.fileName,
    required this.storagePath,
    required this.signedUrl,
    required this.sha256,
    required this.sizeBytes,
    required this.createdAt,
    required this.expiresAt,
    this.missingFiles = const [],
  });

  bool get isExpired => DateTime.now().toUtc().isAfter(expiresAt.toUtc());

  Map<String, dynamic> toJson() => {
    'id': id,
    'label': label,
    'fileName': fileName,
    'storagePath': storagePath,
    'signedUrl': signedUrl,
    'sha256': sha256,
    'sizeBytes': sizeBytes,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'expiresAt': expiresAt.toUtc().toIso8601String(),
    'missingFiles': missingFiles,
  };

  factory SharedZipLinkRecord.fromJson(Map<String, dynamic> map) =>
      SharedZipLinkRecord(
        id: map['id']?.toString() ?? '',
        label: map['label']?.toString() ?? '',
        fileName: map['fileName']?.toString() ?? 'contas.zip',
        storagePath: map['storagePath']?.toString() ?? '',
        signedUrl: map['signedUrl']?.toString() ?? '',
        sha256: map['sha256']?.toString() ?? '',
        sizeBytes: (map['sizeBytes'] as num?)?.toInt() ?? 0,
        createdAt:
            DateTime.tryParse(map['createdAt']?.toString() ?? '')?.toUtc() ??
            DateTime.now().toUtc(),
        expiresAt:
            DateTime.tryParse(map['expiresAt']?.toString() ?? '')?.toUtc() ??
            DateTime.now().toUtc(),
        missingFiles: (map['missingFiles'] is List)
            ? (map['missingFiles'] as List).map((e) => e.toString()).toList()
            : const [],
      );
}

/// Cria e revoga links **somente leitura** (URL assinada) para ZIPs de Contas da Congregação
/// no bucket privado `shared_exports` do Supabase Storage (ADR-016).
///
/// Escopo mínimo de segurança:
/// - **Nunca automático:** exige ação explícita do usuário.
/// - **Acesso somente ao arquivo específico:** bucket `public = false`, RLS owner-only para
///   upload/listagem/remoção, e `createSignedUrl` com expiração configurável (`24h`/`7d`/`30d`).
/// - **Revogação real:** `revokeLink` apaga o objeto do Storage e remove o registro local.
/// - **Transparência de criptografia:** como o destinatário externo abre o link sem login nem
///   frase E2EE de 24 palavras, o ZIP compartilhado é armazenado sem E2EE apenas durante a
///   validade escolhida — isso é divulgado explicitamente antes da criação.
class CongregationZipShareService {
  static const String bucket = 'shared_exports';
  static const String kvKey = 'cong_shared_zip_links_v1';

  final AppDatabase db;
  final SupabaseClient? clientOverride;
  final String? ownerIdOverride;
  final Uuid _uuid = const Uuid();

  const CongregationZipShareService({
    required this.db,
    this.clientOverride,
    this.ownerIdOverride,
  });

  SupabaseClient? _resolveClient() {
    if (clientOverride != null) return clientOverride;
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }

  String? _resolveOwnerId(SupabaseClient? client) {
    final override = ownerIdOverride?.trim();
    if (override != null && override.isNotEmpty) return override;
    return client?.auth.currentUser?.id ?? client?.auth.currentSession?.user.id;
  }

  static String _sanitizeFileName(String raw) {
    final clean = raw.trim().replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    if (clean.isEmpty) return 'contas_congregacao.zip';
    return clean.toLowerCase().endsWith('.zip') ? clean : '$clean.zip';
  }

  Future<List<SharedZipLinkRecord>> listLinks() async {
    final row = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.equals(kvKey))).getSingleOrNull();
    if (row == null || row.value.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(row.value);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map(
            (m) => SharedZipLinkRecord.fromJson(Map<String, dynamic>.from(m)),
          )
          .where((r) => r.id.isNotEmpty)
          .toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    } catch (e, st) {
      AppLogger.debug('Lista de links ZIP compartilhados inválida: $e', st);
      return const [];
    }
  }

  Future<void> _saveLinks(List<SharedZipLinkRecord> links) async {
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: kvKey,
            value: jsonEncode(links.map((e) => e.toJson()).toList()),
            updatedAt: drift.Value(DateTime.now().toUtc()),
          ),
        );
  }

  Future<SharedZipLinkRecord> createReadOnlyShareLink({
    required Uint8List zipBytes,
    required String fileName,
    required String label,
    Duration expiresIn = const Duration(days: 7),
    List<String> missingFiles = const [],
  }) async {
    if (zipBytes.isEmpty) {
      throw ArgumentError('O arquivo ZIP está vazio.');
    }
    final client = _resolveClient();
    if (client == null) {
      throw StateError(
        'Conecte sua conta Supabase em Ajustes para gerar um link somente leitura.',
      );
    }
    final ownerId = _resolveOwnerId(client);
    if (ownerId == null || ownerId.isEmpty) {
      throw StateError(
        'Sessão Supabase não autenticada. Entre na sua conta para criar o link.',
      );
    }

    final exportId = _uuid.v4();
    final safeName = _sanitizeFileName(fileName);
    final storagePath = '$ownerId/$bucket/$exportId/$safeName';
    final digest = crypto.sha256.convert(zipBytes).toString();
    final clampedSeconds = expiresIn.inSeconds.clamp(3600, 60 * 60 * 24 * 30);

    await client.storage
        .from(bucket)
        .uploadBinary(
          storagePath,
          zipBytes,
          fileOptions: const FileOptions(
            contentType: 'application/zip',
            upsert: false,
          ),
        );

    final signedUrl = await client.storage
        .from(bucket)
        .createSignedUrl(storagePath, clampedSeconds);
    if (signedUrl.trim().isEmpty) {
      try {
        await client.storage.from(bucket).remove([storagePath]);
      } catch (_) {}
      throw StateError('O servidor não retornou um link assinado válido.');
    }

    final now = DateTime.now().toUtc();
    final record = SharedZipLinkRecord(
      id: exportId,
      label: label.trim().isNotEmpty ? label.trim() : safeName,
      fileName: safeName,
      storagePath: storagePath,
      signedUrl: signedUrl,
      sha256: digest,
      sizeBytes: zipBytes.length,
      createdAt: now,
      expiresAt: now.add(Duration(seconds: clampedSeconds)),
      missingFiles: List<String>.unmodifiable(missingFiles),
    );
    final existing = await listLinks();
    await _saveLinks([record, ...existing]);
    return record;
  }

  Future<void> revokeLink(String linkId) async {
    final existing = await listLinks();
    final target = existing.where((e) => e.id == linkId).firstOrNull;
    if (target == null) return;

    final client = _resolveClient();
    if (client == null) {
      throw StateError(
        'Conecte sua conta Supabase para revogar o link no servidor.',
      );
    }
    await client.storage.from(bucket).remove([target.storagePath]);
    final remaining = existing.where((e) => e.id != linkId).toList();
    await _saveLinks(remaining);
  }
}
