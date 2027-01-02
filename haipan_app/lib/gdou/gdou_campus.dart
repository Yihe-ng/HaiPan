// GDOU rules adapted from ShiGuang's MIT-licensed adapter; see THIRD_PARTY_NOTICES.md.

/// 广东海洋大学三校区与场地作息规则。
enum GdouCampus { huguang, haibin, yangjiang }

class GdouSpecialBlock {
  final int startSection;
  final int endSection;
  final int startMinutes;
  final int endMinutes;

  const GdouSpecialBlock({
    required this.startSection,
    required this.endSection,
    required this.startMinutes,
    required this.endMinutes,
  });
}

class GdouCampusConfig {
  final GdouCampus campus;
  final String label;
  final String shortLabel;
  final String? campusId;
  final bool useBuilding;
  final List<String> venues;
  final List<RegExp> venuePatterns;
  final List<String> outdoorKeywords;
  final List<GdouSpecialBlock> specialBlocks;

  const GdouCampusConfig({
    required this.campus,
    required this.label,
    required this.shortLabel,
    this.campusId,
    this.useBuilding = false,
    this.venues = const [],
    this.venuePatterns = const [],
    this.outdoorKeywords = const [],
    required this.specialBlocks,
  });
}

const List<GdouSpecialBlock> _sharedSpecialBlocks = [
  GdouSpecialBlock(
    startSection: 3,
    endSection: 4,
    startMinutes: 10 * 60 + 5,
    endMinutes: 11 * 60 + 35,
  ),
  GdouSpecialBlock(
    startSection: 7,
    endSection: 8,
    startMinutes: 16 * 60 + 25,
    endMinutes: 17 * 60 + 50,
  ),
];

final List<GdouCampusConfig> _configs = [
  const GdouCampusConfig(
    campus: GdouCampus.huguang,
    label: '湖光校区',
    shortLabel: '湖光',
    venues: ['广学楼', '明德楼'],
    specialBlocks: _sharedSpecialBlocks,
  ),
  GdouCampusConfig(
    campus: GdouCampus.haibin,
    label: '海滨校区',
    shortLabel: '海滨',
    venues: const ['实验楼'],
    venuePatterns: [RegExp(r'^实\d')],
    outdoorKeywords: const ['场', '东面', '南面', '西面', '北面'],
    specialBlocks: _sharedSpecialBlocks,
  ),
  GdouCampusConfig(
    campus: GdouCampus.yangjiang,
    label: '阳江校区',
    shortLabel: '阳江',
    campusId: GdouCampusRules.yangjiangCampusId,
    useBuilding: true,
    venuePatterns: [RegExp(r'^(?!.*慎思楼).+')],
    specialBlocks: const [
      GdouSpecialBlock(
        startSection: 3,
        endSection: 4,
        startMinutes: 10 * 60 + 10,
        endMinutes: 11 * 60 + 40,
      ),
    ],
  ),
];

/// 从教务原始记录识别校区，并按校区规则决定楼栋保留与场地特例。
class GdouCampusRules {
  GdouCampusRules._();

  /// 阳江校区编号（只在原始课表记录上匹配）。
  static const String yangjiangCampusId = 'BBF8A51ACEA2144EE053768926D2788B';

  static GdouCampus? detectFromKb(Map<String, dynamic> json) {
    final campusText = '${json['xqmc'] ?? ''} ${json['xqh1'] ?? ''}';
    for (final config in _configs) {
      if (campusText.contains(config.shortLabel)) return config.campus;
    }
    final campusId = '${json['xqh_id'] ?? ''}'.trim();
    if (campusId.isEmpty) return null;
    for (final config in _configs) {
      if (config.campusId == campusId) return config.campus;
    }
    return null;
  }

  static String label(GdouCampus campus) => _configFor(campus)!.label;

  static bool useBuilding(GdouCampus? campus) =>
      _configFor(campus)?.useBuilding ?? false;

  /// 明确场地特例优先于基础作息；未命中返回 null。
  static ({int startMinutes, int endMinutes})? specialTime({
    required GdouCampus? campus,
    required String position,
    required int startSection,
    required int endSection,
  }) {
    final config = _configFor(campus);
    if (config == null) return null;
    GdouSpecialBlock? block;
    for (final b in config.specialBlocks) {
      if (b.startSection == startSection && b.endSection == endSection) {
        block = b;
        break;
      }
    }
    if (block == null) return null;
    if (!_matchesVenue(position, config)) return null;
    return (startMinutes: block.startMinutes, endMinutes: block.endMinutes);
  }

  static GdouCampusConfig? _configFor(GdouCampus? campus) {
    if (campus == null) return null;
    for (final config in _configs) {
      if (config.campus == campus) return config;
    }
    return null;
  }

  static bool _matchesVenue(String position, GdouCampusConfig config) {
    if (position.isEmpty) return false;
    for (final venue in config.venues) {
      if (position.contains(venue)) return true;
    }
    for (final pattern in config.venuePatterns) {
      if (pattern.hasMatch(position)) return true;
    }
    for (final keyword in config.outdoorKeywords) {
      if (position.contains(keyword)) return true;
    }
    return false;
  }
}
