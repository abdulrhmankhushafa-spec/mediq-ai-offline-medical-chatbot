import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_common_ffi.dart';

/// مدير قاعدة البيانات المحلية (SQLite 3 + FTS5 + 384d Embeddings)
/// يدعم حفظ واسترجاع المحادثات المتعددة الأدوار تحت نفس conversation_id
class MediqDatabase {
  MediqDatabase._();
  static final MediqDatabase instance = MediqDatabase._();

  Database? _db;
  Future<Database>? _initFuture;
  static const String _dbFileName = 'mediq_knowledge.db';
  static const String _bundledKbSyncVersion = '1.7.4';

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

    // Auto-sync newly bundled KB records on APK upgrade without losing user chats!
    if (existed) {
      try {
        final rows = await db.query(
          'settings',
          where: 'key = ?',
          whereArgs: ['bundled_kb_sync_version'],
          limit: 1,
        );
        final lastSynced = rows.isNotEmpty ? rows.first['value']?.toString() : null;
        if (lastSynced != _bundledKbSyncVersion) {
          await _syncNewBundledRecords(db, dir.path);
          await db.insert(
            'settings',
            {
              'key': 'bundled_kb_sync_version',
              'value': _bundledKbSyncVersion,
              'updated_at': DateTime.now().toUtc().toIso8601String(),
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      } catch (_) {}
    }

    return db;
  }

  Future<void> _syncNewBundledRecords(Database liveDb, String dirPath) async {
    final tmpPath = p.join(dirPath, 'mediq_bundled_sync_tmp.db');
    Database? srcDb;
    try {
      final data = await rootBundle.load('assets/knowledge/$_dbFileName');
      final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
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

      final existingRows = await liveDb.rawQuery('SELECT id FROM medical_knowledge');
      final existingIds = existingRows.map((r) => r['id']?.toString() ?? '').toSet();

      final srcKnowledge = await srcDb.query('medical_knowledge');
      for (final row in srcKnowledge) {
        final id = row['id']?.toString() ?? '';
        if (id.isEmpty || existingIds.contains(id)) continue;

        await liveDb.insert(
          'medical_knowledge',
          row,
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        await liveDb.rawInsert(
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
        final embRows = await srcDb.query(
          'embeddings',
          where: 'knowledge_id = ?',
          whereArgs: [id],
        );
        for (final emb in embRows) {
          await liveDb.insert(
            'embeddings',
            emb,
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        }
      }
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
    if (rows.isEmpty) return '2026.1';
    return rows.first['version']?.toString() ?? '2026.1';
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
      'what', 'is', 'are', 'the', 'of', 'for', 'how', 'much', 'normal', 'level',
    };

    final rawTokens = normalizedQuery
        .replaceAll(RegExp(r'[\u064B-\u065F\u0670\u0640]'), '')
        .split(RegExp(r'\s+'))
        .map((t) => t.replaceAll(RegExp(r'["*():^؟?!.,،]'), '').trim())
        .where((t) => t.length >= 2 && !ftsStopWords.contains(t))
        .take(8)
        .toList();

    if (rawTokens.isEmpty) return [];

    // Expand Arabic definite-article prefix ("الضغط" -> "الضغط"* OR "ضغط"*) so FTS5 always matches!
    final expanded = <String>{};
    for (final t in rawTokens) {
      expanded.add('"$t"*');
      if (t.startsWith('ال') && t.length >= 4) {
        expanded.add('"${t.substring(2)}"*');
      } else if (t.startsWith('وال') && t.length >= 5) {
        expanded.add('"${t.substring(3)}"*');
      } else if (t.startsWith('بال') && t.length >= 5) {
        expanded.add('"${t.substring(3)}"*');
      }
    }

    final ftsMatch = expanded.join(' OR ');

    try {
      return await db.rawQuery('''
        SELECT mk.*, s.name AS source_name, s.document_title AS source_doc,
               bm25(medical_knowledge_fts) AS fts_rank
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
    final convs = await db.query('conversations', orderBy: 'updated_at DESC');
    final result = <Map<String, dynamic>>[];

    for (final c in convs) {
      final msgs = await db.query(
        'messages',
        where: 'conversation_id = ?',
        whereArgs: [c['id']],
        orderBy: 'created_at ASC',
      );

      final exchanges = <Map<String, dynamic>>[];
      String pendingQ = '';
      for (final m in msgs) {
        if (m['role'] == 'user') {
          pendingQ = m['content']?.toString() ?? '';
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
          final ansText = m['answer_intro']?.toString() ?? m['content']?.toString() ?? '';
          exchanges.add({
            'id': m['id'],
            'question': pendingQ,
            'answerText': ansText,
            'answerIntro': ansText,
            'bullets': bullets,
            'importantNote': m['important_note']?.toString() ?? '',
            'footer': m['footer']?.toString() ?? '',
            'source': m['source_citation']?.toString() ?? '',
            'engineMode': m['engine_mode']?.toString() ?? 'hybrid_rag',
            'latencyMs': m['latency_ms'] ?? 0,
          });
          pendingQ = '';
        }
      }

      final firstEx = exchanges.isNotEmpty ? exchanges.first : null;

      result.add({
        'id': c['id'],
        'category': c['category'] ?? 'استفسار طبي موثق',
        'title': c['title'] ?? 'استفسار طبي',
        'subtitle': c['subtitle'] ?? '',
        'topic': c['subtitle'] ?? c['title'] ?? '',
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
            'title': reply['title']?.toString() ?? 'استفسار طبي',
            'category': reply['category']?.toString() ?? 'استفسار طبي موثق',
            'subtitle': reply['topic']?.toString() ?? reply['subtitle']?.toString() ?? '',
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
          'content': reply['question']?.toString() ?? '',
          'created_at': nowIso,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

      final bulletsList = (reply['bullets'] as List?)?.map((e) => e.toString()).toList() ?? [];
      final answerContent = reply['answerText']?.toString() ?? reply['answerIntro']?.toString() ?? '';
      await txn.insert(
        'messages',
        {
          'id': '${convId}_a_$ts',
          'conversation_id': convId,
          'role': 'assistant',
          'content': answerContent,
          'answer_intro': answerContent,
          'bullets_json': jsonEncode(bulletsList),
          'important_note': reply['importantNote']?.toString() ?? '',
          'footer': reply['footer']?.toString() ?? '',
          'source_citation': reply['source']?.toString() ?? '',
          'engine_mode': reply['engineMode']?.toString() ?? 'hybrid_rag',
          'latency_ms': reply['latencyMs'] is int ? reply['latencyMs'] : 0,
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
    await db.insert('attachments', {
      'id': 'att_${DateTime.now().millisecondsSinceEpoch}',
      'conversation_id': conversationId,
      'file_path': filePath,
      'file_type': 'image_ocr',
      'extracted_text': extractedText,
      'ocr_engine': ocrEngine,
      'created_at': now,
    });
  }

  Future<String?> getSetting(String key) async {
    final db = await database;
    final rows = await db.query('settings', where: 'key = ?', whereArgs: [key], limit: 1);
    if (rows.isEmpty) return null;
    return rows.first['value']?.toString();
  }

  Future<void> setSetting(String key, String value) async {
    final db = await database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert(
      'settings',
      {'key': key, 'value': value, 'updated_at': now},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<String?> getSecurityValue(String key) async {
    final db = await database;
    final rows = await db.query('security_data', where: 'key = ?', whereArgs: [key], limit: 1);
    if (rows.isEmpty) return null;
    return rows.first['value']?.toString();
  }

  Future<void> setSecurityValue(String key, String value) async {
    final db = await database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert(
      'security_data',
      {'key': key, 'value': value, 'updated_at': now},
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
}
