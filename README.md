# MEDIQ AI v2.5.0 — المساعد الطبي الذكي المحلي دون إنترنت

**تصميم وتطوير نظام محادثة طبي ذكي يعمل دون اتصال بالإنترنت مع قاعدة معرفة موثقة وقابلة للتحديث المستقل**  
*Design and Development of an Offline Intelligent Medical Chatbot with a Verified and Independently Updatable Knowledge Base*

بحث تخرج مقدم إلى قسم تقنية المعلومات — كلية الهندسة وتقنية المعلومات — **جامعة السعيدة** (2026–2027)  
إشراف: **د. صالح العمدي**

## المعمارية والمكونات الفعلية (الإصدار `2.5.0+25` — قاعدة المعرفة `2026.3`)

| المكون | التنفيذ البرمجي في المستودع |
|---|---|
| **الواجهة وتجربة المستخدم (Flutter + MVVM)** | `lib/screens/`, `lib/widgets/`, `lib/controllers/app_controller.dart` |
| **النموذج اللغوي المحلي (Android + Windows)** | `lib/services/local_llm_service.dart`: تشغيل فعلي على Android عبر `llama_flutter_android` وعلى Windows عبر `llama-cli.exe` (`Process.start`) مع 3 أوضاع تشغيل (`Economy` / `Balanced` / `Advanced`)، إعدادات Qwen2.5 3B (`temp 0.2`, `top_p 0.85`, `repeat_penalty 1.1`, `ctx 4096`)، قياس `TTFT` و`tok/s`، وتحرير تلقائي للذاكرة عند ضغط الرام |
| **قاعدة البيانات المحلية (`2026.3` — 659 سجلاً)** | `lib/data/database/mediq_database.dart`: 659 سجلاً طبياً، 659 صف FTS5، 659 متجه 384d، فحص سلامة `PRAGMA quick_check`، ومنع تثبيت إصدارات أقدم مع التحقق من المتجهات والتراجع الآمن (Rollback) |
| **البحث الهجين + Reranker + القاموس الطبي** | `lib/services/hybrid_rag_engine.dart`, `lib/services/semantic_embedder_service.dart`, `lib/core/utils/medical_dictionary.dart`: مصفوفة متجهات مسطحة `Float32List`، إعادة ترتيب سريرية محلية (`rerankChunks`)، قاموس عربي/إنجليزي/صوتي، وتخزين مؤقت ثلاثي الطبقات |
| **نظام الإجابة المعتمدة على الأدلة (Evidence-Grounded RAG)** | `lib/services/evidence_verifier_service.dart` و `lib/services/conversation_context_service.dart`: تقييم كفاية الأدلة، فحص الجرعات غير المدعومة، ذاكرة سياقية طبية منظمة، وحارس تخزين مؤقت آمن يمنع تخزين أسئلة المرضى |
| **طبقة السلامة وتقييم الخطورة (4 مستويات)** | `lib/services/medical_safety_layer.dart` و `lib/services/drug_interaction_service.dart`: تقييم خطورة من 4 مستويات (تثقيفي ← غير طارئ ← عاجل ← طوارئ فورية)، احترام النفي، وتنبيهات التداخلات الدوائية |
| **قراءة التقارير والتحاليل (OCR عربي + إنجليزي)** | `lib/services/ocr_service.dart` و `lib/services/medical_ocr_analyzer.dart`: ML Kit + مسار عربي احتياطي على Android، وTesseract (`ara+eng`) على Windows، مع استخراج المجال المرجعي للمختبر وحساب التغير عن القياس السابق |
| **تحديث قاعدة المعرفة الموقّع رقمياً (Ed25519 + SHA-256)** | `lib/services/knowledge_update_service.dart` (مع حظر التراجع لإصدارات أقدم) + أدوات البناء في `tools/knowledge_packager/` |
| **الذكاء السريري والموثوقية (v2.2.0)** | `lib/services/medical_conflict_resolver_service.dart`, `lib/services/clinical_case_reasoning_service.dart`, `lib/services/medical_clarification_service.dart`, `lib/services/mediq_performance_monitor.dart`: تحقق متعدد المراحل على مستوى الادعاءات، حماية حقن الأوامر في التقارير، سجل المصادر الموثوقة (WHO/NICE/DailyMed/MedlinePlus/CDC)، كشف وحل تعارض المصادر، تحليل الحالات المركبة مع تتبع مصدر كل معلومة، الأسئلة التوضيحية الذكية، البحث متعدد الاستعلامات، تصنيف التقارير وجودة OCR، ومراقبة الأداء المستمرة |
| **ذكاء التقارير والمقارنة الزمنية والتحقق السريري (v2.3.0)** | `lib/services/medical_report_intelligence_service.dart`: استخراج اسم المختبر وتاريخ التقرير والقيم والوحدات والمجالات المرجعية، حظر تفسير القيم ناقصة الوحدة، دعم التصحيح اليدوي، مقارنة زمنية عبر التقارير مع فحص توافق الوحدات، تصعيد اجتماع الأعراض الخطيرة، أرقام طوارئ حسب البلد، ونسخ احتياطي محلي مشفّر بـ PBKDF2+HMAC مع اختبار الاستعادة |
| **فهم السؤال وحارس الصلة وموثوقية الإجابة (v2.4.0)** | `lib/services/medical_intent_classifier.dart`, `lib/services/medical_query_relevance_guard.dart`, `lib/services/medical_answer_validator.dart`, `lib/services/conversation_context_service.dart`: تصنيف النية والموضوع متعدد اللغات واللهجات، استرجاع مقيد بالموضوع يمنع تداخل الأمراض (مثل منع الإسهال في إجابات ضغط الدم)، عزل سياق المواضيع المستقلة، وفحص الإجابة بعد التوليد مع إعادة محاولة واحدة أو امتناع آمن |
| **الذكاء السريري وإدارة الصحة الشخصية (v2.5.0)** | `lib/services/medical_quality_evaluation_service.dart`, `lib/services/personal_health_profile_service.dart`, `lib/services/health_monitoring_service.dart`, `lib/services/medication_management_service.dart`, `lib/services/medical_multimodal_analysis_service.dart`, `lib/services/medical_voice_assistant_service.dart`, `lib/services/medical_knowledge_governance_service.dart`: تقييم طبي مستمر لكل تخصص، فصل الوضع التثقيفي عن وضع الملف الصحي، متابعة القياسات الحيوية وملخص زيارة الطبيب، إدارة الأدوية وحظر تعديل الجرعات، فصل تقارير OCR عن تشخيص الصور الخام، مساعد صوتي محلي باللهجة اليمنية، وتقرير تغطية وحوكمة قاعدة المعرفة |
| **المصادقة المحلية المشفرة** | `lib/services/local_auth_service.dart`: تجزئة **PBKDF2-HMAC-SHA256** (`v3`) مع مقارنة زمنية ثابتة، ترحيل تلقائي للرموز القديمة، وقفل تصاعدي (`30s → 300s`) |

## التشغيل على Android وWindows

### 1. Android
1. حمّل ملف `app-release.apk` من صفحة **Releases** أو **Actions** في المستودع وثبّته على الهاتف.
2. ضع ملف النموذج اللغوي `qwen2.5-3b-instruct-q4_k_m.gguf` في مجلد التنزيلات أو اختره من داخل التطبيق عبر الإعدادات.

### 2. Windows Desktop
1. حمّل حزمة Windows من صفحة **Actions** (`MEDIQ-AI-Windows-Desktop`) وفك الضغط.
2. لتفعيل النموذج اللغوي المحلي على Windows: ضع `llama-cli.exe` (من إصدارات `llama.cpp`) بجوار ملف التطبيق أو داخل مجلد `llama/` أو ضمن `PATH`، ثم اختر ملف `.gguf` من الإعدادات.
3. لتفعيل OCR العربي والإنجليزي على Windows: ثبّت **Tesseract-OCR** (`C:\Program Files\Tesseract-OCR\tesseract.exe`) مع حزمة اللغة العربية (`ara.traineddata`) وسيتم اكتشافه تلقائياً.

## بوابة الجودة السريرية المستمرة (CI Quality Gate)
يعمل سير عمل GitHub Actions (`.github/workflows/build.yml`) تلقائياً عند كل تحديث للتحقق من:
- التحليل الساكن (`flutter analyze`): **0 أخطاء**.
- سلامة SQLite الفعلية (659 سجلاً، FTS5، متجهات 384d، التوقيع الرقمي Ed25519).
- مؤشرات الجودة السريرية: **Recall@5**، **Precision@5**، **MRR**، **Groundedness**، **Emergency Sensitivity (100%)**، **False Alarm Rate**، و**p95 Latency**.
