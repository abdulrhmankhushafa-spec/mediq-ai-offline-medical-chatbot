import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_common_ffi.dart';

/// مدير قاعدة البيانات المحلية (SQLite 3 + FTS5 + 384d Embeddings)
/// ينفذ جميع الكيانات العشرة الموضحة في جدول (3.2) من خطة البحث:
/// Users, Conversations, Messages, Attachments, MedicalKnowledge,
/// Sources, KnowledgeVersions, Embeddings, Settings, SecurityData.
class MediqDatabase {
  MediqDatabase._();
  static final MediqDatabase instance = MediqDatabase._();

  Database? _db;
  static const String _dbFileName = 'mediq_knowledge.db';

  Future<Database> get database async {
    if (_db != null && _db!.isOpen) return _db!;
    _db = await _initDatabase();
    return _db!;
  }

  Future<Database> _initDatabase() async {
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }

    final dir = await getApplicationDocumentsDirectory();
    final dbPath = p.join(dir.path, _dbFileName);

    if (!await File(dbPath).exists()) {
      final data = await rootBundle.load('assets/knowledge/$_dbFileName');
      final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      await File(dbPath).writeAsBytes(bytes, flush: true);
    }

    return openDatabase(dbPath, version: 1);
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

  /// البحث النصي الكامل عبر SQLite FTS5
  Future<List<Map<String, dynamic>>> searchFts5(String normalizedQuery, {int limit = 15}) async {
    final db = await database;
    final tokens = normalizedQuery
        .split(RegExp(r'\s+'))
        .where((t) => t.length >= 2)
        .map((t) => t.replaceAll(RegExp(r'["*():^]'), ''))
        .where((t) => t.isNotEmpty)
        .take(8)
        .toList();

    if (tokens.isEmpty) return [];

    // Prefix OR query for high recall on Arabic & English medical terms
    final ftsMatch = tokens.map((t) => '"$t"*').join(' OR ');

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
      // Safe fallback using LIKE if FTS syntax encounters edge characters
      final likePattern = '%${tokens.first}%';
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

  /// استرجاع جميع المتجهات الدلالية (384d float32) مع بياناتها الوصفية للبحث الدلالي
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

  // ==================== Conversations & Messages ====================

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
      String question = '';
      Map<String, dynamic>? assistantMsg;
      for (final m in msgs) {
        if (m['role'] == 'user' && question.isEmpty) {
          question = m['content']?.toString() ?? '';
        } else if (m['role'] == 'assistant') {
          assistantMsg = m;
        }
      }

      List<String> bullets = [];
      if (assistantMsg != null && assistantMsg['bullets_json'] != null) {
        try {
          final decoded = jsonDecode(assistantMsg['bullets_json'].toString());
          if (decoded is List) {
            bullets = decoded.map((e) => e.toString()).toList();
          }
        } catch (_) {}
      }

      result.add({
        'id': c['id'],
        'category': c['category'] ?? 'استفسار طبي موثق',
        'title': c['title'] ?? 'استفسار طبي',
        'subtitle': c['subtitle'] ?? '',
        'time': _formatRelativeTime(c['updated_at']?.toString()),
        'color': c['color_hex'] ?? 0xFF0077B6,
        'isFavorite': (c['is_favorite'] ?? 0) == 1,
        'isEmergency': (c['is_emergency'] ?? 0) == 1,
        'source': assistantMsg?['source_citation'] ?? 'المراجع الطبية المعتمدة',
        'question': question,
        'answerIntro': assistantMsg?['answer_intro'] ?? assistantMsg?['content'] ?? '',
        'bullets': bullets,
        'importantNote': assistantMsg?['important_note'] ?? '',
        'footer': assistantMsg?['footer'] ?? '',
        'engineMode': assistantMsg?['engine_mode'] ?? 'hybrid_rag',
        'latencyMs': assistantMsg?['latency_ms'] ?? 0,
      });
    }
    return result;
  }

  Future<void> saveConversationExchange(Map<String, dynamic> reply) async {
    final db = await database;
    final now = DateTime.now().toUtc().toIso8601String();
    final convId = reply['id']?.toString() ?? 'chat_${DateTime.now().millisecondsSinceEpoch}';

    await db.transaction((txn) async {
      await txn.insert(
        'conversations',
        {
          'id': convId,
          'user_id': 'local_user',
          'title': reply['title']?.toString() ?? 'استفسار طبي',
          'category': reply['category']?.toString() ?? 'استفسار طبي موثق',
          'subtitle': reply['subtitle']?.toString() ?? '',
          'is_favorite': (reply['isFavorite'] == true) ? 1 : 0,
          'is_emergency': (reply['isEmergency'] == true) ? 1 : 0,
          'color_hex': reply['color'] is int ? reply['color'] : 0xFF0077B6,
          'created_at': now,
          'updated_at': now,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

      await txn.insert(
        'messages',
        {
          'id': '${convId}_u',
          'conversation_id': convId,
          'role': 'user',
          'content': reply['question']?.toString() ?? '',
          'created_at': now,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

      final bulletsList = (reply['bullets'] as List?)?.map((e) => e.toString()).toList() ?? [];
      await txn.insert(
        'messages',
        {
          'id': '${convId}_a',
          'conversation_id': convId,
          'role': 'assistant',
          'content': reply['answerIntro']?.toString() ?? '',
          'answer_intro': reply['answerIntro']?.toString() ?? '',
          'bullets_json': jsonEncode(bulletsList),
          'important_note': reply['importantNote']?.toString() ?? '',
          'footer': reply['footer']?.toString() ?? '',
          'source_citation': reply['source']?.toString() ?? '',
          'engine_mode': reply['engineMode']?.toString() ?? 'hybrid_rag',
          'latency_ms': reply['latencyMs'] is int ? reply['latencyMs'] : 0,
          'created_at': now,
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

  // ==================== OCR Attachments ====================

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

  // ==================== Settings & SecurityData ====================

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

  // ==================== Signed Knowledge Update Merger ====================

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
