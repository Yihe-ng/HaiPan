import '../models/models.dart';
import 'gdou_campus.dart';

/// 教务原始课表行 → 海畔课程模型：保留原有字段，并补齐广海校区与场地规则结果。
class GdouTimetableAdapter {
  GdouTimetableAdapter._();

  /// 保留原始记录以提取候选校区编号。只有有效的排课记录参与计数。
  static List<({Map<String, dynamic> raw, CourseEntry course})> parseKbList(
    List<dynamic> rawList,
  ) {
    final courses = <({Map<String, dynamic> raw, CourseEntry course})>[];
    for (final raw in rawList.whereType<Map<String, dynamic>>()) {
      final course = parseKb(raw);
      if (course.kcmc.trim().isNotEmpty) {
        courses.add((raw: raw, course: course));
      }
    }
    return courses;
  }

  static bool isValid(CourseEntry course) =>
      course.weekday >= 1 &&
      course.weekday <= 7 &&
      course.startSection >= 1 &&
      course.endSection >= course.startSection &&
      course.endSection <= 20 &&
      course.weeks.isNotEmpty;

  /// 平票取首先出现的有效记录，与拾光的稳定排序一致。
  static T? mostFrequent<T>(Iterable<T> items) {
    final counts = <T, int>{};
    for (final item in items) {
      counts.update(item, (count) => count + 1, ifAbsent: () => 1);
    }
    T? selected;
    var highest = 0;
    for (final entry in counts.entries) {
      if (entry.value <= highest) continue;
      selected = entry.key;
      highest = entry.value;
    }
    return selected;
  }

  static CourseEntry parseKb(
    Map<String, dynamic> json, {
    GdouCampus? fallback,
  }) {
    final base = CourseEntry.fromKb(json);
    final rawSections = json['jcs']?.toString() ?? '';
    if (!RegExp(r'\d').hasMatch(rawSections) || !isValid(base)) {
      return base.copyWith(startSection: 0, endSection: 0);
    }
    final campus = GdouCampusRules.detectFromKb(json) ?? fallback;
    final building = '${json['lh'] ?? ''}'.trim();
    return applyCampus(base.copyWith(building: building), campus);
  }

  static CourseEntry applyCampus(CourseEntry base, GdouCampus? campus) {
    if (campus == null || !isValid(base)) return base;
    final course = base.copyWith(
      campus: campus,
      building: GdouCampusRules.useBuilding(campus) ? base.building : '',
    );
    final special = GdouCampusRules.specialTime(
      campus: campus,
      position: course.position,
      startSection: course.startSection,
      endSection: course.endSection,
    );
    if (special != null) {
      return course.copyWith(
        specialStartMinutes: special.startMinutes,
        specialEndMinutes: special.endMinutes,
      );
    }
    return course;
  }
}
