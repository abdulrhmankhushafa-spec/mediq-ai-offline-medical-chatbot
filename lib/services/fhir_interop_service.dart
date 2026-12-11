import 'dart:convert';
import 'health_monitoring_service.dart';
import 'health_profile_service.dart';
import 'longitudinal_health_record_service.dart';

/// نتيجة استيراد حزمة HL7 FHIR R4 محلياً دون إنترنت
class FhirImportResult {
  final bool success;
  final int importedEntriesCount;
  final Map<String, int> importedByResourceType;
  final String? errorMessage;

  const FhirImportResult({
    required this.success,
    required this.importedEntriesCount,
    this.importedByResourceType = const {},
    this.errorMessage,
  });
}

/// خدمة التوافق المحلي مع معيار HL7 FHIR R4 (FhirInteropService — MEDIQ AI v4.2)
///
/// تغطي القسم 12 من خارطة التطوير:
/// - تصدير واستيراد السجل الصحي محلياً بصيغة HL7 FHIR R4 Bundle (type: collection) دون إنترنت
/// - يدعم الموارد التسعة المطلوبة:
///   Patient, Condition, Observation, Medication, MedicationStatement,
///   AllergyIntolerance, DiagnosticReport, Encounter, DocumentReference
/// - يحفظ مصدر كل معلومة ولا يحول الاستنتاجات غير المؤكدة إلى حقائق سريرية مؤكدة
class FhirInteropService {
  FhirInteropService._();

  static const List<String> supportedResourceTypes = [
    'Patient',
    'Condition',
    'Observation',
    'Medication',
    'MedicationStatement',
    'AllergyIntolerance',
    'DiagnosticReport',
    'Encounter',
    'DocumentReference',
  ];

  /// تصدير الملف الصحي والسجل الزمني المؤكَّد والقياسات الحيوية إلى حزمة HL7 FHIR R4 JSON
  static Map<String, dynamic> exportToFhirR4Bundle({
    required SmartHealthProfile profile,
    required List<LongitudinalHealthEntry> timelineEntries,
    List<VitalReadingRecord> vitalReadings = const [],
    bool confirmedFactsOnly = true,
  }) {
    final entries = <Map<String, dynamic>>[];
    final patientId = profile.id.isEmpty ? 'mediq-patient-local' : 'mediq-patient-${profile.id}';

    // 1. Patient resource
    entries.add({
      'resource': {
        'resourceType': 'Patient',
        'id': patientId,
        'active': true,
        'name': [
          {'text': profile.name.isEmpty ? 'MEDIQ Local User' : profile.name},
        ],
        if (profile.gender.isNotEmpty) 'gender': _mapGenderToFhir(profile.gender),
        'extension': [
          if (profile.age.isNotEmpty)
            {
              'url': 'https://mediq.local/fhir/StructureDefinition/reported-age',
              'valueString': profile.age,
            },
          {
            'url': 'https://mediq.local/fhir/StructureDefinition/is-pregnant',
            'valueBoolean': profile.isPregnant,
          },
        ],
      },
    });

    // 2. Conditions from profile.chronicConditions
    for (int i = 0; i < profile.chronicConditions.length; i++) {
      final cond = profile.chronicConditions[i].trim();
      if (cond.isEmpty) continue;
      entries.add({
        'resource': {
          'resourceType': 'Condition',
          'id': 'cond-profile-$i',
          'clinicalStatus': {
            'coding': [
              {'system': 'http://terminology.hl7.org/CodeSystem/condition-clinical', 'code': 'active'},
            ],
          },
          'code': {'text': cond},
          'subject': {'reference': 'Patient/$patientId'},
        },
      });
    }

    // 3. AllergyIntolerance from profile.drugAllergies
    for (int i = 0; i < profile.drugAllergies.length; i++) {
      final allergy = profile.drugAllergies[i].trim();
      if (allergy.isEmpty) continue;
      entries.add({
        'resource': {
          'resourceType': 'AllergyIntolerance',
          'id': 'allergy-profile-$i',
          'type': 'allergy',
          'category': ['medication'],
          'code': {'text': allergy},
          'patient': {'reference': 'Patient/$patientId'},
        },
      });
    }

    // 4. Medication & MedicationStatement from profile.currentMeds
    if (profile.currentMeds.trim().isNotEmpty) {
      final meds = profile.currentMeds
          .split(RegExp(r'[,،;\n]+'))
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      for (int i = 0; i < meds.length; i++) {
        final medId = 'med-profile-$i';
        entries.add({
          'resource': {
            'resourceType': 'Medication',
            'id': medId,
            'code': {'text': meds[i]},
          },
        });
        entries.add({
          'resource': {
            'resourceType': 'MedicationStatement',
            'id': 'medstmt-profile-$i',
            'status': 'active',
            'medicationReference': {'reference': 'Medication/$medId', 'display': meds[i]},
            'subject': {'reference': 'Patient/$patientId'},
          },
        });
      }
    }

    // 5. Observations from VitalReadingRecord
    for (int i = 0; i < vitalReadings.length; i++) {
      final v = vitalReadings[i];
      entries.add({
        'resource': {
          'resourceType': 'Observation',
          'id': 'obs-vital-$i',
          'status': 'final',
          'code': {'text': v.type.name},
          'subject': {'reference': 'Patient/$patientId'},
          'effectiveDateTime': v.recordedAt.toIso8601String(),
          'valueString': v.formatValue(),
        },
      });
    }

    // 6. LongitudinalHealthEntry -> Condition / Observation / MedicationStatement / DiagnosticReport / Encounter / DocumentReference
    final filteredTimeline = confirmedFactsOnly
        ? timelineEntries.where((e) => e.userConfirmed)
        : timelineEntries;

    for (final item in filteredTimeline) {
      final dateStr = item.occurredAt.toIso8601String();
      switch (item.type) {
        case HealthRecordEntryType.diagnosis:
        case HealthRecordEntryType.symptom:
          entries.add({
            'resource': {
              'resourceType': 'Condition',
              'id': 'cond-${item.id}',
              'code': {'text': item.title},
              'note': [
                {'text': item.details},
              ],
              'recordedDate': dateStr,
              'subject': {'reference': 'Patient/$patientId'},
            },
          });
          break;
        case HealthRecordEntryType.medicationChange:
          entries.add({
            'resource': {
              'resourceType': 'MedicationStatement',
              'id': 'medstmt-${item.id}',
              'status': 'active',
              'medicationCodeableConcept': {'text': item.title},
              'note': [
                {'text': item.details},
              ],
              'effectiveDateTime': dateStr,
              'subject': {'reference': 'Patient/$patientId'},
            },
          });
          break;
        case HealthRecordEntryType.labResult:
          entries.add({
            'resource': {
              'resourceType': 'DiagnosticReport',
              'id': 'diag-${item.id}',
              'status': 'final',
              'code': {'text': item.title},
              'conclusion': item.details,
              'effectiveDateTime': dateStr,
              'subject': {'reference': 'Patient/$patientId'},
            },
          });
          break;
        case HealthRecordEntryType.vitalSign:
          entries.add({
            'resource': {
              'resourceType': 'Observation',
              'id': 'obs-${item.id}',
              'status': 'final',
              'code': {'text': item.title},
              'valueString': item.details,
              'effectiveDateTime': dateStr,
              'subject': {'reference': 'Patient/$patientId'},
            },
          });
          break;
        case HealthRecordEntryType.doctorVisit:
          entries.add({
            'resource': {
              'resourceType': 'Encounter',
              'id': 'enc-${item.id}',
              'status': 'finished',
              'reasonCode': [
                {'text': item.title},
              ],
              'period': {'start': dateStr},
              'subject': {'reference': 'Patient/$patientId'},
            },
          });
          break;
        case HealthRecordEntryType.procedure:
          entries.add({
            'resource': {
              'resourceType': 'DocumentReference',
              'id': 'doc-${item.id}',
              'status': 'current',
              'description': '${item.title}: ${item.details}',
              'date': dateStr,
              'subject': {'reference': 'Patient/$patientId'},
            },
          });
          break;
      }
    }

    return {
      'resourceType': 'Bundle',
      'id': 'mediq-fhir-bundle-${DateTime.now().millisecondsSinceEpoch}',
      'type': 'collection',
      'timestamp': DateTime.now().toUtc().toIso8601String(),
      'total': entries.length,
      'entry': entries,
    };
  }

  static String exportToFhirR4JsonString({
    required SmartHealthProfile profile,
    required List<LongitudinalHealthEntry> timelineEntries,
    List<VitalReadingRecord> vitalReadings = const [],
  }) {
    return const JsonEncoder.withIndent('  ').convert(
      exportToFhirR4Bundle(
        profile: profile,
        timelineEntries: timelineEntries,
        vitalReadings: vitalReadings,
      ),
    );
  }

  /// استيراد حزمة HL7 FHIR R4 محلياً إلى السجل الصحي الزمني بموافقة المستخدم
  static FhirImportResult importFromFhirR4Json(
    String rawJson, {
    required bool userApproved,
    LongitudinalHealthRecordService? targetService,
  }) {
    if (!userApproved) {
      return const FhirImportResult(
        success: false,
        importedEntriesCount: 0,
        errorMessage: 'يتطلب استيراد سجل FHIR موافقة صريحة من المستخدم قبل الحفظ.',
      );
    }

    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map<String, dynamic> || decoded['resourceType'] != 'Bundle') {
        return const FhirImportResult(
          success: false,
          importedEntriesCount: 0,
          errorMessage: 'الملف ليس حزمة HL7 FHIR R4 Bundle صالحة.',
        );
      }

      final svc = targetService ?? LongitudinalHealthRecordService.instance;
      final rawEntries = (decoded['entry'] as List? ?? []);
      final byType = <String, int>{};
      int imported = 0;

      for (int i = 0; i < rawEntries.length; i++) {
        final item = rawEntries[i];
        if (item is! Map) continue;
        final res = item['resource'];
        if (res is! Map) continue;
        final rType = (res['resourceType'] ?? '').toString();
        if (!supportedResourceTypes.contains(rType)) continue;
        byType[rType] = (byType[rType] ?? 0) + 1;

        final id = 'fhir_${rType.toLowerCase()}_${res['id'] ?? i}';
        final now = DateTime.now();

        if (rType == 'Condition') {
          final title = (res['code'] is Map ? res['code']['text'] : null)?.toString() ?? 'Condition';
          final dt = DateTime.tryParse((res['recordedDate'] ?? '').toString()) ?? now;
          svc.addEntry(LongitudinalHealthEntry(
            id: id,
            type: HealthRecordEntryType.diagnosis,
            origin: HealthRecordOrigin.extractedFromReport,
            title: title,
            details: _extractNoteText(res) ?? 'مستورد من HL7 FHIR R4',
            occurredAt: dt,
            sourceLabel: 'HL7 FHIR R4 Bundle',
            userConfirmed: true,
          ));
          imported++;
        } else if (rType == 'Observation') {
          final title = (res['code'] is Map ? res['code']['text'] : null)?.toString() ?? 'Observation';
          final val = (res['valueString'] ?? '').toString();
          final dt = DateTime.tryParse((res['effectiveDateTime'] ?? '').toString()) ?? now;
          svc.addEntry(LongitudinalHealthEntry(
            id: id,
            type: HealthRecordEntryType.vitalSign,
            origin: HealthRecordOrigin.extractedFromReport,
            title: title,
            details: val.isNotEmpty ? val : 'مستورد من HL7 FHIR R4',
            occurredAt: dt,
            sourceLabel: 'HL7 FHIR R4 Bundle',
            userConfirmed: true,
          ));
          imported++;
        } else if (rType == 'DiagnosticReport') {
          final title = (res['code'] is Map ? res['code']['text'] : null)?.toString() ?? 'Lab Report';
          final conc = (res['conclusion'] ?? '').toString();
          final dt = DateTime.tryParse((res['effectiveDateTime'] ?? '').toString()) ?? now;
          svc.addEntry(LongitudinalHealthEntry(
            id: id,
            type: HealthRecordEntryType.labResult,
            origin: HealthRecordOrigin.extractedFromReport,
            title: title,
            details: conc.isNotEmpty ? conc : 'مستورد من HL7 FHIR R4',
            occurredAt: dt,
            sourceLabel: 'HL7 FHIR R4 Bundle',
            userConfirmed: true,
          ));
          imported++;
        } else if (rType == 'MedicationStatement') {
          final medText = (res['medicationCodeableConcept'] is Map
                  ? res['medicationCodeableConcept']['text']
                  : (res['medicationReference'] is Map ? res['medicationReference']['display'] : null))
              ?.toString() ??
              'Medication';
          final dt = DateTime.tryParse((res['effectiveDateTime'] ?? '').toString()) ?? now;
          svc.addEntry(LongitudinalHealthEntry(
            id: id,
            type: HealthRecordEntryType.medicationChange,
            origin: HealthRecordOrigin.extractedFromReport,
            title: medText,
            details: _extractNoteText(res) ?? 'مستورد من HL7 FHIR R4',
            occurredAt: dt,
            sourceLabel: 'HL7 FHIR R4 Bundle',
            userConfirmed: true,
          ));
          imported++;
        } else if (rType == 'Encounter') {
          final reasons = res['reasonCode'];
          final title = (reasons is List && reasons.isNotEmpty && reasons.first is Map)
              ? (reasons.first['text'] ?? 'Doctor Visit').toString()
              : 'Doctor Visit';
          final startStr = (res['period'] is Map ? res['period']['start'] : '').toString();
          final dt = DateTime.tryParse(startStr) ?? now;
          svc.addEntry(LongitudinalHealthEntry(
            id: id,
            type: HealthRecordEntryType.doctorVisit,
            origin: HealthRecordOrigin.extractedFromReport,
            title: title,
            details: 'زيارة طبية مستوردة من HL7 FHIR R4',
            occurredAt: dt,
            sourceLabel: 'HL7 FHIR R4 Bundle',
            userConfirmed: true,
          ));
          imported++;
        } else if (rType == 'DocumentReference') {
          final desc = (res['description'] ?? 'Medical Document').toString();
          final dt = DateTime.tryParse((res['date'] ?? '').toString()) ?? now;
          svc.addEntry(LongitudinalHealthEntry(
            id: id,
            type: HealthRecordEntryType.procedure,
            origin: HealthRecordOrigin.extractedFromReport,
            title: desc.split(':').first.trim(),
            details: desc,
            occurredAt: dt,
            sourceLabel: 'HL7 FHIR R4 Bundle',
            userConfirmed: true,
          ));
          imported++;
        }
      }

      return FhirImportResult(
        success: true,
        importedEntriesCount: imported,
        importedByResourceType: byType,
      );
    } catch (e) {
      return FhirImportResult(
        success: false,
        importedEntriesCount: 0,
        errorMessage: 'تعذر قراءة حزمة FHIR: $e',
      );
    }
  }

  static String _mapGenderToFhir(String gender) {
    final g = gender.trim().toLowerCase();
    if (g.contains('أنثى') || g.contains('انثى') || g == 'female' || g == 'f') return 'female';
    if (g.contains('ذكر') || g == 'male' || g == 'm') return 'male';
    return 'unknown';
  }

  static String? _extractNoteText(Map res) {
    final notes = res['note'];
    if (notes is List && notes.isNotEmpty && notes.first is Map) {
      return notes.first['text']?.toString();
    }
    return null;
  }
}
