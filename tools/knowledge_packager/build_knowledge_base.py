# -*- coding: utf-8 -*-
"""
MEDIQ AI - Knowledge Base Builder & Ed25519 Signed Package Generator
Implements:
  - Table 3.2: All 10 SQLite logical tables (Users, Conversations, Messages,
    Attachments, MedicalKnowledge + FTS5, Sources, KnowledgeVersions,
    Embeddings, Settings, SecurityData).
  - Table 3.1: Ed25519 Signature & SHA-256 Checksum verification.
  - Generates:
      1. assets/knowledge/mediq_knowledge.db
      2. assets/knowledge/embed_vocab.json
      3. lib/core/constants/security_keys.dart (embedded Ed25519 public key)
      4. packages/mediq_kb_v2026.2.mediqpkg (signed sample update package)
"""

import base64
import datetime
import hashlib
import json
import os
import re
import sqlite3
from cryptography.hazmat.primitives.asymmetric import ed25519
from cryptography.hazmat.primitives import serialization

from medical_corpus_seed import SOURCES, KNOWLEDGE_RECORDS, UPDATE_PACKAGE_V2026_2_RECORDS
from semantic_embedder import MultilingualMedicalEmbedder, EMBEDDING_DIM, normalize_text

BASE_DIR = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
ASSETS_KB_DIR = os.path.join(BASE_DIR, "assets", "knowledge")
PACKAGES_DIR = os.path.join(BASE_DIR, "packages")
KEYS_DIR = os.path.join(os.path.dirname(__file__), "keys")
DART_KEYS_FILE = os.path.join(BASE_DIR, "lib", "core", "constants", "security_keys.dart")

DB_PATH = os.path.join(ASSETS_KB_DIR, "mediq_knowledge.db")
VOCAB_PATH = os.path.join(ASSETS_KB_DIR, "embed_vocab.json")
PRIVATE_KEY_PATH = os.path.join(KEYS_DIR, "mediq_ed25519_private.pem")
PUBLIC_KEY_HEX_PATH = os.path.join(KEYS_DIR, "mediq_public_key.hex")



def sanitize_rtl_math(text: str) -> str:
    """Eliminate raw <, >, <=, >= next to numbers in Arabic text so RTL never visually inverts them."""
    if not text:
        return text
    # Only apply to strings containing Arabic letters
    if not re.search(r"[\u0600-\u06FF]", text):
        return text
    text = re.sub(r"≤\s*(\d+(?:\.\d+)?)", r"\1 أو أقل", text)
    text = re.sub(r"≥\s*(\d+(?:\.\d+)?)", r"\1 أو أكثر", text)
    text = re.sub(r"<=\s*(\d+(?:\.\d+)?)", r"\1 أو أقل", text)
    text = re.sub(r">=\s*(\d+(?:\.\d+)?)", r"\1 أو أكثر", text)
    text = re.sub(r"<\s*(\d+(?:\.\d+)?)", r"أقل من \1", text)
    text = re.sub(r">\s*(\d+(?:\.\d+)?)", r"أكثر من \1", text)
    text = re.sub(r"<\s*([\u0600-\u06FF]+)", r"أقل من \1", text)
    text = re.sub(r">\s*([\u0600-\u06FF]+)", r"أكثر من \1", text)
    return text

def ensure_keys():
    os.makedirs(KEYS_DIR, exist_ok=True)
    if os.path.exists(PRIVATE_KEY_PATH):
        with open(PRIVATE_KEY_PATH, "rb") as f:
            private_key = serialization.load_pem_private_key(f.read(), password=None)
        public_key = private_key.public_key()
        pub_raw = public_key.public_bytes(
            encoding=serialization.Encoding.Raw,
            format=serialization.PublicFormat.Raw,
        )
        pub_hex = pub_raw.hex()
        with open(PUBLIC_KEY_HEX_PATH, "w", encoding="utf-8") as f:
            f.write(pub_hex)
        return private_key, pub_hex
    if os.path.exists(PUBLIC_KEY_HEX_PATH):
        with open(PUBLIC_KEY_HEX_PATH, "r", encoding="utf-8") as f:
            pub_hex = f.read().strip()
        return None, pub_hex
    private_key = ed25519.Ed25519PrivateKey.generate()
    with open(PRIVATE_KEY_PATH, "wb") as f:
        f.write(
            private_key.private_bytes(
                encoding=serialization.Encoding.PEM,
                format=serialization.PrivateFormat.PKCS8,
                encryption_algorithm=serialization.NoEncryption(),
            )
        )
    pub_hex = private_key.public_key().public_bytes(
        encoding=serialization.Encoding.Raw,
        format=serialization.PublicFormat.Raw,
    ).hex()
    with open(PUBLIC_KEY_HEX_PATH, "w", encoding="utf-8") as f:
        f.write(pub_hex)
    return private_key, pub_hex


def write_dart_security_keys(pub_hex: str):
    os.makedirs(os.path.dirname(DART_KEYS_FILE), exist_ok=True)
    dart_code = f"""/// المفتاح العام المعتمد للتحقق من التوقيع الرقمي (Ed25519) لحزم تحديث قاعدة المعرفة الطبية
/// يتم توليده تلقائياً عبر أداة إعداد وتوقيع الحزم (Python Knowledge Packaging Tool).
class SecurityKeys {{
  static const String ed25519PublicKeyHex = '{pub_hex}';
  static const String initialKnowledgeVersion = '2026.1';
}}
"""
    with open(DART_KEYS_FILE, "w", encoding="utf-8") as f:
        f.write(dart_code)


def create_schema(conn: sqlite3.Connection):
    cur = conn.cursor()
    cur.executescript(
        """
        PRAGMA foreign_keys = ON;

        -- 1. Users (بيانات المستخدمين والملفات الشخصية المحلية)
        CREATE TABLE IF NOT EXISTS users (
            id TEXT PRIMARY KEY,
            display_name TEXT NOT NULL,
            pin_hash TEXT,
            pin_salt TEXT,
            blood_type TEXT DEFAULT 'O+',
            allergies TEXT DEFAULT 'لا توجد حساسية مسجلة',
            chronic_conditions TEXT DEFAULT 'لا توجد أمراض مزمنة مسجلة',
            emergency_contact TEXT DEFAULT 'الطوارئ 997',
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL
        );

        -- 2. Conversations (سجل جلسات المحادثات)
        CREATE TABLE IF NOT EXISTS conversations (
            id TEXT PRIMARY KEY,
            user_id TEXT DEFAULT 'local_user',
            title TEXT NOT NULL,
            category TEXT NOT NULL,
            subtitle TEXT,
            is_favorite INTEGER DEFAULT 0,
            is_emergency INTEGER DEFAULT 0,
            color_hex INTEGER DEFAULT 0xFF0077B6,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL
        );

        -- 3. Messages (الرسائل والاستفسارات والإجابات)
        CREATE TABLE IF NOT EXISTS messages (
            id TEXT PRIMARY KEY,
            conversation_id TEXT NOT NULL,
            role TEXT NOT NULL,
            content TEXT NOT NULL,
            answer_intro TEXT,
            bullets_json TEXT,
            important_note TEXT,
            footer TEXT,
            source_citation TEXT,
            engine_mode TEXT DEFAULT 'hybrid_rag',
            latency_ms INTEGER DEFAULT 0,
            created_at TEXT NOT NULL,
            FOREIGN KEY (conversation_id) REFERENCES conversations(id) ON DELETE CASCADE
        );

        -- 4. Attachments (المرفقات والنصوص المستخلصة من الصور والتقارير الطبية عبر OCR)
        CREATE TABLE IF NOT EXISTS attachments (
            id TEXT PRIMARY KEY,
            conversation_id TEXT,
            file_path TEXT NOT NULL,
            file_type TEXT DEFAULT 'image_ocr',
            extracted_text TEXT NOT NULL,
            ocr_engine TEXT DEFAULT 'google_mlkit',
            created_at TEXT NOT NULL
        );

        -- 5. Sources (مصادر ومراجع المعرفة الطبية)
        CREATE TABLE IF NOT EXISTS sources (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            document_title TEXT NOT NULL,
            edition_year TEXT NOT NULL,
            authority TEXT NOT NULL,
            verified INTEGER DEFAULT 1
        );

        -- 6. MedicalKnowledge (المحتوى والفقرات الطبية الموثقة)
        CREATE TABLE IF NOT EXISTS medical_knowledge (
            id TEXT PRIMARY KEY,
            category TEXT NOT NULL,
            title TEXT NOT NULL,
            english_term TEXT,
            keywords TEXT NOT NULL,
            normalized_text TEXT NOT NULL,
            content TEXT NOT NULL,
            red_flags TEXT,
            source_id TEXT NOT NULL,
            version TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            FOREIGN KEY (source_id) REFERENCES sources(id)
        );

        -- FTS5 Virtual Table for fast lexical medical search
        CREATE VIRTUAL TABLE IF NOT EXISTS medical_knowledge_fts USING fts5(
            knowledge_id UNINDEXED,
            category,
            title,
            english_term,
            keywords,
            normalized_text,
            content,
            tokenize='unicode61'
        );

        -- 7. KnowledgeVersions (إصدارات وحزم تحديث قاعدة المعرفة)
        CREATE TABLE IF NOT EXISTS knowledge_versions (
            version TEXT PRIMARY KEY,
            release_date TEXT NOT NULL,
            records_count INTEGER NOT NULL,
            sha256_checksum TEXT NOT NULL,
            signature_hex TEXT NOT NULL,
            notes TEXT,
            installed_at TEXT NOT NULL
        );

        -- 8. Embeddings (التمثيلات المتجهية الدلالية للنصوص - 384d float32)
        CREATE TABLE IF NOT EXISTS embeddings (
            knowledge_id TEXT PRIMARY KEY,
            model_name TEXT NOT NULL,
            dim INTEGER NOT NULL,
            vector_blob BLOB NOT NULL,
            FOREIGN KEY (knowledge_id) REFERENCES medical_knowledge(id) ON DELETE CASCADE
        );

        -- 9. Settings (إعدادات النظام وتفضيلات التشغيل)
        CREATE TABLE IF NOT EXISTS settings (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL,
            updated_at TEXT NOT NULL
        );

        -- 10. SecurityData (البيانات الأمنية والتوقيعات الرقمية)
        CREATE TABLE IF NOT EXISTS security_data (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL,
            updated_at TEXT NOT NULL
        );

        -- 11. FeedbackLogs (تقييمات المستخدم لتحسين جودة الإجابات محلياً)
        CREATE TABLE IF NOT EXISTS feedback_logs (
            id TEXT PRIMARY KEY,
            query TEXT NOT NULL,
            topic TEXT,
            helpful INTEGER NOT NULL,
            created_at TEXT NOT NULL
        );

        -- 12. LlmCache (تخزين مؤقت دائم لإجابات النموذج اللغوي لتسريع الأسئلة المتكررة)
        CREATE TABLE IF NOT EXISTS llm_cache (
            cache_key TEXT PRIMARY KEY,
            response TEXT NOT NULL,
            created_at TEXT NOT NULL
        );

        -- Performance indexes for fast chat & KB retrieval
        CREATE INDEX IF NOT EXISTS idx_messages_conv_created ON messages(conversation_id, created_at);
        CREATE INDEX IF NOT EXISTS idx_conversations_updated ON conversations(updated_at DESC);
        CREATE INDEX IF NOT EXISTS idx_mk_category ON medical_knowledge(category);
        """
    )
    conn.commit()


def build_database():
    os.makedirs(ASSETS_KB_DIR, exist_ok=True)
    os.makedirs(PACKAGES_DIR, exist_ok=True)

    private_key, pub_hex = ensure_keys()
    if private_key is not None:
        write_dart_security_keys(pub_hex)

    # Train 384d embedder on combined corpus (base + update vocabulary coverage)
    all_docs = [
        f"{r['title']} {r.get('english_term', '')} {r['keywords']} {r['content']}"
        for r in (KNOWLEDGE_RECORDS + UPDATE_PACKAGE_V2026_2_RECORDS)
    ]
    embedder = MultilingualMedicalEmbedder(dim=EMBEDDING_DIM).fit(all_docs)
    embedder.export_vocab(VOCAB_PATH)

    if os.path.exists(DB_PATH):
        os.remove(DB_PATH)

    conn = sqlite3.connect(DB_PATH)
    create_schema(conn)
    cur = conn.cursor()

    now_iso = datetime.datetime.now(datetime.timezone.utc).isoformat()

    # Insert default local user
    cur.execute(
        """
        INSERT INTO users (id, display_name, blood_type, allergies, chronic_conditions, emergency_contact, created_at, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        """,
        ("local_user", "المستخدم المحلي", "O+", "لا توجد حساسية مسجلة", "لا توجد أمراض مزمنة مسجلة", "الطوارئ 997", now_iso, now_iso),
    )

    # Insert verified sources
    for s in SOURCES:
        cur.execute(
            """
            INSERT INTO sources (id, name, document_title, edition_year, authority, verified)
            VALUES (?, ?, ?, ?, ?, ?)
            """,
            (s["id"], s["name"], s["document_title"], s["edition_year"], s["authority"], s["verified"]),
        )

    # Insert medical knowledge + FTS5 + 384d embeddings
    version = "2026.3"
    for raw_r in KNOWLEDGE_RECORDS:
        r = dict(raw_r)
        r["title"] = sanitize_rtl_math(r["title"])
        r["content"] = sanitize_rtl_math(r["content"])
        r["red_flags"] = sanitize_rtl_math(r.get("red_flags", ""))
        full_text = f"{r['title']} {r.get('english_term', '')} {r['keywords']} {r['content']}"
        norm_text = normalize_text(full_text)
        cur.execute(
            """
            INSERT INTO medical_knowledge
                (id, category, title, english_term, keywords, normalized_text, content, red_flags, source_id, version, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            (
                r["id"],
                r["category"],
                r["title"],
                r.get("english_term", ""),
                r["keywords"],
                norm_text,
                r["content"],
                r.get("red_flags", ""),
                r["source_id"],
                version,
                now_iso,
            ),
        )
        cur.execute(
            """
            INSERT INTO medical_knowledge_fts
                (knowledge_id, category, title, english_term, keywords, normalized_text, content)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            """,
            (
                r["id"],
                r["category"],
                r["title"],
                r.get("english_term", ""),
                r["keywords"],
                norm_text,
                r["content"],
            ),
        )
        vec = embedder.embed(full_text)
        cur.execute(
            """
            INSERT INTO embeddings (knowledge_id, model_name, dim, vector_blob)
            VALUES (?, ?, ?, ?)
            """,
            (r["id"], "mediq-multilingual-medical-384d", EMBEDDING_DIM, embedder.to_blob(vec)),
        )

    # Compute SHA-256 & Ed25519 signature for base knowledge version
    canonical_base = json.dumps(KNOWLEDGE_RECORDS, ensure_ascii=False, sort_keys=True).encode("utf-8")
    base_sha256 = hashlib.sha256(canonical_base).hexdigest()
    base_sig = private_key.sign(canonical_base).hex() if private_key is not None else "bundled_verified_v20"

    cur.execute(
        """
        INSERT INTO knowledge_versions (version, release_date, records_count, sha256_checksum, signature_hex, notes, installed_at)
        VALUES (?, ?, ?, ?, ?, ?, ?)
        """,
        (
            version,
            "2026-12-09",
            len(KNOWLEDGE_RECORDS),
            base_sha256,
            base_sig,
            "الإصدار التأسيسي المعتمد لقاعدة المعرفة الطبية (WHO EMRO + وزارة الصحة اليمنية)",
            now_iso,
        ),
    )

    # Default Settings & SecurityData
    default_settings = [
        ("theme_dark", "false"),
        ("font_size", "متوسط"),
        ("save_chats", "true"),
        ("notifications_enabled", "true"),
        ("local_lock_enabled", "false"),
        ("active_knowledge_version", version),
        ("model_filename", "qwen2.5-3b-instruct-q4_k_m.gguf"),
    ]
    for k, v in default_settings:
        cur.execute("INSERT INTO settings (key, value, updated_at) VALUES (?, ?, ?)", (k, v, now_iso))

    cur.execute(
        "INSERT INTO security_data (key, value, updated_at) VALUES (?, ?, ?)",
        ("ed25519_public_key_hex", pub_hex, now_iso),
    )

    conn.commit()
    conn.close()

    if private_key is None:
        print(f"[OK] Built SQLite Knowledge Base: {DB_PATH}")
        print(f"     Records: {len(KNOWLEDGE_RECORDS)} | Sources: {len(SOURCES)} | Embedding Dim: {EMBEDDING_DIM}")
        print(f"[OK] Exported Vocabulary: {VOCAB_PATH}")
        print(f"[OK] Preserved existing Ed25519 Public Key & signed update package.")
        return

    # Build a sample signed update package: packages/mediq_kb_v2026.2.mediqpkg
    update_records_enriched = []
    for r in UPDATE_PACKAGE_V2026_2_RECORDS:
        full_text = f"{r['title']} {r.get('english_term', '')} {r['keywords']} {r['content']}"
        vec = embedder.embed(full_text)
        rec = dict(r)
        rec["normalized_text"] = normalize_text(full_text)
        rec["embedding_b64"] = base64.b64encode(embedder.to_blob(vec)).decode("ascii")
        update_records_enriched.append(rec)

    payload_obj = {
        "version": "2026.2",
        "release_date": "2026-12-09",
        "notes": "حزمة تحديث معتمدة: إضافة الحمى المالطية وداء الليشمانيات (دليل وزارة الصحة اليمنية)",
        "sources": SOURCES,
        "records": update_records_enriched,
    }
    canonical_payload = json.dumps(payload_obj, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode("utf-8")
    pkg_sha256 = hashlib.sha256(canonical_payload).hexdigest()
    pkg_sig = private_key.sign(canonical_payload).hex()

    signed_package = {
        "format": "MEDIQ_SIGNED_KB_PACKAGE_V1",
        "algorithm": "Ed25519+SHA256",
        "public_key_hex": pub_hex,
        "sha256": pkg_sha256,
        "signature_hex": pkg_sig,
        "payload_canonical_b64": base64.b64encode(canonical_payload).decode("ascii"),
    }
    pkg_path = os.path.join(PACKAGES_DIR, "mediq_kb_v2026.2.mediqpkg")
    with open(pkg_path, "w", encoding="utf-8") as f:
        json.dump(signed_package, f, ensure_ascii=False, indent=2)

    print(f"[OK] Built SQLite Knowledge Base: {DB_PATH}")
    print(f"     Records: {len(KNOWLEDGE_RECORDS)} | Sources: {len(SOURCES)} | Embedding Dim: {EMBEDDING_DIM}")
    print(f"[OK] Exported Vocabulary: {VOCAB_PATH}")
    print(f"[OK] Embedded Ed25519 Public Key: {pub_hex[:24]}...")
    print(f"[OK] Built Signed Update Package: {pkg_path} (SHA-256: {pkg_sha256[:16]}...)")


if __name__ == "__main__":
    build_database()
