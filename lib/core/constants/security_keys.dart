/// المفتاح العام المعتمد للتحقق من التوقيع الرقمي (Ed25519) لحزم تحديث قاعدة المعرفة الطبية
/// يتم توليده تلقائياً عبر أداة إعداد وتوقيع الحزم (Python Knowledge Packaging Tool).
class SecurityKeys {
  static const String ed25519PublicKeyHex = 'b3ee25a5ae004f70273411a778cedad168c0b9c3eb21e7dce07408affa8f1f2f';
  static const String initialKnowledgeVersion = '2026.1';
}
