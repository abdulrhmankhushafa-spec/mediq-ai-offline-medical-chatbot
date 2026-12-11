import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart' as crypto_hash;
import 'package:cryptography/cryptography.dart';
import 'package:file_picker/file_picker.dart';
import '../core/constants/security_keys.dart';
import '../data/database/mediq_database.dart';
import 'medical_knowledge_governance_service.dart';

class KnowledgeUpdateResult {
  final bool success;
  final String message;
  final String? newVersion;
  final int recordsAdded;

  const KnowledgeUpdateResult({
    required this.success,
    required this.message,
    this.newVersion,
    this.recordsAdded = 0,
  });
}

/// خدمة تحديث قاعدة المعرفة الطبية عبر حزم موقعة رقمياً (.mediqpkg)
/// تطبق متطلبات الفصل الثالث (3.6.4):
/// 1. التحقق من البصمة الرقمية (SHA-256 Checksum)
/// 2. التحقق من التوقيع الرقمي غير المتماثل (Ed25519 Signature) بالمفتاح العام المعتمد
/// 3. دمج السجلات الجديدة والفهارس والمتجهات ذرياً (Atomic SQLite Transaction) دون إعادة تدريب النموذج

/// معاينة حزمة تحديث قاعدة المعرفة قبل التثبيت (Section 8 — Knowledge Update Center)
class KnowledgePackagePreview {
  final bool validFormat;
  final bool sha256Verified;
  final bool ed25519Verified;
  final bool isDowngrade;
  final String? packageVersion;
  final String? activeVersion;
  final String? releaseDate;
  final String? releaseNotes;
  final int recordCount;
  final String message;

  const KnowledgePackagePreview({
    required this.validFormat,
    required this.sha256Verified,
    required this.ed25519Verified,
    required this.isDowngrade,
    this.packageVersion,
    this.activeVersion,
    this.releaseDate,
    this.releaseNotes,
    this.recordCount = 0,
    required this.message,
  });

  bool get safeToInstall => validFormat && sha256Verified && ed25519Verified && !isDowngrade;
}

class KnowledgeUpdateService {
  KnowledgeUpdateService._();
  static final KnowledgeUpdateService instance = KnowledgeUpdateService._();

  /// مقارنة رقمية دقيقة لإصدارات قاعدة المعرفة (مثل 2026.3 > 2026.2 و 2026.10 > 2026.9)
  static int compareVersions(String a, String b) {
    final pa = a.trim().split('.').map((s) => int.tryParse(s.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0).toList();
    final pb = b.trim().split('.').map((s) => int.tryParse(s.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0).toList();
    final len = pa.length > pb.length ? pa.length : pb.length;
    for (int i = 0; i < len; i++) {
      final va = i < pa.length ? pa[i] : 0;
      final vb = i < pb.length ? pb[i] : 0;
      if (va != vb) return va.compareTo(vb);
    }
    return 0;
  }

  /// التحقق من سلامة متجه التضمين قبل إدخاله (384 بُعداً، قيم منتهية وغير صفرية)
  static bool isValidEmbeddingBlob(Uint8List blob, {int expectedDim = 384}) {
    if (blob.lengthInBytes != expectedDim * 4) return false;
    final floats = blob.buffer.asFloat32List(blob.offsetInBytes, expectedDim);
    double normSq = 0.0;
    for (int i = 0; i < expectedDim; i++) {
      final v = floats[i];
      if (v.isNaN || v.isInfinite) return false;
      normSq += v * v;
    }
    return normSq > 1e-10;
  }

  /// معاينة والتحقق المسبق من حزمة التحديث (.mediqpkg) وعرض التغييرات قبل التثبيت الفعلي
  Future<KnowledgePackagePreview> previewPackageFromFile(
    String filePath, {
    String? activeVersionOverride,
  }) async {
    try {
      final file = File(filePath);
      if (!await file.exists()) {
        return const KnowledgePackagePreview(
          validFormat: false,
          sha256Verified: false,
          ed25519Verified: false,
          isDowngrade: false,
          message: 'ملف الحزمة غير موجود.',
        );
      }
      final pkg = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      if (pkg['format'] != 'MEDIQ_SIGNED_KB_PACKAGE_V1') {
        return const KnowledgePackagePreview(
          validFormat: false,
          sha256Verified: false,
          ed25519Verified: false,
          isDowngrade: false,
          message: 'صيغة الملف غير مدعومة.',
        );
      }
      final payloadB64 = pkg['payload_canonical_b64']?.toString() ?? '';
      final expectedSha256 = pkg['sha256']?.toString() ?? '';
      final sigHex = pkg['signature_hex']?.toString() ?? '';
      final rawPayloadBytes = base64Decode(payloadB64);

      final shaOk = crypto_hash.sha256.convert(rawPayloadBytes).toString() == expectedSha256;
      final algorithm = Ed25519();
      final publicKey = SimplePublicKey(
        _hexToBytes(SecurityKeys.ed25519PublicKeyHex),
        type: KeyPairType.ed25519,
      );
      final sigOk = await algorithm.verify(
        rawPayloadBytes,
        signature: Signature(_hexToBytes(sigHex), publicKey: publicKey),
      );
      final payload = jsonDecode(utf8.decode(rawPayloadBytes)) as Map<String, dynamic>;
      final pkgVer = payload['version']?.toString() ?? '0.0';
      final activeVer = activeVersionOverride ?? await MediqDatabase.instance.getActiveKnowledgeVersion();
      final isDowngrade = compareVersions(pkgVer, activeVer) <= 0;
      final records = (payload['records'] as List? ?? []);

      return KnowledgePackagePreview(
        validFormat: true,
        sha256Verified: shaOk,
        ed25519Verified: sigOk,
        isDowngrade: isDowngrade,
        packageVersion: pkgVer,
        activeVersion: activeVer,
        releaseDate: payload['release_date']?.toString(),
        releaseNotes: payload['notes']?.toString(),
        recordCount: records.length,
        message: (shaOk && sigOk && !isDowngrade)
            ? 'الحزمة موثّقة وجاهزة للتثبيت ($pkgVer • ${records.length} سجل).'
            : (isDowngrade
                ? 'الحزمة ($pkgVer) أقدم من أو مطابقة للإصدار الحالي ($activeVer).'
                : 'فشل التحقق الرقمي (SHA-256 / Ed25519) للحزمة.'),
      );
    } catch (e) {
      return KnowledgePackagePreview(
        validFormat: false,
        sha256Verified: false,
        ed25519Verified: false,
        isDowngrade: false,
        message: 'تعذر معاينة الحزمة: $e',
      );
    }
  }

  Future<KnowledgeUpdateResult> pickAndInstallSignedPackage() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.any,
      );
      if (result == null || result.files.single.path == null) {
        return const KnowledgeUpdateResult(
          success: false,
          message: 'تم إلغاء اختيار حزمة التحديث.',
        );
      }
      return await installFromFile(result.files.single.path!);
    } catch (e) {
      return KnowledgeUpdateResult(
        success: false,
        message: 'تعذر فتح ملف التحديث: $e',
      );
    }
  }

  Future<KnowledgeUpdateResult> installFromFile(String filePath) async {
    try {
      final file = File(filePath);
      if (!await file.exists()) {
        return const KnowledgeUpdateResult(
          success: false,
          message: 'ملف الحزمة غير موجود.',
        );
      }

      final rawJson = await file.readAsString();
      final pkg = jsonDecode(rawJson) as Map<String, dynamic>;

      if (pkg['format'] != 'MEDIQ_SIGNED_KB_PACKAGE_V1') {
        return const KnowledgeUpdateResult(
          success: false,
          message: 'صيغة الملف غير مدعومة. يجب اختيار حزمة تحديث معتمدة (.mediqpkg).',
        );
      }

      final payloadB64 = pkg['payload_canonical_b64']?.toString() ?? '';
      final expectedSha256 = pkg['sha256']?.toString() ?? '';
      final sigHex = pkg['signature_hex']?.toString() ?? '';

      if (payloadB64.isEmpty || expectedSha256.isEmpty || sigHex.isEmpty) {
        return const KnowledgeUpdateResult(
          success: false,
          message: 'بيانات الحزمة ناقصة ولا يمكن التحقق منها.',
        );
      }

      final rawPayloadBytes = base64Decode(payloadB64);

      // 1. Verify SHA-256 Checksum
      final computedSha = crypto_hash.sha256.convert(rawPayloadBytes).toString();
      if (computedSha != expectedSha256) {
        return const KnowledgeUpdateResult(
          success: false,
          message: 'فشل التحقق من البصمة الرقمية (SHA-256)! قد يكون الملف تالفاً أو تم التلاعب به.',
        );
      }

      // 2. Verify Ed25519 Cryptographic Signature (strictly pinned root public key in app binary)
      const pubKeyHex = SecurityKeys.ed25519PublicKeyHex;
      final pubBytes = _hexToBytes(pubKeyHex);
      final sigBytes = _hexToBytes(sigHex);

      final algorithm = Ed25519();
      final publicKey = SimplePublicKey(pubBytes, type: KeyPairType.ed25519);
      final signature = Signature(sigBytes, publicKey: publicKey);

      final isValid = await algorithm.verify(rawPayloadBytes, signature: signature);
      if (!isValid) {
        return const KnowledgeUpdateResult(
          success: false,
          message: 'فشل التحقق من التوقيع الرقمي (Ed25519)! الحزمة غير صادرة عن مدير المعرفة المعتمد.',
        );
      }

      // 3. Parse verified payload and merge into SQLite
      final payload = jsonDecode(utf8.decode(rawPayloadBytes)) as Map<String, dynamic>;
      final version = payload['version']?.toString() ?? '2026.x';
      final releaseDate = payload['release_date']?.toString() ?? '';
      final notes = payload['notes']?.toString() ?? '';
      final sources = (payload['sources'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      final records = (payload['records'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();

      // 3.5 Downgrade Protection: block installing an older or already-installed KB version
      final activeVersion = await MediqDatabase.instance.getActiveKnowledgeVersion();
      if (compareVersions(version, activeVersion) <= 0) {
        return KnowledgeUpdateResult(
          success: false,
          message: 'تم رفض التحديث: إصدار الحزمة ($version) أقدم من أو مطابق للإصدار النشط حالياً ($activeVersion).',
        );
      }

      // 3.6 Pre-validate any attached embedding blobs before opening SQLite transaction
      for (final r in records) {
        if (r['embedding_b64'] != null) {
          final blob = base64Decode(r['embedding_b64'].toString());
          if (!isValidEmbeddingBlob(blob)) {
            return KnowledgeUpdateResult(
              success: false,
              message: 'فشل التحقق من سلامة متجهات البحث في السجل (${r['id']}). تم إلغاء التحديث لحماية قاعدة البيانات.',
            );
          }
        }
      }

      // 3.7 Pre-update DB backup for automatic rollback on any SQLite failure
      final preUpdateBackupPath = await MediqDatabase.instance.createPreUpdateBackup();
      final int added;
      try {
        added = await MediqDatabase.instance.applyVerifiedKnowledgeUpdate(
          version: version,
          releaseDate: releaseDate,
          notes: notes,
          sha256Checksum: expectedSha256,
          signatureHex: sigHex,
          sources: sources,
          records: records,
        );
      } catch (applyErr) {
        final rolledBack = preUpdateBackupPath != null
            ? await MediqDatabase.instance.restoreFromPreUpdateBackup(preUpdateBackupPath)
            : false;
        return KnowledgeUpdateResult(
          success: false,
          message: rolledBack
              ? 'فشل تطبيق التحديث وتمت استعادة النسخة الاحتياطية لقاعدة المعرفة تلقائياً: $applyErr'
              : 'فشل تطبيق التحديث: $applyErr',
        );
      }
      await MediqDatabase.instance.deletePreUpdateBackup(preUpdateBackupPath);

      MedicalKnowledgeGovernanceService.instance.recordKnowledgeUpdate(
        packageVersion: version,
        signatureVerified: true,
        recordsCount: added,
        note: notes,
      );

      return KnowledgeUpdateResult(
        success: true,
        newVersion: version,
        recordsAdded: added,
        message: 'تم التحقق من التوقيع الرقمي (Ed25519) وتثبيت الإصدار $version بنجاح ($added سجل طبي موثق) ✓',
      );
    } catch (e) {
      return KnowledgeUpdateResult(
        success: false,
        message: 'فشل تثبيت حزمة المعرفة: $e',
      );
    }
  }

  List<int> _hexToBytes(String hex) {
    final clean = hex.trim();
    if (clean.length.isOdd) {
      throw const FormatException('Invalid hexadecimal string length');
    }
    final bytes = <int>[];
    for (int i = 0; i < clean.length; i += 2) {
      bytes.add(int.parse(clean.substring(i, i + 2), radix: 16));
    }
    return bytes;
  }
}
