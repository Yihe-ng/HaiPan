import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jw_app/api/jw_apis.dart';
import 'package:jw_app/gdou/gdou_campus.dart';
import 'package:jw_app/models/models.dart';
import 'package:jw_app/providers/data_providers.dart';
import 'package:jw_app/util/term_utils.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures/gdou_fixtures.dart';

void main() {
  setUpGdouTests();

  test('湖光普通课程从教务作息读取实际时间', () async {
    SharedPreferences.setMockInitialValues({});
    final client = FixtureJwClient(
      kbList: [yangjiangCourse(xqmc: '湖光校区', xqhId: '', jcs: '1')],
      sectionRows: [
        {'jcmc': '1', 'qssj': '08:20:00', 'jssj': '09:05:00'},
      ],
    );
    final container = containerWith(client);
    final timetable = await container.read(timetableProvider.future);
    expect(timetable.courses.single.effectiveTime?.label, '08:20-09:05');
  });

  test('动态作息跳过缺少时刻的占位行，保留已连续的有效节次', () async {
    SharedPreferences.setMockInitialValues({});
    final client = FixtureJwClient(
      kbList: [yangjiangCourse(xqmc: '湖光校区', xqhId: '', jcs: '1')],
      sectionRows: [
        {'jcmc': '1', 'qssj': '08:20', 'jssj': '09:05'},
        {'jcmc': '2', 'qssj': '09:10', 'jssj': '09:55'},
        {'jcmc': '3', 'qssj': '', 'jssj': ''},
      ],
    );
    final container = containerWith(client);
    final timetable = await container.read(timetableProvider.future);
    expect(timetable.courses.single.effectiveTime?.label, '08:20-09:05');
  });

  test('教务作息故障时保留同校区的有效缓存，切换校区则使用对应预设', () async {
    SharedPreferences.setMockInitialValues({});
    final client = FixtureJwClient(
      kbList: [yangjiangCourse(xqmc: '湖光校区', xqhId: '', jcs: '1')],
      sectionRows: [
        {'jcmc': '1', 'qssj': '08:20', 'jssj': '09:05'},
      ],
    );
    final container = containerWith(client);
    expect(
      (await container.read(timetableProvider.future))
          .courses
          .single
          .effectiveTime
          ?.label,
      '08:20-09:05',
    );

    Future<String?> refreshTime() async {
      await container.read(timetableProvider.notifier).refresh();
      return container
          .read(timetableProvider)
          .requireValue
          .courses
          .single
          .effectiveTime
          ?.label;
    }

    client.sectionRows = [];
    expect(await refreshTime(), '08:20-09:05', reason: '空表');
    client.sectionRows = [
      {'jcmc': '1', 'qssj': '25:00', 'jssj': '09:05'},
    ];
    expect(await refreshTime(), '08:20-09:05', reason: '错误时刻');
    client.sectionRequestTimesOut = true;
    expect(await refreshTime(), '08:20-09:05', reason: '教务超时');
    client.kbList[0] = yangjiangCourse(xqmc: '海滨', xqhId: '', jcs: '1');
    expect(await refreshTime(), '08:10-08:55', reason: '其他校区无有效缓存');
  });

  test('海滨指定编号无有效作息时可使用空编号重试', () async {
    SharedPreferences.setMockInitialValues({});
    final client = FixtureJwClient(
      kbList: [
        yangjiangCourse(xqmc: '海滨校区', xqhId: 'fixture-haibin', jcs: '1'),
      ],
      sectionRows: [
        {'jcmc': '1', 'qssj': '08:25', 'jssj': '09:10'},
      ],
    )..rejectExplicitCampusId = true;
    final container = containerWith(client);
    final timetable = await container.read(timetableProvider.future);
    expect(timetable.courses.single.effectiveTime?.label, '08:25-09:10');
  });

  test('多数校区决定时间栏，少数校区保留自己的时间，未知课程使用默认', () async {
    SharedPreferences.setMockInitialValues({});
    final client = FixtureJwClient(
      kbList: [
        yangjiangCourse(kcmc: '阳江普通', jcs: '1', lh: '慎思楼'),
        yangjiangCourse(
          kcmc: '湖光甲',
          jcs: '1',
          xqmc: '湖光',
          xqhId: 'fixture-huguang',
        ),
        yangjiangCourse(
          kcmc: '湖光乙',
          jcs: '1',
          xqmc: '湖光',
          xqhId: 'fixture-huguang',
        ),
        yangjiangCourse(kcmc: '未知', jcs: '1', xqhId: ''),
      ],
      sectionRowsById: {
        'fixture-huguang': [
          {'jcmc': '1', 'qssj': '08:20', 'jssj': '09:05'},
        ],
      },
    );

    final container = containerWith(client);
    final timetable = await container.read(timetableProvider.future);
    expect(timetable.timeForSection(1)?.startLabel, '08:20');
    final times = {
      for (final course in timetable.courses)
        course.kcmc: course.effectiveTime?.label,
    };
    expect(times, {
      '阳江普通': '08:10-08:55',
      '湖光甲': '08:20-09:05',
      '湖光乙': '08:20-09:05',
      '未知': '08:20-09:05',
    });
  });

  test('断网重开课表仍从缓存得到同一有效时间并保留排课字段', () async {
    SharedPreferences.setMockInitialValues({});
    final online = FixtureJwClient(kbList: [yangjiangCourse()]);
    await online.ready;
    final first = ProviderContainer(overrides: overridesFor(online));
    try {
      final initial = await first.read(timetableProvider.future);
      expect(initial.courses.single.effectiveTime!.label, '10:10-11:40');
    } finally {
      first.dispose();
    }

    final offline = FixtureJwClient(kbList: const [], offline: true);
    await offline.ready;
    final second = ProviderContainer(overrides: overridesFor(offline));
    addTearDown(second.dispose);

    final reopened = await second.read(timetableProvider.future);
    expect(reopened.courses, hasLength(1));
    final course = reopened.courses.single;
    expect(course.weekday, 2);
    expect(course.startSection, 3);
    expect(course.endSection, 4);
    expect(course.zcd, '1-16周');
    expect(course.effectiveTime, isNotNull);
    expect(course.effectiveTime!.startLabel, '10:10');
    expect(course.effectiveTime!.endLabel, '11:40');
    expect(offline.requests, isEmpty);
  });

  test('旧缓存可立即打开，并在后台刷新后补齐阳江有效时间', () async {
    final term = TermUtils.currentTerm();
    final cacheKey = TimetableNotifier.keyOf(term);
    final legacyJson = jsonEncode({
      'courses': [
        {
          'kcmc': '合成课程',
          'teacher': '合成教师',
          'room': 'A302',
          'weekday': 2,
          'startSection': 3,
          'endSection': 4,
          'zcd': '1-16周',
          'weeks': [for (var w = 1; w <= 16; w++) w],
        },
      ],
      'sjk': <dynamic>[],
      'student': <String, dynamic>{},
    });
    SharedPreferences.setMockInitialValues({
      cacheKey: legacyJson,
      'cache_ts_$cacheKey': DateTime.now().millisecondsSinceEpoch,
      'cache_timetable_schema': '2',
    });
    final gate = Completer<void>();
    final client = FixtureJwClient(kbList: [yangjiangCourse()]);
    client.gate = gate;
    await client.ready;
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    final container = containerWith(client);

    final opened = await container.read(timetableProvider.future);
    expect(opened.courses, hasLength(1));
    expect(opened.courses.single.kcmc, '合成课程');
    expect(opened.courses.single.effectiveTime?.label, '10:15-11:50');

    gate.complete();
    var latest = container.read(timetableProvider).valueOrNull ?? opened;
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (latest.courses.single.effectiveTime?.label != '10:10-11:40' &&
        DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      latest = container.read(timetableProvider).valueOrNull ?? latest;
    }

    expect(latest.courses.single.effectiveTime?.label, '10:10-11:40');
    final offline = FixtureJwClient(kbList: [], offline: true);
    final reopened = await containerWith(offline)
        .read(timetableProvider.future);
    expect(reopened.courses.single.effectiveTime?.label, '10:10-11:40');
    expect(offline.requests, isEmpty);
  });

  test('湖光指定编号无有效作息时也使用空编号重试', () async {
    SharedPreferences.setMockInitialValues({});
    final client = FixtureJwClient(
      kbList: [
        yangjiangCourse(
          kcmc: '湖光重试',
          xqmc: '湖光校区',
          xqhId: 'fixture-huguang',
          lh: '',
          jcs: '1',
        ),
      ],
      sectionRows: [
        {'jcmc': '1', 'qssj': '08:25', 'jssj': '09:10'},
      ],
    )..rejectExplicitCampusId = true;
    await client.ready;
    final container = containerWith(client);

    final timetable = await container.read(timetableProvider.future);
    expect(timetable.courses.single.effectiveTime?.label, '08:25-09:10');
  });

  test('阳江有编号时读取动态作息', () async {
    SharedPreferences.setMockInitialValues({});
    String hm(int minutes) =>
        '${(minutes ~/ 60).toString().padLeft(2, '0')}:'
        '${(minutes % 60).toString().padLeft(2, '0')}';
    final rows = [
      for (var i = 0; i < 10; i++)
        {
          'jcmc': '${i + 1}',
          'qssj': hm(8 * 60 + i * 50),
          'jssj': hm(8 * 60 + i * 50 + 45),
        },
    ];
    final client = FixtureJwClient(
      kbList: [yangjiangCourse(kcmc: '阳江动态', jcs: '1', lh: '慎思楼')],
      sectionRows: rows,
    );
    await client.ready;
    final container = containerWith(client);

    final timetable = await container.read(timetableProvider.future);
    expect(timetable.courses.single.effectiveTime?.label, '08:00-08:45');
  });

  test('阳江动态作息不足十行时回退预设', () async {
    SharedPreferences.setMockInitialValues({});
    final client = FixtureJwClient(
      kbList: [yangjiangCourse(kcmc: '阳江短表', jcs: '1', lh: '慎思楼')],
      sectionRows: [
        {'jcmc': '1', 'qssj': '08:00', 'jssj': '08:45'},
        {'jcmc': '2', 'qssj': '08:50', 'jssj': '09:35'},
      ],
    );
    await client.ready;
    final container = containerWith(client);

    final timetable = await container.read(timetableProvider.future);
    expect(timetable.courses.single.effectiveTime?.label, '08:10-08:55');
  });

  test('登录获取学籍时可跳过校区作息请求', () async {
    SharedPreferences.setMockInitialValues({});
    final client = FixtureJwClient(
      kbList: [
        yangjiangCourse(kcmc: '登录课', xqmc: '湖光校区', xqhId: '', jcs: '1'),
      ],
      sectionRows: [
        {'jcmc': '1', 'qssj': '08:20', 'jssj': '09:05'},
      ],
    );
    await client.ready;
    final container = containerWith(client);

    final timetable = await container
        .read(timetableApiProvider)
        .fetch(TermUtils.currentTerm(), includeSectionTimes: false);
    expect(timetable.student, isA<StudentInfo>());
    expect(timetable.courses.single.effectiveTime?.label, '08:10-08:55');
    expect(
      client.requests.where((path) => path.contains('xskbcx_cxRjc')),
      isEmpty,
    );
  });

  test('课表失效后，未完成的首次请求不能写回旧账号课表', () async {
    SharedPreferences.setMockInitialValues({});
    final started = Completer<void>();
    final gate = Completer<void>();
    final client = FixtureJwClient(kbList: [yangjiangCourse()])
      ..timetableGate = gate
      ..timetableRequestStarted = started;
    await client.ready;
    final container = ProviderContainer(overrides: overridesFor(client));
    final key = TimetableNotifier.keyOf(TermUtils.currentTerm());
    final pending = container.read(timetableProvider.future);
    await started.future.timeout(const Duration(seconds: 5));
    container.dispose();
    gate.complete();
    await pending.timeout(const Duration(seconds: 5));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(key), isNull);
  });

  test('后台刷新不覆盖同时进行的手选校区结果', () async {
    final term = TermUtils.currentTerm();
    final key = TimetableNotifier.keyOf(term);
    final cached = Timetable(
      courses: [
        CourseEntry(
          kcmc: '旧缓存未知课程',
          room: 'A302',
          building: '慎思楼',
          weekday: 2,
          startSection: 3,
          endSection: 4,
          zcd: '1-25周',
          weeks: {for (var w = 1; w <= 25; w++) w},
        ),
      ],
      sjk: const [],
      student: const StudentInfo(),
      needsCampusSelection: true,
    );
    SharedPreferences.setMockInitialValues({
      key: jsonEncode(cached.toJson()),
      '${key}_schema': '4',
      'cache_ts_$key': 0,
    });
    final requestStarted = Completer<void>();
    final refreshGate = Completer<void>();
    final client =
        FixtureJwClient(
            kbList: [
              yangjiangCourse(
                kcmc: '旧缓存未知课程',
                xqmc: '',
                xqh1: '',
                xqhId: '',
                lh: '慎思楼',
                cdmc: 'A302',
                xqj: '2',
                jcs: '3-4',
                zcd: '1-25周',
              ),
            ],
          )
          ..timetableGate = refreshGate
          ..timetableRequestStarted = requestStarted;
    await client.ready;
    addTearDown(() {
      if (!refreshGate.isCompleted) refreshGate.complete();
    });
    final container = containerWith(client);

    final initial = await container.read(timetableProvider.future);
    expect(initial.needsCampusSelection, isTrue);
    await requestStarted.future.timeout(const Duration(seconds: 5));
    await container
        .read(timetableProvider.notifier)
        .selectCampus(term, GdouCampus.yangjiang);
    var current = container.read(timetableProvider).requireValue;
    expect(current.selectedCampus, GdouCampus.yangjiang);
    expect(current.needsCampusSelection, isFalse);
    expect(current.courses.single.effectiveTime?.label, '10:20-12:00');

    refreshGate.complete();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    current = container.read(timetableProvider).requireValue;
    expect(current.selectedCampus, GdouCampus.yangjiang);
    expect(current.needsCampusSelection, isFalse);
    expect(current.courses.single.effectiveTime?.label, '10:20-12:00');
    final prefs = await SharedPreferences.getInstance();
    final saved = Timetable.fromJson(
      jsonDecode(prefs.getString(key)!) as Map<String, dynamic>,
    );
    expect(saved.selectedCampus, GdouCampus.yangjiang);
    expect(saved.needsCampusSelection, isFalse);
    expect(saved.courses.single.effectiveTime?.label, '10:20-12:00');
  });
}
