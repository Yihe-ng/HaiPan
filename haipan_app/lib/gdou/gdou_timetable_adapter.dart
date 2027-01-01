import '../models/models.dart';
import 'gdou_campus.dart';

/// 教务原始课表行 → 海畔课程模型：保留原有字段，并补齐广海校区与场地规则结果。
class GdouTimetableAdapter {
  GdouTimetableAdapter._();

  static List<CourseEntry> parseKbList(List<dynamic> rawList) {
    final courses = <CourseEntry>[];
    for (final raw in rawList) {
      if (raw is! Map) continue;
      final course = parseKb(Map<String, dynamic>.from(raw));
      if (course.kcmc.isNotEmpty) courses.add(course);
    }
    return courses;
  }

  static CourseEntry parseKb(Map<String, dynamic> json) {
    final base = CourseEntry.fromKb(json);
    final campus = GdouCampusRules.detectFromKb(json);
    final building = GdouCampusRules.useBuilding(campus)
        ? '${json['lh'] ?? ''}'.trim()
        : '';
    var course = base.copyWith(campus: campus, building: building);
    final special = GdouCampusRules.specialTime(
      campus: campus,
      position: course.position,
      startSection: course.startSection,
      endSection: course.endSection,
    );
    if (special != null) {
      course = course.copyWith(
        specialStartMinutes: special.startMinutes,
        specialEndMinutes: special.endMinutes,
      );
    }
    return course;
  }
}
