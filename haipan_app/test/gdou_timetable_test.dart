import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jw_app/api/jw_endpoints.dart';
import 'package:jw_app/models/models.dart';
import 'package:jw_app/providers/data_providers.dart';
import 'package:jw_app/util/custom_course_store.dart';
import 'package:jw_app/util/term_utils.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures/gdou_fixtures.dart';

void main() {
  setUpGdouTests();

  // 预期来自独立运行的拾光 3b83063，输入均为合成课表。
  final crosscheck = jsonDecode(
    File('test/fixtures/gdou_reference_courses.json').readAsStringSync(),
  ) as List;
  for (final raw in crosscheck.cast<Map<String, dynamic>>()) {
    test('拾光交叉验证 · ${raw['name']}', () async {
      SharedPreferences.setMockInitialValues({});
      final client = FixtureJwClient(
        kbList: (raw['kbList'] as List).cast<Map<String, dynamic>>(),
        sectionRowsById: {
          for (final entry
              in (raw['sectionRowsById'] as Map<String, dynamic>).entries)
            entry.key: (entry.value as List).cast<Map<String, dynamic>>(),
        },
      );
      final timetable = await containerWith(client)
          .read(timetableProvider.future);
      final actual = [
        for (final course in timetable.courses)
          for (final week in course.weeks)
            [
              course.kcmc,
              week,
              course.weekday,
              course.startSection,
              course.endSection,
              course.position,
              course.campus?.name,
              course.effectiveTime?.startLabel,
              course.effectiveTime?.endLabel,
            ],
      ];
      expect(actual, unorderedEquals(raw['expected'] as List));
    });
  }

  test('阳江编号明确的非慎思楼 3–4 节课程，有效时间为 10:10–11:40 并保留原排课字段', () async {
    SharedPreferences.setMockInitialValues({});
    final client = FixtureJwClient(kbList: [yangjiangCourse()]);
    await client.ready;
    final container = containerWith(client);

    final timetable = await container.read(timetableProvider.future);

    expect(timetable.courses, hasLength(1));
    final course = timetable.courses.single;
    expect(course.kcmc, '合成课程');
    expect(course.weekday, 2);
    expect(course.startSection, 3);
    expect(course.endSection, 4);
    expect(course.zcd, '1-16周');
    expect(course.weeks, {for (var w = 1; w <= 16; w++) w});
    expect(course.room, 'A302');
    expect(course.building, '博学楼');
    expect(course.position, '博学楼 A302');
    expect(course.effectiveTime, isNotNull);
    expect(course.effectiveTime, isA<CourseTimeRange>());
    expect(course.effectiveTime!.startLabel, '10:10');
    expect(course.effectiveTime!.endLabel, '11:40');
    expect(client.requests, contains(JwPaths.timetable));
  });

  test('阳江慎思楼、空地点与其他节次不套用 3–4 节非慎思楼特例', () async {
    SharedPreferences.setMockInitialValues({});
    final client = FixtureJwClient(
      kbList: [
        yangjiangCourse(
          kcmc: '慎思楼课程',
          lh: '慎思楼',
          cdmc: '301',
          xqj: '1',
          jcs: '3-4',
        ),
        yangjiangCourse(kcmc: '空地点课程', lh: '', cdmc: '', xqj: '2', jcs: '3-4'),
        yangjiangCourse(
          kcmc: '一二节课程',
          lh: '博学楼',
          cdmc: 'A302',
          xqj: '3',
          jcs: '1-2',
        ),
        yangjiangCourse(
          kcmc: '七八节课程',
          lh: '博学楼',
          cdmc: 'B203',
          xqj: '4',
          jcs: '7-8',
        ),
      ],
    );
    await client.ready;
    final container = containerWith(client);

    final timetable = await container.read(timetableProvider.future);
    final byName = {for (final c in timetable.courses) c.kcmc: c};

    expect(byName.keys, hasLength(4));
    expect(byName['慎思楼课程']!.effectiveTime!.label, '10:20-12:00');
    expect(byName['空地点课程']!.effectiveTime!.label, '10:20-12:00');
    expect(byName['一二节课程']!.effectiveTime!.label, '08:10-09:50');
    expect(byName['七八节课程']!.effectiveTime!.label, '16:20-17:55');
  });

  test('无节次实践课即使地点为非慎思楼也不触发特例', () async {
    SharedPreferences.setMockInitialValues({});
    final client = FixtureJwClient(
      kbList: const [],
      sjkList: [
        {
          'kcmc': '合成实践课',
          'jsxm': '合成教师',
          'jxdd': '博学楼 A302',
          'qsjsz': '1-16周',
          'lh': '博学楼',
          'cdmc': 'A302',
        },
      ],
    );
    await client.ready;
    final container = containerWith(client);

    final timetable = await container.read(timetableProvider.future);
    expect(timetable.sjk, hasLength(1));
    final practice = timetable.sjk.single;
    expect(practice.isScheduled, isFalse);
    expect(practice.effectiveTime, isNull);
  });

  test('用户添加的同名地点自定义课程沿用基础作息，不触发特例', () async {
    final term = TermUtils.currentTerm();
    final custom = CourseEntry(
      kcmc: '用户自定义课程',
      room: '博学楼 A302',
      weekday: 4,
      startSection: 3,
      endSection: 4,
      zcd: '1-16周',
      weeks: {for (var w = 1; w <= 16; w++) w},
    );
    SharedPreferences.setMockInitialValues({
      CustomCourseStore.keyOf(term): jsonEncode([custom.toJson()]),
    });
    final client = FixtureJwClient(kbList: [yangjiangCourse(kcmc: '教务课程')]);
    await client.ready;
    final container = containerWith(client);

    final timetable = await container.read(timetableProvider.future);
    final imported = timetable.courses.firstWhere((c) => c.kcmc == '教务课程');
    final added = timetable.courses.firstWhere((c) => c.kcmc == '用户自定义课程');
    expect(imported.effectiveTime!.label, '10:10-11:40');
    expect(added.effectiveTime!.label, '10:20-12:00');
  });

  test('湖光与海滨指定楼栋和场地在 3–4 / 7–8 节命中特例，普通地点沿用基础表', () async {
    SharedPreferences.setMockInitialValues({});
    final cases =
        <
          ({
            String name,
            String xqmc,
            String xqh1,
            String lh,
            String cdmc,
            String jcs,
            String expected,
          })
        >[
          (
            name: '湖光广学楼3-4',
            xqmc: '湖光校区',
            xqh1: '',
            lh: '',
            cdmc: '广学楼A101',
            jcs: '3-4',
            expected: '10:05-11:35',
          ),
          (
            name: '湖光广学楼7-8',
            xqmc: '湖光校区',
            xqh1: '',
            lh: '',
            cdmc: '广学楼A101',
            jcs: '7-8',
            expected: '16:25-17:50',
          ),
          (
            name: '湖光明德楼3-4',
            xqmc: '',
            xqh1: '湖光校区',
            lh: '',
            cdmc: '明德楼B203',
            jcs: '3-4',
            expected: '10:05-11:35',
          ),
          (
            name: '湖光明德楼7-8',
            xqmc: '湖光',
            xqh1: '',
            lh: '',
            cdmc: '明德楼B203',
            jcs: '7-8',
            expected: '16:25-17:50',
          ),
          (
            name: '海滨实验楼3-4',
            xqmc: '海滨校区',
            xqh1: '',
            lh: '',
            cdmc: '实验楼301',
            jcs: '3-4',
            expected: '10:05-11:35',
          ),
          (
            name: '海滨实验楼7-8',
            xqmc: '',
            xqh1: '海滨校区',
            lh: '',
            cdmc: '实验楼301',
            jcs: '7-8',
            expected: '16:25-17:50',
          ),
          (
            name: '海滨实验楼简写3-4',
            xqmc: '海滨校区',
            xqh1: '',
            lh: '',
            cdmc: '实506-1计算机（2）室',
            jcs: '3-4',
            expected: '10:05-11:35',
          ),
          (
            name: '海滨运动场7-8',
            xqmc: '海滨校区',
            xqh1: '',
            lh: '',
            cdmc: '东区篮球场',
            jcs: '7-8',
            expected: '16:25-17:50',
          ),
          (
            name: '海滨方位词3-4',
            xqmc: '海滨校区',
            xqh1: '',
            lh: '',
            cdmc: '教学楼东面',
            jcs: '3-4',
            expected: '10:05-11:35',
          ),
          (
            name: '湖光普通教室3-4',
            xqmc: '湖光校区',
            xqh1: '',
            lh: '',
            cdmc: '教学楼A101',
            jcs: '3-4',
            expected: '10:15-11:50',
          ),
          (
            name: '海滨普通教室7-8',
            xqmc: '海滨校区',
            xqh1: '',
            lh: '',
            cdmc: '教学楼B201',
            jcs: '7-8',
            expected: '16:30-18:05',
          ),
        ];
    final client = FixtureJwClient(
      kbList: [
        for (final c in cases)
          yangjiangCourse(
            kcmc: c.name,
            xqmc: c.xqmc,
            xqh1: c.xqh1,
            xqhId: '',
            lh: c.lh,
            cdmc: c.cdmc,
            jcs: c.jcs,
          ),
      ],
    );
    await client.ready;
    final container = containerWith(client);

    final timetable = await container.read(timetableProvider.future);
    final byName = {for (final c in timetable.courses) c.kcmc: c};
    expect(byName.keys, hasLength(cases.length));
    for (final c in cases) {
      expect(byName[c.name]!.effectiveTime!.label, c.expected, reason: c.name);
    }
  });

  test('同一地点换校区不串用规则', () async {
    SharedPreferences.setMockInitialValues({});
    final cases =
        <
          ({String name, String xqmc, String cdmc, String jcs, String expected})
        >[
          (
            name: '海滨实验楼',
            xqmc: '海滨校区',
            cdmc: '实验楼301',
            jcs: '3-4',
            expected: '10:05-11:35',
          ),
          (
            name: '湖光同名实验楼',
            xqmc: '湖光校区',
            cdmc: '实验楼301',
            jcs: '3-4',
            expected: '10:15-11:50',
          ),
          (
            name: '湖光广学楼',
            xqmc: '湖光校区',
            cdmc: '广学楼A101',
            jcs: '7-8',
            expected: '16:25-17:50',
          ),
          (
            name: '海滨同名广学楼',
            xqmc: '海滨校区',
            cdmc: '广学楼A101',
            jcs: '7-8',
            expected: '16:30-18:05',
          ),
          (
            name: '海滨实简写',
            xqmc: '海滨校区',
            cdmc: '实506-1计算机（2）室',
            jcs: '3-4',
            expected: '10:05-11:35',
          ),
          (
            name: '湖光实简写',
            xqmc: '湖光校区',
            cdmc: '实506-1计算机（2）室',
            jcs: '3-4',
            expected: '10:15-11:50',
          ),
        ];
    final client = FixtureJwClient(
      kbList: [
        for (final c in cases)
          yangjiangCourse(
            kcmc: c.name,
            xqmc: c.xqmc,
            xqh1: '',
            xqhId: '',
            lh: '',
            cdmc: c.cdmc,
            jcs: c.jcs,
          ),
      ],
    );
    await client.ready;
    final container = containerWith(client);

    final timetable = await container.read(timetableProvider.future);
    final byName = {for (final c in timetable.courses) c.kcmc: c};
    expect(byName.keys, hasLength(cases.length));
    for (final c in cases) {
      expect(byName[c.name]!.effectiveTime!.label, c.expected, reason: c.name);
    }
  });

  test('湖光与海滨场地特例在断网重开后保持相同时间', () async {
    SharedPreferences.setMockInitialValues({});
    final online = FixtureJwClient(
      kbList: [
        yangjiangCourse(
          kcmc: '湖光广学楼',
          xqmc: '湖光校区',
          xqh1: '',
          xqhId: '',
          lh: '',
          cdmc: '广学楼A101',
          jcs: '3-4',
        ),
        yangjiangCourse(
          kcmc: '海滨实验楼',
          xqmc: '海滨校区',
          xqh1: '',
          xqhId: '',
          lh: '',
          cdmc: '实验楼301',
          jcs: '7-8',
        ),
      ],
    );
    await online.ready;
    late final Map<String, String> firstTimes;
    final first = ProviderContainer(overrides: overridesFor(online));
    try {
      final initial = await first.read(timetableProvider.future);
      firstTimes = {
        for (final c in initial.courses) c.kcmc: c.effectiveTime!.label,
      };
    } finally {
      first.dispose();
    }
    expect(firstTimes, {'湖光广学楼': '10:05-11:35', '海滨实验楼': '16:25-17:50'});

    final offline = FixtureJwClient(kbList: const [], offline: true);
    await offline.ready;
    final second = ProviderContainer(overrides: overridesFor(offline));
    addTearDown(second.dispose);
    final reopened = await second.read(timetableProvider.future);
    final reopenedTimes = {
      for (final c in reopened.courses) c.kcmc: c.effectiveTime!.label,
    };
    expect(reopenedTimes, firstTimes);
    expect(offline.requests, isEmpty);
  });

  test('单节、跨段连堂与不同周次不扩大错峰范围且不合并时间边界', () async {
    SharedPreferences.setMockInitialValues({});
    final client = FixtureJwClient(
      kbList: [
        yangjiangCourse(
          kcmc: '单节三',
          xqmc: '湖光校区',
          xqhId: '',
          lh: '',
          cdmc: '广学楼A101',
          xqj: '1',
          jcs: '3',
        ),
        yangjiangCourse(
          kcmc: '跨段一至四',
          xqmc: '湖光校区',
          xqhId: '',
          lh: '',
          cdmc: '广学楼A101',
          xqj: '2',
          jcs: '1-4',
        ),
        yangjiangCourse(
          kcmc: '跨段六至八',
          xqmc: '湖光校区',
          xqhId: '',
          lh: '',
          cdmc: '明德楼B203',
          xqj: '4',
          jcs: '6-8',
        ),
        yangjiangCourse(
          kcmc: '同段连堂',
          xqmc: '湖光校区',
          xqhId: '',
          lh: '',
          cdmc: '广学楼A101',
          xqj: '3',
          jcs: '1-2',
        ),
        yangjiangCourse(
          kcmc: '同段连堂',
          xqmc: '湖光校区',
          xqhId: '',
          lh: '',
          cdmc: '广学楼A101',
          xqj: '3',
          jcs: '3-4',
        ),
        yangjiangCourse(
          kcmc: '跨周连堂',
          xqmc: '湖光校区',
          xqhId: '',
          lh: '',
          cdmc: '广学楼A101',
          xqj: '5',
          jcs: '1-2',
          zcd: '1-8周',
        ),
        yangjiangCourse(
          kcmc: '跨周连堂',
          xqmc: '湖光校区',
          xqhId: '',
          lh: '',
          cdmc: '广学楼A101',
          xqj: '5',
          jcs: '3-4',
          zcd: '9-16周',
        ),
      ],
    );
    await client.ready;
    final container = containerWith(client);

    final timetable = await container.read(timetableProvider.future);
    expect(timetable.courses, hasLength(7));
    final byKey = {
      for (final c in timetable.courses)
        '${c.kcmc}|${c.startSection}-${c.endSection}|${c.zcd}': c,
    };
    expect(byKey['单节三|3-3|1-16周']!.effectiveTime!.label, '10:15-11:00');
    expect(byKey['跨段一至四|1-4|1-16周']!.effectiveTime!.label, '08:10-11:50');
    expect(byKey['跨段六至八|6-8|1-16周']!.effectiveTime!.label, '15:20-18:05');
    expect(byKey['同段连堂|1-2|1-16周']!.effectiveTime!.label, '08:10-09:45');
    expect(byKey['同段连堂|3-4|1-16周']!.effectiveTime!.label, '10:05-11:35');
    expect(byKey['跨周连堂|1-2|1-8周']!.effectiveTime!.label, '08:10-09:45');
    expect(byKey['跨周连堂|3-4|9-16周']!.effectiveTime!.label, '10:05-11:35');
    expect(byKey['跨周连堂|1-2|1-8周']!.weeks, {for (var w = 1; w <= 8; w++) w});
    expect(byKey['跨周连堂|3-4|9-16周']!.weeks, {for (var w = 9; w <= 16; w++) w});
  });

  test('教务周次与节次兼容参考合法格式并保留学业匹配所需的原课名', () async {
    SharedPreferences.setMockInitialValues({});
    final cases = <(String, String, Set<int>)>[
      ('多段周次', '1-5周,8-16周', {1, 2, 3, 4, 5, 8, 9, 10, 11, 12, 13, 14, 15, 16}),
      ('中文顿号', '11、13周', {11, 13}),
      ('范围单周', '11~13周(单)', {11, 13}),
      ('至字单周', '11至13周(单)', {11, 13}),
      ('全角单周', '11～13周（单周）', {11, 13}),
      ('周数前缀', '周数：11-13周', {11, 12, 13}),
      ('分段双周', '3周,6-8周(双)', {3, 6, 8}),
      ('单周分段', '2周,7-11周(单)', {2, 7, 9, 11}),
    ];
    final client = FixtureJwClient(
      kbList: [
        for (final c in cases)
          yangjiangCourse(
            kcmc: c.$1,
            zcd: c.$2,
            xqj: '1',
            jcs: '1-2',
            lh: '慎思楼',
          ),
        yangjiangCourse(
          kcmc: '（网络课）合成通识课',
          zcd: '3周,6-8周(双)',
          xqj: '2',
          jcs: '第3-4节',
          lh: '慎思楼',
          cdmc: 'A101(多)',
        ),
      ],
    );
    await client.ready;
    final container = containerWith(client);

    final timetable = await container.read(timetableProvider.future);
    expect(timetable.courses, hasLength(cases.length + 1));
    final byName = {for (final c in timetable.courses) c.kcmc: c};
    for (final c in cases) {
      expect(byName[c.$1]!.weeks, c.$3, reason: c.$1);
    }
    final original = byName['（网络课）合成通识课']!;
    expect(original.zcd, '3周,6-8周(双)');
    expect(original.position, '慎思楼 A101(多)');
    expect(original.effectiveTime?.label, '10:20-12:00');
  });

  test('刷新收到全部损坏的排课行时保留已有课表', () async {
    SharedPreferences.setMockInitialValues({});
    final client = FixtureJwClient(kbList: [yangjiangCourse()]);
    await client.ready;
    final container = containerWith(client);
    await container.read(timetableProvider.future);
    client.kbList.single['jcs'] = '未知';
    await expectLater(
      container.read(timetableProvider.notifier).refresh(),
      throwsA(isA<FormatException>()),
    );
    final saved = container.read(timetableProvider).requireValue;
    expect(saved.courses.single.startSection, 3);
  });

  test('非法周次、节次和星期记录不进入有效课表', () async {
    SharedPreferences.setMockInitialValues({});
    final client = FixtureJwClient(
      kbList: [
        yangjiangCourse(kcmc: '有效课程', zcd: '1-2周', xqj: '2', jcs: '3-4'),
        yangjiangCourse(kcmc: '坏周次1', zcd: '11周,未知'),
        yangjiangCourse(kcmc: '坏周次2', zcd: '11垃圾13周'),
        yangjiangCourse(kcmc: '坏周次3', zcd: '13-11周'),
        yangjiangCourse(kcmc: '坏周次4', zcd: '0周'),
        yangjiangCourse(kcmc: '坏节次1', jcs: '1,3'),
        yangjiangCourse(kcmc: '坏节次2', jcs: '1.5'),
        yangjiangCourse(kcmc: '坏节次3', jcs: '4-3'),
        yangjiangCourse(zcd: '1-999999999999999999999周'),
        yangjiangCourse(jcs: '999999999999999999999'),
        yangjiangCourse(kcmc: '坏星期', xqj: '1.5'),
      ],
    );
    await client.ready;
    final container = containerWith(client);

    final timetable = await container.read(timetableProvider.future);
    expect(timetable.courses, hasLength(1));
    expect(timetable.courses.single.kcmc, '有效课程');
    expect(timetable.courses.single.weeks, {1, 2});
    expect(timetable.courses.single.effectiveTime?.label, '10:10-11:40');
  });
}
