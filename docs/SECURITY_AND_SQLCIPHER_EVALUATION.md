# MEDIQ AI v4.0.0 — تقييم التشفير وإمكانية اعتماد SQLCipher

## 1. الوضع الأمني المنفّذ حالياً (v4.0.0 Hardened)
- **تشفير البيانات الحساسة في SQLite عند السكون:** جميع السجلات الحساسة (`longitudinal_health_record_v4`, `health_profile`, `extended_health_profile`, `meds_list`, `vitals_log`, `privacy_permissions_and_audit_v4`, `monitoring_readings`, `managed_medications`, `medication_dose_logs`, `lab_trends`, وجدول `security_data`) مشفرة بـ **AES-256-GCM** مع AAD (`MEDIQ_DB_AESGCM_V2:`).
- **تشفير النسخ الاحتياطية:** **AES-256-GCM** + **PBKDF2-HMAC-SHA256** (100,000 تكرار) مع ملح عشوائي (128-bit) وNonce عشوائي (96-bit) وربط AAD برأس النسخة (`MEDIQ_ENC_V2_AESGCM:`)، مع ترحيل آمن متوافق عكسياً من `MEDIQ_ENC_V1:` عبر `migrateLegacyBackupToAesGcm`.
- **عزل المفاتيح:**
  - **Android:** ربط أصلي بـ `AndroidKeyStore` داخل `android_config/MainActivity.kt` (تغليف مفتاح AES-256-GCM في العتاد وتخزين النسخة المغلفة فقط في `noBackupFilesDir/mediq_keystore_vault/` معزولاً تماماً عن `mediq_knowledge.db`).
  - **Windows:** تغليف عبر **Windows DPAPI** (`DataProtectionScope::CurrentUser`) تحت `%LOCALAPPDATA%\MEDIQ_AI\vault\master_v4.dpapi` (معزول عن مجلد `Documents\mediq_knowledge.db`).
- **حماية WAL وSHM والملفات المؤقتة:**
  - `PRAGMA secure_delete = ON;` (تصفير الصفحات المحذوفة)
  - `PRAGMA temp_store = MEMORY;` (منع إنشاء ملفات مؤقتة حساسة على القرص)
  - `PRAGMA wal_checkpoint(TRUNCATE);` عند القفل التلقائي لإفراغ `.db-wal` / `.db-shm`.

## 2. تقييم SQLCipher الكامل مقابل البنية الحالية
| المعيار | البنية الحالية (`sqflite` + `sqflite_common_ffi` + AES-256-GCM) | استبدال مباشر بـ `sqflite_sqlcipher` |
| --- | --- | --- |
| **توافق Windows Desktop** | يعمل مباشرةً عبر `sqflite_common_ffi` بدون بناء DLL مخصص | غير مدعوم في `sqflite_sqlcipher` (Android/iOS فقط) ويكسر بناء Windows |
| **FTS5 + 384d Embeddings (659 سجلاً)** | يعمل بكامل السرعة مع الملف المدمج `assets/knowledge/mediq_knowledge.db` | يتطلب إعادة تعبئة قاعدة المعرفة العامة أو فصلها عن بيانات المستخدم |
| **فهارس وجداول المحادثات** | الحقول الحساسة مشفرة؛ جدول المحادثات النصية لم يُشفَّر على مستوى الصفحات بعد | تشفير كامل على مستوى الصفحات (Page-Level Encryption) |

## 3. التوصية الهندسية للإصدار المستقبلي (v4.1+)
الطريقة الآمنة الوحيدة لاعتماد **SQLCipher** دون كسر FTS5 أو بناء Windows هي **فصل قواعد البيانات إلى قاعدتين**:
1. `mediq_knowledge.db` (للقراءة فقط — تحتوي 659 سجلاً طبياً عاماً + FTS5 + 384d Embeddings + توقيع Ed25519).
2. `mediq_user_private.db` (مشفرة بـ SQLCipher على Android و`sqlite3mc` على Windows — تحتوي المحادثات والسجل الصحي والملف الشخصي فقط، مع Migration آمن يحافظ على كل المحادثات).
