# MEDIQ AI — Offline-First Clinical Intelligence Platform (v4.0.0+40 / v4.2 Audit-Hardened)

**MEDIQ AI** is an offline-first Arabic/English medical education and clinical decision-support platform built with **Flutter & Dart** for **Android** and **Windows**. It combines a cryptographically signed local medical knowledge base (**659 verified records**, **659 384-d semantic embeddings**, **659 FTS5 entries**, version `2026.3`), an independent clinical triage and safety pipeline, deterministic medical calculators, and local GGUF LLM inference — with **zero cloud dependency** and **zero internet requirement** at runtime.

> **Clinical Scope & Regulatory Notice:** MEDIQ AI is an educational and clinical decision-support tool, **not** an autonomous diagnostic or prescribing medical device. See [`docs/CLINICAL_GOVERNANCE_AND_REGULATORY_SCOPE.md`](docs/CLINICAL_GOVERNANCE_AND_REGULATORY_SCOPE.md).

---

## Core Architecture (v4.0.0 → v4.2)

### 1. Clinical Intelligence Orchestrator & Safety Pipeline
- **Central Orchestrator (`ClinicalIntelligenceOrchestrator`)**:
  - `planTurn()` analyzes Arabic/English queries (including dialects & typos via `ArabicMedicalIntelligenceService`), classifies medical specialty, enforces prompt-injection / data-leakage / excessive-agency defenses, runs independent emergency triage (`ClinicalTriageEngine`) **before** any LLM call, detects missing clinical context (`ClinicalMissingInformationEngine`), and routes deterministic calculations to `MedicalCalculatorEngine`.
  - `finalizeResponse()` executes **live inside `MedicalRagService`** on the response path, running **claim-level evidence verification (`ClaimLevelEvidenceEngine`)** followed by **`MedicalResponseGuard.inspectBeforeDisplay`** so unsupported treatment recommendations, fabricated references, or clinical contradictions are blocked before display.
- **Independent Emergency Triage (`ClinicalTriageEngine`)**:
  - Evaluates red-flag symptoms (including compound Arabic phrases like `"لدي مغص ووجع في الراس والصدر"`, cardiac, stroke, respiratory, anaphylaxis, obstetric, pediatric, and vital-sign emergencies) with negated-clause filtering (`"بدون ألم في الصدر"`). Emergency escalation **never** waits for the local LLM.
- **Deterministic Medical Calculators (`MedicalCalculatorEngine`)**:
  - Runs outside the LLM for exact numerical formulas: BMI, BSA (Mosteller), Cockcroft-Gault CrCl (supporting `mg/dL` and `µmol/L`), Pediatric weight-based dosing (`mg` & `mL/dose`), MAP, Albumin-corrected Calcium, Figge albumin-corrected Anion Gap, and WHO low-osmolarity ORS hydration volume.

### 2. Local Verified Medical Knowledge Base (`assets/knowledge/mediq_knowledge.db`)
- **Records**: `659` curated medical records across `5` registered authoritative sources (`0` missing sources).
- **Hybrid Retrieval**: SQLite **FTS5** (`659` indexed rows) + **384-dimensional** semantic embeddings (`659` vectors) + Arabic normalization & synonym expansion.
- **KB Version & Cryptographic Integrity**: Active bundled version `2026.3`, verified via **SHA-256 + Ed25519** pinned public key (`KnowledgeUpdateService`), with downgrade protection, pre-update package preview (`previewPackageFromFile`), automatic pre-update SQLite backup + rollback on error, and safe sync that never auto-deletes approved records.
  - *Note on `packages/mediq_kb_v2026.2.mediqpkg`*: Included as a signed older test fixture (`2026.2` < `2026.3`) to verify Ed25519 signature verification and downgrade-rejection behavior.

### 3. Local Offline LLM Engine (`LocalLlmService` & `ModelManagerService`)
- **Default Model**: **Qwen 2.5 3B Instruct** (`Q4_K_M` GGUF) — preserved as the default clinical reasoning model.
- **Optional Comparison Model**: **Qwen3 1.7B** (`Q4_K_M` GGUF) — available for lightweight devices and benchmarking.
- **Runtime Backends**:
  - **Android**: `llama_flutter_android: ^0.2.6` with GGUF magic-header validation, SAF file-picker permission handling, and automatic fallback to KB-only mode if no model is loaded.
  - **Windows**: Persistent local `llama-server.exe` / `llama-cli.exe` inference engine.

### 4. Local Security, Encryption & Patient Privacy
- **Isolated Key Vault (`LocalKeyVaultService`)**:
  - Uses **Android Keystore** (`MethodChannel`) on Android and **Windows DPAPI (CurrentUser)** on Windows.
  - **No Plaintext Key Fallback**: Never writes raw Base64 encryption keys to disk; if OS key protection is unavailable, falls back to an ephemeral in-RAM key (`KeyProtectionMode.ephemeralSessionOnly`) with an explicit `securityWarningAr`.
- **At-Rest Field Encryption (`MediqDatabase`)**:
  - Sensitive user tables (`settings` health records, `conversations.title/subtitle`, `messages.content/answer_intro/important_note/extra_json`, `attachments.extracted_text`, and `feedback_logs`) are encrypted with **AES-256-GCM** while maintaining transparent backward-compatible reads for legacy plaintext rows and preserving full FTS5/embedding performance on the public KB.
- **Encrypted Backups & Interoperability**:
  - Password-protected AES-256-GCM encrypted backup/restore (`EncryptedBackupService`) and offline **HL7 FHIR R4 Bundle** export/import (`FhirInteropService`).
  - **System Health & PII-Redacted Diagnostics (`SystemHealthCenterService` & `SystemHealthScreen`)** accessible directly from Settings.

---

## Building & Running

### Prerequisites
- Flutter SDK (`>= 3.24.0`, Dart `>= 3.5.0`)
- **Android**: Android SDK + NDK (API 24+ / `arm64-v8a`)
- **Windows**: Visual Studio 2022 with Desktop Development with C++

### Local Commands
```bash
# Install dependencies
flutter pub get

# Run static analysis
flutter analyze --no-fatal-infos --no-fatal-warnings

# Run full automated test suite
flutter test

# Build Android Release APK
flutter build apk --release

# Build Windows Release executable
flutter build windows --release
```

### Continuous Integration (GitHub Actions)
Automated workflows under `.github/workflows/` run `flutter analyze`, `flutter test`, knowledge-base integrity verification, and Android/Windows release builds on push to `main`.

---

## Verification & Honesty Status
- **Automated Verification**: Static analysis (`flutter analyze`) and unit/integration tests (`flutter test`, including `test/v41_clinical_intelligence_upgrade_test.dart`, `test/v42_product_excellence_test.dart`, and `test/v42_clinical_integration_audit_test.dart`) must be executed in CI / Flutter SDK environment before any release is marked verified.
- **Clinical Governance**: Automated tests verify engineering safety rules, triage recall, deterministic calculations, claim blocking, and encryption integrity — they do **not** substitute for independent clinical peer review of medical content (including the `11` records currently flagged with empty `red_flags` in `KbCoverageAuditService`).
