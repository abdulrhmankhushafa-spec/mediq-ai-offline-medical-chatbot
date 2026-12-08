# MEDIQ AI — المساعد الطبي الذكي المحلي دون إنترنت

**تصميم وتطوير نظام محادثة طبي ذكي يعمل دون اتصال بالإنترنت مع قاعدة معرفة موثقة وقابلة للتحديث المستقل**  
*Design and Development of an Offline Intelligent Medical Chatbot with a Verified and Independently Updatable Knowledge Base*

بحث تخرج مقدم إلى قسم تقنية المعلومات — كلية الهندسة وتقنية المعلومات — **جامعة السعيدة** (2026–2027)  
إشراف: **د. صالح العمدي**

---

## المعمارية والمكونات المنفذة وفق خطة المشروع

| المكون | التنفيذ البرمجي في المستودع |
|---|---|
| **الواجهة وتجربة المستخدم (Flutter + MVVM)** | `lib/screens/`, `lib/widgets/`, `lib/controllers/app_controller.dart` |
| **النموذج اللغوي المحلي (Qwen2.5-3B 4-bit GGUF)** | `lib/services/local_llm_service.dart` عبر `llama.cpp` (`llama_flutter_android`) مع **التعرف التلقائي** على `qwen2.5-3b-instruct-q4_k_m.gguf` في مجلد التنزيلات (`Download`) |
| **قاعدة البيانات المحلية (10 جداول — جدول 3.2)** | `lib/data/database/mediq_database.dart` (`users`, `conversations`, `messages`, `attachments`, `medical_knowledge`, `medical_knowledge_fts`, `sources`, `knowledge_versions`, `embeddings`, `settings`, `security_data`) |
| **البحث الهجين (FTS5 + 384d Embeddings + RRF)** | `lib/services/semantic_embedder_service.dart` و `lib/services/hybrid_rag_engine.dart` |
| **طبقة الأمان والسلامة الطبية (الفصل 3.6.5)** | `lib/services/medical_safety_layer.dart` (رصد الأعراض الطارئة Red Flags، منع التشخيص والوصفات الفردية، الاعتذار المنهجي، وتنقيح المخرجات) |
| **قراءة التقارير الطبية المصورة (OCR)** | `lib/services/ocr_service.dart` (Google ML Kit لأندرويد + Tesseract لسطح المكتب + حفظ في جدول `attachments`) |
| **تحديث قاعدة المعرفة الموقّع رقمياً (Ed25519 + SHA-256)** | `lib/services/knowledge_update_service.dart` + أداة بايثون في `tools/knowledge_packager/` |
| **المصادقة المحلية المشفرة (الفصل 3.6.1)** | `lib/services/local_auth_service.dart` (تجزئة Salted SHA-256) |

## كيفية تشغيل النموذج اللغوي تلقائياً على الهاتف
1. حمّل ملف التطبيق `app-release.apk` من صفحة **Releases** أو **Actions** في هذا المستودع وثبّته على هاتفك.
2. تأكد من وجود ملف النموذج بالاسم الدقيق:
   ```
   /storage/emulated/0/Download/qwen2.5-3b-instruct-q4_k_m.gguf
   ```
3. عند فتح التطبيق ومنح صلاحية الوصول للملفات، يتعرف التطبيق تلقائياً على النموذج ويحمّله للعمل المحلي الكامل دون إنترنت.
4. لاختبار التحديث الموثق لقاعدة المعرفة، حمّل الحزمة الموقّعة `packages/mediq_kb_v2026.2.mediqpkg` واخترها من **الإعدادات ← تثبيت حزمة تحديث موقعة (.mediqpkg)**.

## إعادة بناء قاعدة المعرفة عبر أداة بايثون
```bash
pip install numpy cryptography
python3 tools/knowledge_packager/build_knowledge_base.py
python3 tools/knowledge_packager/verify_package.py packages/mediq_kb_v2026.2.mediqpkg tools/knowledge_packager/keys/mediq_public_key.hex
```
