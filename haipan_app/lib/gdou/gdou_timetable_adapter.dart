// GDOU course mapping adapted from ShiGuang's MIT-licensed adapter; see THIRD_PARTY_NOTICES.md.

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
      if (course.kcmc.trim().isNotEmpty && course.isScheduled) {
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
    final initial = CourseEntry.fromKb(json);
    final base = initial.copyWith(
      kcmc: _normalizeCourseName(initial.kcmc),
      weeks: _parseWeeks(json['zcd']?.toString() ?? ''),
    );
    final range = _parseSectionRange(json['jcs']?.toString() ?? '');
    if (range == null) {
      return base.copyWith(startSection: 0, endSection: 0);
    }
    final scheduled = base.copyWith(
      startSection: range.$1,
      endSection: range.$2,
    );
    if (!isValid(scheduled)) {
      return base.copyWith(startSection: 0, endSection: 0);
    }
    final campus = GdouCampusRules.detectFromKb(json) ?? fallback;
    final building = '${json['lh'] ?? ''}'.trim();
    return applyCampus(scheduled.copyWith(building: building), campus);
  }

  /// 与固定拾光 gdou.js 的 normalizeCourseName 一致：前导括号标签后置。
  static String _normalizeCourseName(String rawName) {
    final name = rawName.trim();
    if (name.isEmpty) return name;
    final match = RegExp(r'^[（(]([^（）()]+)[）)]\s*').firstMatch(name);
    if (match == null) return name;
    final rest = name.substring(match.end);
    if (rest.isEmpty) return name;
    return '$rest(${match[1]})';
  }

  /// 与固定拾光 gdou.js 的 parseSectionRange 一致的严格解析。
  static (int, int)? _parseSectionRange(String raw) {
    final match = RegExp(r'^\s*(?:第)?(\d+)\s*(?:-\s*(\d+))?\s*节?\s*$')
        .firstMatch(raw);
    if (match == null) return null;
    final start = int.tryParse(match[1]!);
    final end = int.tryParse(match[2] ?? match[1]!);
    if (start == null || end == null || start < 1 || end < start) return null;
    return (start, end);
  }

  /// 与固定拾光 gdou.js 的 parseWeeks 一致：兼容中文分隔符、范围符号和单双周。
  static Set<int> _parseWeeks(String raw) {
    if (raw.trim().isEmpty) return <int>{};
    final normalized = raw
        .replaceAll('（', '(')
        .replaceAll('）', ')')
        .replaceAll(RegExp(r'周数\s*[:：]'), '')
        .replaceAll(RegExp(r'[~～至—–]\s*第?'), '-');
    final weeks = <int>{};
    for (final group in normalized.split(RegExp(r'[,，、;；]'))) {
      var item = group.trim().replaceAll(RegExp(r'第\s*'), '');
      item = item.replaceAllMapped(
        RegExp(r'\(\s*([单双])周?\s*\)'),
        (match) => '(${match[1]})',
      );
      if (item.isEmpty) continue;
      final match = RegExp(r'^(\d+)(?:\s*-\s*(\d+))?\s*周?\s*(?:\(([单双])\))?$')
          .firstMatch(item);
      if (match == null) return <int>{};
      final start = int.tryParse(match[1]!);
      final end = int.tryParse(match[2] ?? match[1]!);
      if (start == null || end == null || start < 1 || end < start) {
        return <int>{};
      }
      for (var week = start; week <= end; week++) {
        if (match[3] == '单' && week.isEven) continue;
        if (match[3] == '双' && week.isOdd) continue;
        weeks.add(week);
      }
    }
    return weeks;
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
