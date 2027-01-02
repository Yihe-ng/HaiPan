// GDOU dynamic schedule parsing adapted from ShiGuang's MIT-licensed adapter; see THIRD_PARTY_NOTICES.md.

import '../util/section_times.dart';
import 'gdou_campus.dart';

const _yangjiangOverrides = {
  2: SectionTime(2, 9 * 60 + 5, 9 * 60 + 50),
  3: SectionTime(3, 10 * 60 + 20, 11 * 60 + 5),
  4: SectionTime(4, 11 * 60 + 15, 12 * 60),
  7: SectionTime(7, 16 * 60 + 20, 17 * 60 + 5),
  8: SectionTime(8, 17 * 60 + 10, 17 * 60 + 55),
};

Map<int, SectionTime> gdouPreset(GdouCampus campus) => {
  for (final slot in kDefaultSectionTimes)
    if (slot.isSet) slot.section: slot,
  if (campus == GdouCampus.yangjiang) ..._yangjiangOverrides,
};

final _timePattern = RegExp(r'^([01]\d|2[0-3]):([0-5]\d)(?::[0-5]\d)?$');

int? _minutes(Object? raw) {
  final match = _timePattern.firstMatch(raw?.toString().trim() ?? '');
  return match == null
      ? null
      : int.parse(match[1]!) * 60 + int.parse(match[2]!);
}

/// 正方作息响应须从第 1 节开始，连续且不重叠。
Map<int, SectionTime>? parseGdouSectionSchedule(Object? data) {
  if (data is! List || data.isEmpty) return null;
  final times = <int, SectionTime>{};
  for (final row in data) {
    if (row is! Map) continue;
    final section = int.tryParse(row['jcmc']?.toString().trim() ?? '');
    if (section == null || section < 1 || section > 20) continue;
    if (times.containsKey(section)) continue;
    final rawStart = row['qssj'];
    final rawEnd = row['jssj'];
    if (rawStart == null ||
        rawEnd == null ||
        rawStart.toString().trim().isEmpty ||
        rawEnd.toString().trim().isEmpty) {
      continue;
    }
    final start = _minutes(rawStart);
    var end = _minutes(rawEnd);
    // 正方第 4 节有时返回 11:05–11:55，仅修正这组已知误差。
    if (section == 4 && start == 665 && end == 715) end = 710;
    if (start == null || end == null || end <= start) return null;
    times[section] = SectionTime(section, start, end);
  }
  if (times.isEmpty) return null;
  var previousEnd = 0;
  for (var section = 1; section <= times.length; section++) {
    final time = times[section];
    if (time == null || time.startMinutes < previousEnd) return null;
    previousEnd = time.endMinutes;
  }
  return times;
}
