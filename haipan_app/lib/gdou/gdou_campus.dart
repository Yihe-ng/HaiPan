/// 广东海洋大学三校区与场地作息规则。
enum GdouCampus { huguang, haibin, yangjiang }

/// 从教务原始记录识别校区，并按校区规则决定楼栋保留与场地特例。
class GdouCampusRules {
  GdouCampusRules._();

  /// 阳江校区编号（只在原始课表记录上匹配）。
  static const String yangjiangCampusId =
      'BBF8A51ACEA2144EE053768926D2788B';

  static GdouCampus? detectFromKb(Map<String, dynamic> json) {
    final campusId = '${json['xqh_id'] ?? ''}'.trim();
    if (campusId == yangjiangCampusId) return GdouCampus.yangjiang;
    return null;
  }

  static bool useBuilding(GdouCampus? campus) =>
      campus == GdouCampus.yangjiang;

  /// 明确场地特例优先于基础作息；未命中返回 null。
  static ({int startMinutes, int endMinutes})? specialTime({
    required GdouCampus? campus,
    required String position,
    required int startSection,
    required int endSection,
  }) {
    if (campus != GdouCampus.yangjiang) return null;
    if (startSection != 3 || endSection != 4) return null;
    if (position.isEmpty || position.contains('慎思楼')) return null;
    return (startMinutes: 10 * 60 + 10, endMinutes: 11 * 60 + 40);
  }
}
