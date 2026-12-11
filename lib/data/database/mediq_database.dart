import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart' as crypto_hash;
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_common_ffi.dart';
import '../../services/knowledge_update_service.dart';
import '../../services/local_auth_service.dart';
import '../../services/local_key_vault_service.dart';
import '../../services/semantic_embedder_service.dart';

/// مدير قاعدة البيانات المحلية (SQLite 3 + FTS5 + 384d Embeddings)
/// يدعم حفظ واسترجاع المحادثات المتعددة الأدوار تحت نفس conversation_id
class MediqDatabase {
  MediqDatabase._();
  static final MediqDatabase instance = MediqDatabase._();

  Database? _db;
  Future<Database>? _initFuture;
  static const String _dbFileName = 'mediq_knowledge.db';
  static const String _bundledKbSyncVersion = '2026.3';

  Future<Database> get database async {
    if (_db != null && _db!.isOpen) return _db!;
    _initFuture ??= _initDatabase().then((db) {
      _db = db;
      return db;
    }).catchError((Object e) {
      _initFuture = null;
      throw e;
    });
    return _initFuture!;
  }

  Future<Database> _initDatabase() async {
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }

    final dir = await getApplicationDocumentsDirectory();
    final dbPath = p.join(dir.path, _dbFileName);

    final existed = await File(dbPath).exists();
    if (!existed) {
      final data = await rootBundle.load('assets/knowledge/$_dbFileName');
      final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      await File(dbPath).writeAsBytes(bytes, flush: true);
    }

    final db = await openDatabase(dbPath, version: 1);

    // Performance tuning: WAL mode + NORMAL synchronous for fast, crash-safe local writes
    try {
      await db.rawQuery('PRAGMA journal_mode = WAL');
      await db.execute('PRAGMA synchronous = NORMAL');
      await db.execute('PRAGMA secure_delete = ON');
      await db.execute('PRAGMA temp_store = MEMORY');
    } catch (_) {}

    // Safe schema migration: add extra_json column, feedback_logs, llm_cache, and performance indexes
    try {
      final cols = await db.rawQuery('PRAGMA table_info(messages)');
      final hasExtraJson = cols.any((c) => c['name']?.toString() == 'extra_json');
      if (!hasExtraJson) {
        await db.execute('ALTER TABLE messages ADD COLUMN extra_json TEXT');
      }
      await db.execute('''
        CREATE TABLE IF NOT EXISTS feedback_logs (
          id TEXT PRIMARY KEY,
          query TEXT NOT NULL,
          topic TEXT,
          helpful INTEGER NOT NULL,
          created_at TEXT NOT NULL
        )
      ''');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS llm_cache (
          cache_key TEXT PRIMARY KEY,
          response TEXT NOT NULL,
          created_at TEXT NOT NULL
        )
      ''');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS clinical_error_logs (
          id TEXT PRIMARY KEY,
          category TEXT NOT NULL,
          specialty TEXT NOT NULL,
          reason TEXT NOT NULL,
          created_at TEXT NOT NULL
        )
      ''');
      await db.execute('CREATE INDEX IF NOT EXISTS idx_messages_conv_created ON messages(conversation_id, created_at)');
      await db.execute('CREATE INDEX IF NOT EXISTS idx_conversations_updated ON conversations(updated_at DESC)');
      await db.execute('CREATE INDEX IF NOT EXISTS idx_mk_category ON medical_knowledge(category)');
    } catch (_) {}

    // Auto-sync newly bundled KB records using real version + SHA-256 fingerprint without losing user chats!
    if (existed) {
      try {
        final data = await rootBundle.load('assets/knowledge/$_dbFileName');
        final bundledBytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
        final bundledSha = crypto_hash.sha256.convert(bundledBytes).toString();

        final verRows = await db.query(
          'settings',
          where: 'key = ?',
          whereArgs: ['bundled_kb_sync_version'],
          limit: 1,
        );
        final shaRows = await db.query(
          'settings',
          where: 'key = ?',
          whereArgs: ['bundled_kb_sha256'],
          limit: 1,
        );
        final lastSynced = verRows.isNotEmpty ? verRows.first['value']?.toString() : null;
        final lastSha = shaRows.isNotEmpty ? shaRows.first['value']?.toString() : null;
        if (lastSynced != _bundledKbSyncVersion || lastSha != bundledSha) {
          await _syncNewBundledRecords(db, dir.path, bundledBytes: bundledBytes);
          final now = DateTime.now().toUtc().toIso8601String();
          await db.insert(
            'settings',
            {'key': 'bundled_kb_sync_version', 'value': _bundledKbSyncVersion, 'updated_at': now},
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
          await db.insert(
            'settings',
            {'key': 'bundled_kb_sha256', 'value': bundledSha, 'updated_at': now},
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      } catch (_) {}
    }

    return db;
  }

  Future<void> _syncNewBundledRecords(
    Database liveDb,
    String dirPath, {
    Uint8List? bundledBytes,
    bool allowLegacyDuplicateCleanup = false,
  }) async {
    final tmpPath = p.join(dirPath, 'mediq_bundled_sync_tmp.db');
    Database? srcDb;
    try {
      final Uint8List bytes;
      if (bundledBytes != null) {
        bytes = bundledBytes;
      } else {
        final data = await rootBundle.load('assets/knowledge/$_dbFileName');
        bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      }
      await File(tmpPath).writeAsBytes(bytes, flush: true);
      srcDb = await openDatabase(tmpPath, readOnly: true);

      // Ensure any newly added sources exist before inserting knowledge records
      final srcSources = await srcDb.query('sources');
      for (final srcRow in srcSources) {
        await liveDb.insert(
          'sources',
          srcRow,
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }

      // Remove retired duplicate IDs from earlier KB versions before upserting canonical v1.8 records
      const retiredDuplicateIds = [
        'dis_hypertension', 'med_paracetamol', 'dis_diabetes_t2', 'dis_uti',
        'dis_gastritis', 'dis_anemia', 'dis_asthma', 'dis_flu',
        'dis_dengue_fever', 'dis_malaria_alt', 'dis_migraine', 'dis_diarrhea',
        'dis_hypothyroidism', 'med_amoxicillin',
      ];

      final srcKnowledge = await srcDb.query('medical_knowledge');
      final srcEmbeddings = await srcDb.query('embeddings');
      final srcIds = srcKnowledge.map((r) => r['id']?.toString() ?? '').where((id) => id.isNotEmpty).toSet();

      await liveDb.transaction((txn) async {
        if (allowLegacyDuplicateCleanup) {
          for (final oldId in retiredDuplicateIds) {
            if (!srcIds.contains(oldId)) {
              await txn.delete('medical_knowledge', where: 'id = ?', whereArgs: [oldId]);
              await txn.delete('medical_knowledge_fts', where: 'knowledge_id = ?', whereArgs: [oldId]);
              await txn.delete('embeddings', where: 'knowledge_id = ?', whereArgs: [oldId]);
            }
          }
        }

        for (final row in srcKnowledge) {
          final id = row['id']?.toString() ?? '';
          if (id.isEmpty) continue;

          await txn.insert(
            'medical_knowledge',
            row,
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
          await txn.delete('medical_knowledge_fts', where: 'knowledge_id = ?', whereArgs: [id]);
          await txn.rawInsert(
            'INSERT INTO medical_knowledge_fts (knowledge_id, category, title, english_term, keywords, normalized_text, content) VALUES (?, ?, ?, ?, ?, ?, ?)',
            [
              id,
              row['category'] ?? '',
              row['title'] ?? '',
              row['english_term'] ?? '',
              row['keywords'] ?? '',
              row['normalized_text'] ?? '',
              row['content'] ?? '',
            ],
          );
        }

        for (final emb in srcEmbeddings) {
          await txn.insert(
            'embeddings',
            emb,
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      });
    } finally {
      await srcDb?.close();
      final tmpFile = File(tmpPath);
      if (await tmpFile.exists()) {
        await tmpFile.delete();
      }
    }
  }

  // ==================== Knowledge Base & FTS5 ====================

  Future<int> getKnowledgeCount() async {
    final db = await database;
    final res = await db.rawQuery('SELECT COUNT(*) as cnt FROM medical_knowledge');
    return Sqflite.firstIntValue(res) ?? 0;
  }

  Future<String> getActiveKnowledgeVersion() async {
    final db = await database;
    final rows = await db.query(
      'knowledge_versions',
      orderBy: 'installed_at DESC',
      limit: 1,
    );
    if (rows.isEmpty) return '2026.3';
    return rows.first['version']?.toString() ?? '2026.3';
  }

  Future<List<Map<String, dynamic>>> getKnowledgeVersionsHistory() async {
    final db = await database;
    return db.query('knowledge_versions', orderBy: 'installed_at DESC');
  }

  Future<List<Map<String, dynamic>>> getAllKnowledgeWithSources({
    String? category,
    String? search,
  }) async {
    final db = await database;
    final whereParts = <String>[];
    final args = <Object?>[];

    if (category != null && category.isNotEmpty && category != 'الكل') {
      whereParts.add('mk.category = ?');
      args.add(category);
    }
    if (search != null && search.trim().isNotEmpty) {
      whereParts.add('(mk.title LIKE ? OR mk.keywords LIKE ? OR mk.content LIKE ? OR mk.english_term LIKE ?)');
      final q = '%${search.trim()}%';
      args.addAll([q, q, q, q]);
    }

    final whereClause = whereParts.isEmpty ? '' : 'WHERE ${whereParts.join(' AND ')}';
    return db.rawQuery('''
      SELECT mk.*, s.name AS source_name, s.document_title AS source_doc, s.edition_year AS source_year
      FROM medical_knowledge mk
      LEFT JOIN sources s ON mk.source_id = s.id
      $whereClause
      ORDER BY mk.category, mk.title
    ''', args);
  }

  Future<List<Map<String, dynamic>>> searchFts5(String normalizedQuery, {int limit = 15}) async {
    final db = await database;
    const ftsStopWords = {
      'كم', 'ما', 'ماهو', 'ماهي', 'هل', 'كيف', 'متى', 'متي', 'لماذا',
      'نسبة', 'نسبه', 'معدل', 'قيمة', 'قيمه', 'درجة', 'درجه', 'مستوى', 'مستوي',
      'عندي', 'لدي', 'يوجد', 'هناك', 'احس', 'أحس', 'اشعر', 'أشعر',
      'في', 'من', 'عن', 'على', 'الى', 'إلى', 'مع', 'او', 'أو', 'هذا', 'هذه',
      'تحليل', 'تحاليل', 'فحص', 'فحوص', 'فحوصات', 'دواء', 'علاج', 'اعراض',
      'what', 'is', 'are', 'the', 'of', 'for', 'how', 'much', 'normal', 'level', 'side', 'effects', 'effect', 'dosage', 'dose',
    };

    final rawTokens = normalizedQuery
        .replaceAll(RegExp(r'[\u064B-\u065F\u0670\u0640]'), '')
        .split(RegExp(r'\s+'))
        .map((t) => t.replaceAll(RegExp(r'["*():^؟?!.,،]'), '').trim())
        .where((t) => t.length >= 2 && !ftsStopWords.contains(t))
        .take(8)
        .toList();

    if (rawTokens.isEmpty) return [];

    // Expand Arabic definite-article prefix; keep short tokens (<= 3 chars) exact to avoid false prefix matches
    final expanded = <String>{};
    String ftsTerm(String tok) => tok.length <= 3 ? '"$tok"' : '"$tok"*';
    for (final t in rawTokens) {
      expanded.add(ftsTerm(t));
      if (t.startsWith('ال') && t.length >= 4) {
        expanded.add(ftsTerm(t.substring(2)));
      } else if (t.startsWith('وال') && t.length >= 5) {
        expanded.add(ftsTerm(t.substring(3)));
      } else if (t.startsWith('بال') && t.length >= 5) {
        expanded.add(ftsTerm(t.substring(3)));
      }
    }

    final ftsMatch = expanded.join(' OR ');

    try {
      return await db.rawQuery('''
        SELECT mk.*, s.name AS source_name, s.document_title AS source_doc,
               bm25(medical_knowledge_fts, 0.0, 1.0, 10.0, 10.0, 5.0, 2.0, 1.0) AS fts_rank
        FROM medical_knowledge_fts
        JOIN medical_knowledge mk ON mk.id = medical_knowledge_fts.knowledge_id
        LEFT JOIN sources s ON mk.source_id = s.id
        WHERE medical_knowledge_fts MATCH ?
        ORDER BY fts_rank ASC
        LIMIT ?
      ''', [ftsMatch, limit]);
    } catch (_) {
      final likePattern = '%${rawTokens.first}%';
      return db.rawQuery('''
        SELECT mk.*, s.name AS source_name, s.document_title AS source_doc,
               0.0 AS fts_rank
        FROM medical_knowledge mk
        LEFT JOIN sources s ON mk.source_id = s.id
        WHERE mk.normalized_text LIKE ? OR mk.title LIKE ? OR mk.keywords LIKE ?
        LIMIT ?
      ''', [likePattern, likePattern, likePattern, limit]);
    }
  }

  Future<List<Map<String, dynamic>>> getAllEmbeddingsWithMeta() async {
    final db = await database;
    return db.rawQuery('''
      SELECT e.knowledge_id, e.vector_blob, e.dim,
             mk.category, mk.title, mk.english_term, mk.keywords,
             mk.content, mk.red_flags, mk.version,
             s.name AS source_name, s.document_title AS source_doc
      FROM embeddings e
      JOIN medical_knowledge mk ON mk.id = e.knowledge_id
      LEFT JOIN sources s ON mk.source_id = s.id
    ''');
  }

  // ==================== Multi-Turn Conversations & Messages ====================

  Future<List<Map<String, dynamic>>> loadSavedConversations() async {
    final db = await database;
    final convs = await db.query('conversations', orderBy: 'updated_at DESC', limit: 30);
    if (convs.isEmpty) return [];
    final convIds = convs.map((c) => c['id']?.toString() ?? '').where((id) => id.isNotEmpty).toList();
    final placeholders = List.filled(convIds.length, '?').join(',');
    final allMsgs = await db.query(
      'messages',
      where: 'conversation_id IN ($placeholders)',
      whereArgs: convIds,
      orderBy: 'created_at ASC',
    );
    final msgsByConv = <String, List<Map<String, dynamic>>>{};
    for (final m in allMsgs) {
      final cid = m['conversation_id']?.toString() ?? '';
      if (cid.isNotEmpty) {
        (msgsByConv[cid] ??= <Map<String, dynamic>>[]).add(m);
      }
    }

    final result = <Map<String, dynamic>>[];

    for (final c in convs) {
      final msgs = msgsByConv[c['id']?.toString() ?? ''] ?? const <Map<String, dynamic>>[];

      final exchanges = <Map<String, dynamic>>[];
      String pendingQ = '';
      for (final m in msgs) {
        if (m['role'] == 'user') {
          pendingQ = (await decryptUserField(m['content']?.toString())) ?? '';
        } else if (m['role'] == 'assistant') {
          List<String> bullets = [];
          if (m['bullets_json'] != null) {
            try {
              final decoded = jsonDecode(m['bullets_json'].toString());
              if (decoded is List) {
                bullets = decoded.map((e) => e.toString()).toList();
              }
            } catch (_) {}
          }
          String savedImagePath = '';
          List<Map<String, dynamic>> savedLabCards = const [];
          final extraRaw = await decryptUserField(m['extra_json']?.toString());
          if (extraRaw != null && extraRaw.isNotEmpty) {
            try {
              final extra = jsonDecode(extraRaw) as Map<String, dynamic>;
              savedImagePath = extra['imagePath']?.toString() ?? '';
              if (extra['labCards'] is List) {
                savedLabCards = (extra['labCards'] as List)
                    .map((e) => Map<String, dynamic>.from(e as Map))
                    .toList();
              }
            } catch (_) {}
          }
          final decIntro = await decryptUserField(m['answer_intro']?.toString());
          final decContent = await decryptUserField(m['content']?.toString());
          final decNote = await decryptUserField(m['important_note']?.toString());
          final ansText = (decIntro != null && decIntro.isNotEmpty)
              ? decIntro
              : (decContent ?? '');
          exchanges.add({
            'id': m['id'],
            'question': pendingQ,
            'answerText': ansText,
            'answerIntro': ansText,
            'bullets': bullets,
            'importantNote': decNote ?? '',
            'footer': m['footer']?.toString() ?? '',
            'source': m['source_citation']?.toString() ?? '',
            'engineMode': m['engine_mode']?.toString() ?? 'hybrid_rag',
            'latencyMs': m['latency_ms'] ?? 0,
            'imagePath': savedImagePath,
            'labCards': savedLabCards,
          });
          pendingQ = '';
        }
      }

      final firstEx = exchanges.isNotEmpty ? exchanges.first : null;
      final decTitle = (await decryptUserField(c['title']?.toString())) ?? 'استفسار طبي';
      final decSubtitle = (await decryptUserField(c['subtitle']?.toString())) ?? '';

      result.add({
        'id': c['id'],
        'category': c['category'] ?? 'استفسار طبي موثق',
        'title': decTitle,
        'subtitle': decSubtitle,
        'topic': decSubtitle.isNotEmpty ? decSubtitle : decTitle,
        'time': _formatRelativeTime(c['updated_at']?.toString()),
        'color': c['color_hex'] ?? 0xFF0284C7,
        'isFavorite': (c['is_favorite'] ?? 0) == 1,
        'isEmergency': (c['is_emergency'] ?? 0) == 1,
        'source': firstEx?['source'] ?? 'المراجع الطبية المعتمدة',
        'question': firstEx?['question'] ?? '',
        'answerText': firstEx?['answerText'] ?? '',
        'answerIntro': firstEx?['answerIntro'] ?? '',
        'bullets': firstEx?['bullets'] ?? <String>[],
        'importantNote': firstEx?['importantNote'] ?? '',
        'footer': firstEx?['footer'] ?? '',
        'engineMode': firstEx?['engineMode'] ?? 'hybrid_rag',
        'latencyMs': firstEx?['latencyMs'] ?? 0,
        'exchanges': exchanges,
      });
    }
    return result;
  }

  Future<void> saveConversationExchange(
    Map<String, dynamic> reply, {
    String? conversationId,
  }) async {
    final db = await database;
    final now = DateTime.now().toUtc();
    final nowIso = now.toIso8601String();
    final assistantIso = now.add(const Duration(milliseconds: 1)).toIso8601String();
    final ts = now.millisecondsSinceEpoch;
    final convId = (conversationId != null && conversationId.isNotEmpty)
        ? conversationId
        : (reply['id']?.toString() ?? 'chat_$ts');

    final encTitle = await encryptUserField(reply['title']?.toString() ?? 'استفسار طبي');
    final encSubtitle = await encryptUserField(
      reply['topic']?.toString() ?? reply['subtitle']?.toString() ?? '',
    );
    final encQuestion = await encryptUserField(reply['question']?.toString() ?? '');
    final bulletsList = (reply['bullets'] as List?)?.map((e) => e.toString()).toList() ?? [];
    final answerContent = reply['answerText']?.toString() ?? reply['answerIntro']?.toString() ?? '';
    final encAnswer = await encryptUserField(answerContent);
    final encImportantNote = await encryptUserField(reply['importantNote']?.toString() ?? '');
    final imgPath = reply['imagePath']?.toString() ?? '';
    final labCardsList = (reply['labCards'] as List?) ?? const [];
    final rawExtraPayload = (imgPath.isNotEmpty || labCardsList.isNotEmpty)
        ? jsonEncode({'imagePath': imgPath, 'labCards': labCardsList})
        : null;
    final encExtraPayload = rawExtraPayload != null
        ? await encryptUserField(rawExtraPayload)
        : null;

    await db.transaction((txn) async {
      final existing = await txn.query(
        'conversations',
        where: 'id = ?',
        whereArgs: [convId],
        limit: 1,
      );

      if (existing.isEmpty) {
        await txn.insert(
          'conversations',
          {
            'id': convId,
            'user_id': 'local_user',
            'title': encTitle,
            'category': reply['category']?.toString() ?? 'استفسار طبي موثق',
            'subtitle': encSubtitle,
            'is_favorite': (reply['isFavorite'] == true) ? 1 : 0,
            'is_emergency': (reply['isEmergency'] == true) ? 1 : 0,
            'color_hex': reply['color'] is int ? reply['color'] : 0xFF0284C7,
            'created_at': nowIso,
            'updated_at': nowIso,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      } else {
        final updateFields = <String, Object?>{'updated_at': nowIso};
        if (reply['isEmergency'] == true) {
          updateFields['is_emergency'] = 1;
        }
        await txn.update(
          'conversations',
          updateFields,
          where: 'id = ?',
          whereArgs: [convId],
        );
      }

      await txn.insert(
        'messages',
        {
          'id': '${convId}_u_$ts',
          'conversation_id': convId,
          'role': 'user',
          'content': encQuestion,
          'created_at': nowIso,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

      await txn.insert(
        'messages',
        {
          'id': '${convId}_a_$ts',
          'conversation_id': convId,
          'role': 'assistant',
          'content': encAnswer,
          'answer_intro': encAnswer,
          'bullets_json': jsonEncode(bulletsList),
          'important_note': encImportantNote,
          'footer': reply['footer']?.toString() ?? '',
          'source_citation': reply['source']?.toString() ?? '',
          'engine_mode': reply['engineMode']?.toString() ?? 'hybrid_rag',
          'latency_ms': reply['latencyMs'] is int ? reply['latencyMs'] : 0,
          'extra_json': encExtraPayload,
          'created_at': assistantIso,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
  }

  Future<void> updateConversationFavorite(String convId, bool isFavorite) async {
    final db = await database;
    await db.update(
      'conversations',
      {'is_favorite': isFavorite ? 1 : 0},
      where: 'id = ?',
      whereArgs: [convId],
    );
  }

  Future<void> deleteConversation(String convId) async {
    final db = await database;
    await db.delete('messages', where: 'conversation_id = ?', whereArgs: [convId]);
    await db.delete('conversations', where: 'id = ?', whereArgs: [convId]);
  }

  Future<void> clearAllConversations() async {
    final db = await database;
    await db.delete('messages');
    await db.delete('conversations');
  }

  Future<void> saveOcrAttachment({
    String? conversationId,
    required String filePath,
    required String extractedText,
    required String ocrEngine,
  }) async {
    final db = await database;
    final now = DateTime.now().toUtc().toIso8601String();
    final encExtractedText = await encryptUserField(extractedText);
    await db.insert('attachments', {
      'id': 'att_${DateTime.now().millisecondsSinceEpoch}',
      'conversation_id': conversationId,
      'file_path': filePath,
      'file_type': 'image_ocr',
      'extracted_text': encExtractedText,
      'ocr_engine': ocrEngine,
      'created_at': now,
    });
  }

  Future<Map<String, String>> getAllSettings() async {
    final db = await database;
    final rows = await db.query('settings');
    final map = <String, String>{};
    for (final r in rows) {
      final k = r['key']?.toString();
      final v = r['value']?.toString();
      if (k != null && v != null) map[k] = v;
    }
    return map;
  }

  static const Set<String> _sensitiveSettingKeys = {
    'longitudinal_health_record_v4',
    'longitudinal_health_record',
    'health_profile',
    'extended_health_profile',
    'meds_list',
    'vitals_log',
    'privacy_permissions_and_audit_v4',
    'monitoring_readings',
    'managed_medications',
    'medication_dose_logs',
    'lab_trends',
  };

  Future<String> _encryptIfSensitive(String key, String value, {bool forceEncrypt = false}) async {
    if (!forceEncrypt && !_sensitiveSettingKeys.contains(key)) return value;
    if (value.isEmpty || LocalAuthService.isEncryptedDbValue(value)) return value;
    try {
      final masterKey = await LocalKeyVaultService.instance.getOrCreateMasterKey();
      if (masterKey != null) {
        return await LocalAuthService.encryptWithRawKeyAesGcm(value, masterKey);
      }
    } catch (_) {}
    return value;
  }

  Future<String?> _decryptIfEncrypted(String? raw) async {
    if (raw == null || raw.isEmpty) return raw;
    if (!LocalAuthService.isEncryptedDbValue(raw)) return raw;
    try {
      final masterKey = await LocalKeyVaultService.instance.getOrCreateMasterKey(createIfMissing: false);
      if (masterKey == null) return null;
      return await LocalAuthService.decryptWithRawKeyAesGcm(raw, masterKey);
    } catch (_) {
      return null;
    }
  }

  /// تشفير حقل مستخدم حساس (محادثات، رسائل، مرفقات، ملاحظات) باستخدام AES-256-GCM
  Future<String> encryptUserField(String plain) =>
      _encryptIfSensitive('user_field', plain, forceEncrypt: true);

  /// فك تشفير حقل مستخدم مشفّر مع توافق كامل لقراءة السجلات القديمة غير المشفّرة
  Future<String?> decryptUserField(String? stored) =>
      _decryptIfEncrypted(stored);

  /// إنشاء نسخة احتياطية قبل تطبيق تحديث حزمة المعرفة للتمكن من الاسترجاع الفوري عند الفشل
  Future<String?> createPreUpdateBackup() async {
    try {
      await flushAndProtectWalFiles();
      final dir = await getApplicationDocumentsDirectory();
      final dbFile = File(p.join(dir.path, _dbFileName));
      if (!await dbFile.exists()) return null;
      final backupPath = p.join(dir.path, '$_dbFileName.pre_update.bak');
      await dbFile.copy(backupPath);
      return backupPath;
    } catch (_) {
      return null;
    }
  }

  /// استرجاع قاعدة البيانات تلقائياً من النسخة الاحتياطية عند فشل تحديث قاعدة المعرفة
  Future<bool> restoreFromPreUpdateBackup(String backupPath) async {
    try {
      final backupFile = File(backupPath);
      if (!await backupFile.exists()) return false;
      if (_db != null && _db!.isOpen) {
        await _db!.close();
      }
      _db = null;
      _initFuture = null;
      final dir = await getApplicationDocumentsDirectory();
      final dbPath = p.join(dir.path, _dbFileName);
      for (final suffix in ['-wal', '-shm']) {
        final aux = File('$dbPath$suffix');
        if (await aux.exists()) {
          await aux.delete();
        }
      }
      await backupFile.copy(dbPath);
      await backupFile.delete();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// حذف النسخة الاحتياطية المؤقتة بعد نجاح التحديث
  Future<void> deletePreUpdateBackup(String? backupPath) async {
    if (backupPath == null || backupPath.isEmpty) return;
    try {
      final f = File(backupPath);
      if (await f.exists()) {
        await f.delete();
      }
    } catch (_) {}
  }

  /// تفريغ وحماية ملفات WAL/SHM عند الإغلاق أو القفل التلقائي لمنع بقاء بيانات غير مدمجة على القرص
  Future<void> flushAndProtectWalFiles() async {
    try {
      if (_db != null && _db!.isOpen) {
        await _db!.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
      }
    } catch (_) {}
  }

  Future<String?> getSetting(String key) async {
    final db = await database;
    final rows = await db.query('settings', where: 'key = ?', whereArgs: [key], limit: 1);
    if (rows.isEmpty) return null;
    return _decryptIfEncrypted(rows.first['value']?.toString());
  }

  Future<void> saveFeedback({
    required String query,
    required String topic,
    required bool helpful,
  }) async {
    final db = await database;
    final now = DateTime.now().toUtc().toIso8601String();
    final encQuery = await encryptUserField(query);
    final encTopic = await encryptUserField(topic);
    await db.insert(
      'feedback_logs',
      {
        'id': 'fb_${DateTime.now().millisecondsSinceEpoch}',
        'query': encQuery,
        'topic': encTopic,
        'helpful': helpful ? 1 : 0,
        'created_at': now,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<String?> getCachedLlmResponse(String cacheKey) async {
    try {
      final db = await database;
      final rows = await db.query(
        'llm_cache',
        where: 'cache_key = ?',
        whereArgs: [cacheKey],
        limit: 1,
      );
      if (rows.isEmpty) return null;
      return rows.first['response']?.toString();
    } catch (_) {
      return null;
    }
  }

  Future<void> setCachedLlmResponse(String cacheKey, String response) async {
    try {
      final db = await database;
      await db.insert(
        'llm_cache',
        {
          'cache_key': cacheKey,
          'response': response,
          'created_at': DateTime.now().toUtc().toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      // Keep cache bounded to 120 most recent entries
      await db.rawDelete('''
        DELETE FROM llm_cache WHERE cache_key NOT IN (
          SELECT cache_key FROM llm_cache ORDER BY created_at DESC LIMIT 120
        )
      ''');
    } catch (_) {}
  }

  /// فحص سلامة ملف SQLite (PRAGMA quick_check) للحماية ضد تلف قاعدة البيانات
  Future<bool> runQuickIntegrityCheck() async {
    try {
      final db = await database;
      final res = await db.rawQuery('PRAGMA quick_check');
      if (res.isEmpty) return false;
      final firstVal = res.first.values.first?.toString().toLowerCase() ?? '';
      return firstVal == 'ok';
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, int>> verifyIntegrity() async {
    final db = await database;
    final mk = Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM medical_knowledge')) ?? 0;
    final fts = Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM medical_knowledge_fts')) ?? 0;
    final emb = Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM embeddings')) ?? 0;
    return {'knowledge': mk, 'fts': fts, 'embeddings': emb};
  }

  Future<void> setSetting(String key, String value) async {
    final db = await database;
    final now = DateTime.now().toUtc().toIso8601String();
    final stored = await _encryptIfSensitive(key, value);
    await db.insert(
      'settings',
      {'key': key, 'value': stored, 'updated_at': now},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<String?> getSecurityValue(String key) async {
    final db = await database;
    final rows = await db.query('security_data', where: 'key = ?', whereArgs: [key], limit: 1);
    if (rows.isEmpty) return null;
    return _decryptIfEncrypted(rows.first['value']?.toString());
  }

  Future<void> setSecurityValue(String key, String value) async {
    final db = await database;
    final now = DateTime.now().toUtc().toIso8601String();
    final stored = await _encryptIfSensitive(key, value, forceEncrypt: true);
    await db.insert(
      'security_data',
      {'key': key, 'value': stored, 'updated_at': now},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<int> applyVerifiedKnowledgeUpdate({
    required String version,
    required String releaseDate,
    required String notes,
    required String sha256Checksum,
    required String signatureHex,
    required List<Map<String, dynamic>> sources,
    required List<Map<String, dynamic>> records,
  }) async {
    final db = await database;
    final activeVer = await getActiveKnowledgeVersion();
    if (KnowledgeUpdateService.compareVersions(version, activeVer) <= 0) {
      throw StateError('Downgrade blocked: package version $version <= active version $activeVer');
    }

    final now = DateTime.now().toUtc().toIso8601String();
    int appliedCount = 0;

    await db.transaction((txn) async {
      for (final s in sources) {
        await txn.insert(
          'sources',
          {
            'id': s['id'],
            'name': s['name'],
            'document_title': s['document_title'],
            'edition_year': s['edition_year'],
            'authority': s['authority'],
            'verified': s['verified'] ?? 1,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }

      for (final r in records) {
        final id = r['id'].toString();
        await txn.insert(
          'medical_knowledge',
          {
            'id': id,
            'category': r['category'],
            'title': r['title'],
            'english_term': r['english_term'] ?? '',
            'keywords': r['keywords'],
            'normalized_text': r['normalized_text'] ?? '',
            'content': r['content'],
            'red_flags': r['red_flags'] ?? '',
            'source_id': r['source_id'],
            'version': version,
            'updated_at': now,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );

        await txn.delete('medical_knowledge_fts', where: 'knowledge_id = ?', whereArgs: [id]);
        await txn.insert('medical_knowledge_fts', {
          'knowledge_id': id,
          'category': r['category'],
          'title': r['title'],
          'english_term': r['english_term'] ?? '',
          'keywords': r['keywords'],
          'normalized_text': r['normalized_text'] ?? '',
          'content': r['content'],
        });

        if (r['embedding_b64'] != null) {
          final Uint8List blob = base64Decode(r['embedding_b64'].toString());
          if (!KnowledgeUpdateService.isValidEmbeddingBlob(blob)) {
            throw FormatException('Invalid 384d embedding vector for record $id');
          }
          await txn.insert(
            'embeddings',
            {
              'knowledge_id': id,
              'model_name': 'mediq-multilingual-medical-384d',
              'dim': blob.lengthInBytes ~/ 4,
              'vector_blob': blob,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        } else {
          // Never leave a stale embedding for an updated record: regenerate locally or delete old vector
          await txn.delete('embeddings', where: 'knowledge_id = ?', whereArgs: [id]);
          if (SemanticEmbedderService.instance.isInitialized) {
            final textForVec = '${r['title'] ?? ''} ${r['english_term'] ?? ''} ${r['keywords'] ?? ''} ${r['content'] ?? ''}';
            final vec = SemanticEmbedderService.instance.embed(textForVec);
            final regenBlob = Uint8List.view(vec.buffer, vec.offsetInBytes, vec.lengthInBytes);
            if (KnowledgeUpdateService.isValidEmbeddingBlob(regenBlob)) {
              await txn.insert(
                'embeddings',
                {
                  'knowledge_id': id,
                  'model_name': 'mediq-multilingual-medical-384d',
                  'dim': vec.length,
                  'vector_blob': regenBlob,
                },
                conflictAlgorithm: ConflictAlgorithm.replace,
              );
            }
          }
        }
        appliedCount++;
      }

      await txn.insert(
        'knowledge_versions',
        {
          'version': version,
          'release_date': releaseDate,
          'records_count': appliedCount,
          'sha256_checksum': sha256Checksum,
          'signature_hex': signatureHex,
          'notes': notes,
          'installed_at': now,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

      await txn.insert(
        'settings',
        {'key': 'active_knowledge_version', 'value': version, 'updated_at': now},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });

    return appliedCount;
  }

  String _formatRelativeTime(String? iso) {
    if (iso == null || iso.isEmpty) return 'الآن';
    final dt = DateTime.tryParse(iso);
    if (dt == null) return 'الآن';
    final diff = DateTime.now().toUtc().difference(dt);
    if (diff.inMinutes < 2) return 'الآن';
    if (diff.inMinutes < 60) return 'منذ ${diff.inMinutes} دقيقة';
    if (diff.inHours < 24) return 'منذ ${diff.inHours} ساعة';
    return 'منذ ${diff.inDays} يوم';
  }

  /// تسجيل خطأ سريري مصنّف محلياً مع تنقية أي بيانات صحية خاصة قبل الحفظ (v3.0.0)
  Future<void> logClinicalError({
    required String category,
    required String specialty,
    required String reason,
  }) async {
    try {
      final db = await database;
      final redacted = LocalAuthService.redactMedicalContentForLogs(reason);
      await db.insert(
        'clinical_error_logs',
        {
          'id': 'err_${DateTime.now().microsecondsSinceEpoch}',
          'category': category,
          'specialty': specialty,
          'reason': redacted,
          'created_at': DateTime.now().toUtc().toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    } catch (_) {}
  }

  Future<List<Map<String, dynamic>>> getClinicalErrorLogs({int limit = 50}) async {
    try {
      final db = await database;
      return await db.query('clinical_error_logs', orderBy: 'created_at DESC', limit: limit);
    } catch (_) {
      return const [];
    }
  }
}
