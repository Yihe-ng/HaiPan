import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jw_app/api/jw_apis.dart';
import 'package:jw_app/api/jw_client.dart';
import 'package:jw_app/api/jw_endpoints.dart';
import 'package:jw_app/gdou/gdou_campus.dart';
import 'package:jw_app/models/models.dart';
import 'package:jw_app/providers/data_providers.dart';
import 'package:jw_app/providers/session_provider.dart';
import 'package:jw_app/providers/settings_provider.dart';
import 'package:jw_app/theme/app_theme.dart';
import 'package:jw_app/ui/profile/section_times_page.dart';
import 'package:jw_app/ui/timetable/timetable_page.dart';
import 'package:jw_app/util/custom_course_store.dart';
import 'package:jw_app/util/section_times.dart';
import 'package:jw_app/util/term_utils.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 教务公开返回里明确的阳江校区编号（见拾光 gdou.js 固定版本）。
const _yangjiangCampusId = 'BBF8A51ACEA2144EE053768926D2788B';
const _pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');

void _mockPathProvider() {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_pathProviderChannel, (call) async {
        if (call.method == 'getApplicationSupportDirectory') {
          return Directory.systemTemp.path;
        }
        return null;
      });
}

class _FixtureJwClient extends JwClient {
  _FixtureJwClient({
    required this.kbList,
    this.sjkList = const [],
    this.offline = false,
    this.sectionRows = const [],
    this.sectionRowsById = const {},
  });

  final List<Map<String, dynamic>> kbList;
  final List<Map<String, dynamic>> sjkList;
  final bool offline;
  List<Map<String, dynamic>> sectionRows;
  bool rejectExplicitCampusId = false;
  bool sectionRequestTimesOut = false;
  final Map<String, List<Map<String, dynamic>>> sectionRowsById;
  final List<String> requests = [];
  Completer<void>? gate;
  Completer<void>? timetableGate;
  Completer<void>? timetableRequestStarted;

  @override
  Future<Response> postData(
    String path,
    Map<String, dynamic> data, {
    String? referer,
    ResponseType? responseType,
    bool sessionExpiryOn910 = true,
  }) async {
    requests.add(path);
    if (offline) {
      throw DioException(
        requestOptions: RequestOptions(path: path),
        type: DioExceptionType.connectionError,
        message: 'offline fixture',
      );
    }
    if (path == JwPaths.timetable && timetableGate != null) {
      final started = timetableRequestStarted;
      if (started != null && !started.isCompleted) started.complete();
      await timetableGate!.future;
    }
    if (gate != null) await gate!.future;
    final options = RequestOptions(path: path);
    if (path == JwPaths.timetable) {
      return Response(
        requestOptions: options,
        statusCode: 200,
        data: jsonEncode({
          'kbList': kbList,
          'sjkList': sjkList,
          'xsxx': <String, dynamic>{},
        }),
      );
    }
    if (path == '/kbcx/xskbcx_cxRjc.html?gnmkdm=N2151') {
      if (sectionRequestTimesOut) {
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.receiveTimeout,
        );
      }
      return Response(
        requestOptions: options,
        statusCode: 200,
        data: rejectExplicitCampusId && data['xqh_id'] != ''
            ? []
            : sectionRowsById[data['xqh_id']] ?? sectionRows,
      );
    }
    if (path.startsWith(JwPaths.calendar)) {
      return Response(requestOptions: options, statusCode: 200, data: '[]');
    }
    throw StateError('Unexpected request in fixture: $path');
  }
}

class _FixtureExams extends ExamsNotifier {
  @override
  Future<List<Exam>> build() async => [];
}

class _FakeSessionNotifier extends SessionNotifier {
  @override
  SessionState build() => const SessionState(status: SessionStatus.loggedOut);

  @override
  Future<void> mergeStudent(StudentInfo info) async {}
}

List<Override> _overridesFor(_FixtureJwClient client) => [
  jwClientProvider.overrideWithValue(client),
  timetableApiProvider.overrideWithValue(TimetableApi(client)),
  sessionProvider.overrideWith(_FakeSessionNotifier.new),
];

ProviderContainer _containerWith(_FixtureJwClient client) {
  final container = ProviderContainer(overrides: _overridesFor(client));
  addTearDown(container.dispose);
  return container;
}

Map<String, dynamic> _yangjiangCourse({
  String kcmc = '合成课程',
  String xqmc = '',
  String xqh1 = '',
  String xqhId = _yangjiangCampusId,
  String lh = '博学楼',
  String cdmc = 'A302',
  String xqj = '2',
  String jcs = '3-4',
  String zcd = '1-16周',
}) => {
  'kcmc': kcmc,
  'xm': '合成教师',
  'lh': lh,
  'cdmc': cdmc,
  'xqj': xqj,
  'jcs': jcs,
  'zcd': zcd,
  'xqmc': xqmc,
  'xqh1': xqh1,
  'xqh_id': xqhId,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    _mockPathProvider();
    SectionTimes.reset();
  });

  // 预期来自独立运行的拾光 3b83063，输入均为合成课表。
  final crosscheck = jsonDecode(
    File('test/fixtures/gdou_reference_courses.json').readAsStringSync(),
  ) as List;
  for (final raw in crosscheck.cast<Map<String, dynamic>>()) {
    test('拾光交叉验证 · ${raw['name']}', () async {
      SharedPreferences.setMockInitialValues({});
      final client = _FixtureJwClient(
        kbList: (raw['kbList'] as List).cast<Map<String, dynamic>>(),
        sectionRowsById: {
          for (final entry
              in (raw['sectionRowsById'] as Map<String, dynamic>).entries)
            entry.key: (entry.value as List).cast<Map<String, dynamic>>(),
        },
      );
      final timetable = await _containerWith(client)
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

  test('湖光普通课程从教务作息读取实际时间', () async {
    SharedPreferences.setMockInitialValues({});
    final client = _FixtureJwClient(
      kbList: [_yangjiangCourse(xqmc: '湖光校区', xqhId: '', jcs: '1')],
      sectionRows: [
        {'jcmc': '1', 'qssj': '08:20:00', 'jssj': '09:05:00'},
      ],
    );
    final container = _containerWith(client);
    final timetable = await container.read(timetableProvider.future);
    expect(timetable.courses.single.effectiveTime?.label, '08:20-09:05');
  });

  test('动态作息跳过缺少时刻的占位行，保留已连续的有效节次', () async {
    SharedPreferences.setMockInitialValues({});
    final client = _FixtureJwClient(
      kbList: [_yangjiangCourse(xqmc: '湖光校区', xqhId: '', jcs: '1')],
      sectionRows: [
        {'jcmc': '1', 'qssj': '08:20', 'jssj': '09:05'},
        {'jcmc': '2', 'qssj': '09:10', 'jssj': '09:55'},
        {'jcmc': '3', 'qssj': '', 'jssj': ''},
      ],
    );
    final container = _containerWith(client);
    final timetable = await container.read(timetableProvider.future);
    expect(timetable.courses.single.effectiveTime?.label, '08:20-09:05');
  });

  test('教务作息故障时保留同校区的有效缓存，切换校区则使用对应预设', () async {
    SharedPreferences.setMockInitialValues({});
    final client = _FixtureJwClient(
      kbList: [_yangjiangCourse(xqmc: '湖光校区', xqhId: '', jcs: '1')],
      sectionRows: [
        {'jcmc': '1', 'qssj': '08:20', 'jssj': '09:05'},
      ],
    );
    final container = _containerWith(client);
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
    client.kbList[0] = _yangjiangCourse(xqmc: '海滨', xqhId: '', jcs: '1');
    expect(await refreshTime(), '08:10-08:55', reason: '其他校区无有效缓存');
  });

  test('海滨指定编号无有效作息时可使用空编号重试', () async {
    SharedPreferences.setMockInitialValues({});
    final client = _FixtureJwClient(
      kbList: [
        _yangjiangCourse(xqmc: '海滨校区', xqhId: 'fixture-haibin', jcs: '1'),
      ],
      sectionRows: [
        {'jcmc': '1', 'qssj': '08:25', 'jssj': '09:10'},
      ],
    )..rejectExplicitCampusId = true;
    final container = _containerWith(client);
    final timetable = await container.read(timetableProvider.future);
    expect(timetable.courses.single.effectiveTime?.label, '08:25-09:10');
  });

  test('多数校区决定时间栏，少数校区保留自己的时间，未知课程使用默认', () async {
    SharedPreferences.setMockInitialValues({});
    final client = _FixtureJwClient(
      kbList: [
        _yangjiangCourse(kcmc: '阳江普通', jcs: '1', lh: '慎思楼'),
        _yangjiangCourse(
          kcmc: '湖光甲',
          jcs: '1',
          xqmc: '湖光',
          xqhId: 'fixture-huguang',
        ),
        _yangjiangCourse(
          kcmc: '湖光乙',
          jcs: '1',
          xqmc: '湖光',
          xqhId: 'fixture-huguang',
        ),
        _yangjiangCourse(kcmc: '未知', jcs: '1', xqhId: ''),
      ],
      sectionRowsById: {
        'fixture-huguang': [
          {'jcmc': '1', 'qssj': '08:20', 'jssj': '09:05'},
        ],
      },
    );

    final container = _containerWith(client);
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

  testWidgets('作息设置恢复默认后显示教务基础时间', (tester) async {
    SharedPreferences.setMockInitialValues({
      'settings_section_times_manual': '1=08:30-09:15',
    });
    final client = _FixtureJwClient(
      kbList: [_yangjiangCourse(xqmc: '湖光', xqhId: '', jcs: '1')],
      sectionRows: [
        {'jcmc': '1', 'qssj': '08:20', 'jssj': '09:05'},
      ],
    );
    await client.ready;
    final container = _containerWith(client);
    await container.read(settingsProvider.notifier).load();
    await container.read(timetableProvider.future);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light,
          home: const SectionTimesPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('08:30'), findsOneWidget);
    final reset = find.text('恢复默认作息');
    await tester.ensureVisible(reset);
    await tester.pumpAndSettle();
    await tester.tap(reset);
    await tester.pumpAndSettle();
    await tester.tap(find.text('恢复'));
    await tester.pumpAndSettle();
    expect(find.text('08:20'), findsOneWidget);
    expect(find.text('08:30'), findsNothing);
  });

  testWidgets('全部有效课程校区未知时可手选阳江并打开正确详情', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final client = _FixtureJwClient(
      kbList: [_yangjiangCourse(xqhId: '', lh: '慎思楼')],
    );
    await client.ready;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ..._overridesFor(client),
          termProvider('timetable')
              .overrideWith((ref) => const Term('2024', '12')),
          partnerSnapshotProvider.overrideWith((ref) => const Stream.empty()),
          examsProvider.overrideWith(_FixtureExams.new),
        ],
        child: MaterialApp(theme: AppTheme.light, home: const TimetablePage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('选择课表校区'), findsOneWidget);
    for (final label in ['湖光校区', '海滨校区', '阳江校区']) {
      expect(find.text(label), findsOneWidget);
    }
    await tester.tap(find.text('阳江校区'));
    await tester.pumpAndSettle();
    expect(find.text('选择课表校区'), findsNothing);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(TimetablePage)),
    );
    await container.read(timetableProvider.notifier).refresh();
    await tester.pumpAndSettle();
    expect(find.text('选择课表校区'), findsNothing);
    expect(
      container
          .read(timetableProvider)
          .requireValue
          .courses
          .single
          .effectiveTime
          ?.label,
      '10:20-12:00',
    );
    await tester.tap(find.text('合成课程'));
    await tester.pumpAndSettle();
    expect(find.text('星期二 第3-4节，10:20-12:00'), findsOneWidget);
  });

  for (final scenario in ['取消选择', '空课表', '部分校区未知']) {
    testWidgets('$scenario时不重复弹出校区选择', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final client = _FixtureJwClient(
        kbList: [
          if (scenario != '空课表') _yangjiangCourse(xqhId: ''),
          if (scenario == '部分校区未知')
            _yangjiangCourse(kcmc: '已知课程', xqmc: '湖光', xqhId: ''),
        ],
      );
      await client.ready;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ..._overridesFor(client),
            termProvider('timetable')
                .overrideWith((ref) => const Term('2024', '12')),
            partnerSnapshotProvider.overrideWith((ref) => const Stream.empty()),
            examsProvider.overrideWith(_FixtureExams.new),
          ],
          child: MaterialApp(
            theme: AppTheme.light,
            home: const TimetablePage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      if (scenario == '取消选择') {
        expect(find.text('选择课表校区'), findsOneWidget);
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(find.text('合成课程'), findsOneWidget);
        final container = ProviderScope.containerOf(
          tester.element(find.byType(TimetablePage)),
        );
        await container.read(timetableProvider.notifier).refresh();
        await tester.pumpAndSettle();
        expect(find.text('合成课程'), findsOneWidget);
      }
      expect(find.text('选择课表校区'), findsNothing);
    });
  }

  test('阳江编号明确的非慎思楼 3–4 节课程，有效时间为 10:10–11:40 并保留原排课字段', () async {
    SharedPreferences.setMockInitialValues({});
    final client = _FixtureJwClient(kbList: [_yangjiangCourse()]);
    await client.ready;
    final container = _containerWith(client);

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

  testWidgets('打开阳江非慎思楼 3–4 节课程详情，显示 10:10–11:40 及原星期、节次、周次', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final client = _FixtureJwClient(kbList: [_yangjiangCourse()]);
    await client.ready;

    await tester.pumpWidget(
      ProviderScope(
        overrides: _overridesFor(client),
        child: MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) {
                final timetable = ref.watch(timetableProvider).valueOrNull;
                if (timetable == null || timetable.courses.isEmpty) {
                  return const SizedBox.shrink();
                }
                final course = timetable.courses.first;
                return Center(
                  child: TextButton(
                    onPressed: () => showCourseDetail(context, course),
                    child: const Text('打开课程详情'),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('打开课程详情'), findsOneWidget);

    await tester.tap(find.text('打开课程详情'));
    await tester.pumpAndSettle();

    expect(find.text('合成课程'), findsOneWidget);
    expect(find.text('星期二 第3-4节，10:10-11:40'), findsOneWidget);
    expect(find.text('1-16周'), findsOneWidget);
    expect(find.text('博学楼 A302'), findsOneWidget);
  });

  test('断网重开课表仍从缓存得到同一有效时间并保留排课字段', () async {
    SharedPreferences.setMockInitialValues({});
    final online = _FixtureJwClient(kbList: [_yangjiangCourse()]);
    await online.ready;
    final first = ProviderContainer(overrides: _overridesFor(online));
    try {
      final initial = await first.read(timetableProvider.future);
      expect(initial.courses.single.effectiveTime!.label, '10:10-11:40');
    } finally {
      first.dispose();
    }

    final offline = _FixtureJwClient(kbList: const [], offline: true);
    await offline.ready;
    final second = ProviderContainer(overrides: _overridesFor(offline));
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

  test('阳江慎思楼、空地点与其他节次不套用 3–4 节非慎思楼特例', () async {
    SharedPreferences.setMockInitialValues({});
    final client = _FixtureJwClient(
      kbList: [
        _yangjiangCourse(
          kcmc: '慎思楼课程',
          lh: '慎思楼',
          cdmc: '301',
          xqj: '1',
          jcs: '3-4',
        ),
        _yangjiangCourse(kcmc: '空地点课程', lh: '', cdmc: '', xqj: '2', jcs: '3-4'),
        _yangjiangCourse(
          kcmc: '一二节课程',
          lh: '博学楼',
          cdmc: 'A302',
          xqj: '3',
          jcs: '1-2',
        ),
        _yangjiangCourse(
          kcmc: '七八节课程',
          lh: '博学楼',
          cdmc: 'B203',
          xqj: '4',
          jcs: '7-8',
        ),
      ],
    );
    await client.ready;
    final container = _containerWith(client);

    final timetable = await container.read(timetableProvider.future);
    final byName = {for (final c in timetable.courses) c.kcmc: c};

    expect(byName.keys, hasLength(4));
    expect(byName['慎思楼课程']!.effectiveTime!.label, '10:20-12:00');
    expect(byName['空地点课程']!.effectiveTime!.label, '10:20-12:00');
    expect(byName['一二节课程']!.effectiveTime!.label, '08:10-09:50');
    expect(byName['七八节课程']!.effectiveTime!.label, '16:20-17:55');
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
    final client = _FixtureJwClient(kbList: [_yangjiangCourse()]);
    client.gate = gate;
    await client.ready;
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    final container = _containerWith(client);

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
    final offline = _FixtureJwClient(kbList: [], offline: true);
    final reopened = await _containerWith(offline)
        .read(timetableProvider.future);
    expect(reopened.courses.single.effectiveTime?.label, '10:10-11:40');
    expect(offline.requests, isEmpty);
  });

  test('无节次实践课即使地点为非慎思楼也不触发特例', () async {
    SharedPreferences.setMockInitialValues({});
    final client = _FixtureJwClient(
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
    final container = _containerWith(client);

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
    final client = _FixtureJwClient(kbList: [_yangjiangCourse(kcmc: '教务课程')]);
    await client.ready;
    final container = _containerWith(client);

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
    final client = _FixtureJwClient(
      kbList: [
        for (final c in cases)
          _yangjiangCourse(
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
    final container = _containerWith(client);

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
    final client = _FixtureJwClient(
      kbList: [
        for (final c in cases)
          _yangjiangCourse(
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
    final container = _containerWith(client);

    final timetable = await container.read(timetableProvider.future);
    final byName = {for (final c in timetable.courses) c.kcmc: c};
    expect(byName.keys, hasLength(cases.length));
    for (final c in cases) {
      expect(byName[c.name]!.effectiveTime!.label, c.expected, reason: c.name);
    }
  });

  test('湖光与海滨场地特例在断网重开后保持相同时间', () async {
    SharedPreferences.setMockInitialValues({});
    final online = _FixtureJwClient(
      kbList: [
        _yangjiangCourse(
          kcmc: '湖光广学楼',
          xqmc: '湖光校区',
          xqh1: '',
          xqhId: '',
          lh: '',
          cdmc: '广学楼A101',
          jcs: '3-4',
        ),
        _yangjiangCourse(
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
    final first = ProviderContainer(overrides: _overridesFor(online));
    try {
      final initial = await first.read(timetableProvider.future);
      firstTimes = {
        for (final c in initial.courses) c.kcmc: c.effectiveTime!.label,
      };
    } finally {
      first.dispose();
    }
    expect(firstTimes, {'湖光广学楼': '10:05-11:35', '海滨实验楼': '16:25-17:50'});

    final offline = _FixtureJwClient(kbList: const [], offline: true);
    await offline.ready;
    final second = ProviderContainer(overrides: _overridesFor(offline));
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
    final client = _FixtureJwClient(
      kbList: [
        _yangjiangCourse(
          kcmc: '单节三',
          xqmc: '湖光校区',
          xqhId: '',
          lh: '',
          cdmc: '广学楼A101',
          xqj: '1',
          jcs: '3',
        ),
        _yangjiangCourse(
          kcmc: '跨段一至四',
          xqmc: '湖光校区',
          xqhId: '',
          lh: '',
          cdmc: '广学楼A101',
          xqj: '2',
          jcs: '1-4',
        ),
        _yangjiangCourse(
          kcmc: '跨段六至八',
          xqmc: '湖光校区',
          xqhId: '',
          lh: '',
          cdmc: '明德楼B203',
          xqj: '4',
          jcs: '6-8',
        ),
        _yangjiangCourse(
          kcmc: '同段连堂',
          xqmc: '湖光校区',
          xqhId: '',
          lh: '',
          cdmc: '广学楼A101',
          xqj: '3',
          jcs: '1-2',
        ),
        _yangjiangCourse(
          kcmc: '同段连堂',
          xqmc: '湖光校区',
          xqhId: '',
          lh: '',
          cdmc: '广学楼A101',
          xqj: '3',
          jcs: '3-4',
        ),
        _yangjiangCourse(
          kcmc: '跨周连堂',
          xqmc: '湖光校区',
          xqhId: '',
          lh: '',
          cdmc: '广学楼A101',
          xqj: '5',
          jcs: '1-2',
          zcd: '1-8周',
        ),
        _yangjiangCourse(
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
    final container = _containerWith(client);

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

  test('新存储的手动第 3 节时间优先于自动结果，阳江错峰仍是特例', () async {
    final term = TermUtils.currentTerm();
    final custom = CourseEntry(
      kcmc: '自定义课程',
      room: '教学楼A101',
      weekday: 4,
      startSection: 3,
      endSection: 4,
      zcd: '1-16周',
      weeks: {for (var w = 1; w <= 16; w++) w},
    );
    SharedPreferences.setMockInitialValues({
      'settings_section_times_manual': '3=10:20-11:00',
      CustomCourseStore.keyOf(term): jsonEncode([custom.toJson()]),
    });
    final client = _FixtureJwClient(
      kbList: [
        _yangjiangCourse(kcmc: '阳江错峰'),
        _yangjiangCourse(
          kcmc: '普通课程',
          xqmc: '湖光校区',
          xqhId: '',
          lh: '',
          cdmc: '教学楼A101',
        ),
      ],
    );
    await client.ready;
    final container = _containerWith(client);
    await container.read(settingsProvider.notifier).load();

    final s3 = container
        .read(settingsProvider)
        .sectionTimes
        .firstWhere((t) => t.section == 3);
    expect(s3.startLabel, '10:20');

    final timetable = await container.read(timetableProvider.future);
    final byName = {for (final c in timetable.courses) c.kcmc: c};
    expect(byName['阳江错峰']!.effectiveTime!.label, '10:10-11:40');
    expect(byName['普通课程']!.effectiveTime!.label, '10:20-11:50');
    expect(byName['自定义课程']!.effectiveTime!.label, '10:20-12:00');
  });

  test('旧整表迁移只把显式差异视为手动覆写，只改其他设置或 11–12 留空不产生覆写', () async {
    final legacyEdited = SectionTimes.encode([
      for (final t in kDefaultSectionTimes)
        t.section == 3 ? const SectionTime(3, 10 * 60 + 20, 11 * 60) : t,
    ]);
    final legacyDefault = SectionTimes.encode(kDefaultSectionTimes);
    final legacyBlank = [
      '1=08:10-08:55',
      '2=09:00-09:45',
      '3=10:15-11:00',
      '4=11:05-11:50',
      '5=14:30-15:15',
      '6=15:20-16:05',
      '7=16:30-17:15',
      '8=17:20-18:05',
      '9=19:30-20:15',
      '10=20:25-21:10',
      '11=',
      '12=',
    ].join(';');

    Future<({ProviderContainer container, SharedPreferences prefs})> loadLegacy(
      String raw, {
      required int expectedManualCount,
    }) async {
      SharedPreferences.setMockInitialValues({'settings_section_times': raw});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await container.read(settingsProvider.notifier).load();
      final settings = container.read(settingsProvider);
      expect(settings.manualSectionTimes, hasLength(expectedManualCount));
      await container.read(settingsProvider.notifier).setFontSize(1.1);
      final prefs = await SharedPreferences.getInstance();
      return (container: container, prefs: prefs);
    }

    final edited = await loadLegacy(legacyEdited, expectedManualCount: 1);
    expect(edited.container.read(settingsProvider).manualSectionTimes.keys, [
      3,
    ]);
    expect(
      edited.prefs.getString('settings_section_times_manual'),
      '3=10:20-11:00',
    );

    final untouched = await loadLegacy(legacyDefault, expectedManualCount: 0);
    expect(untouched.prefs.getString('settings_section_times_manual'), '');
    expect(
      untouched.container
          .read(settingsProvider)
          .sectionTimes
          .firstWhere((t) => t.section == 3)
          .startLabel,
      '10:15',
    );

    final blank = await loadLegacy(legacyBlank, expectedManualCount: 0);
    expect(blank.prefs.getString('settings_section_times_manual'), '');
    final blank11 = blank.container
        .read(settingsProvider)
        .sectionTimes
        .firstWhere((t) => t.section == 11);
    expect(blank11.isSet, isFalse);
  });

  test('跨学期旧课表缓存配合旧版手动设置仍按手动基础时间显示', () async {
    const term = Term('2024', '12');
    final cacheKey = TimetableNotifier.keyOf(term);
    final legacyEdited = SectionTimes.encode([
      for (final t in kDefaultSectionTimes)
        t.section == 3 ? const SectionTime(3, 10 * 60 + 20, 11 * 60) : t,
    ]);
    SharedPreferences.setMockInitialValues({
      'settings_section_times': legacyEdited,
      cacheKey: jsonEncode({
        'courses': [
          {
            'kcmc': '旧学期课程',
            'teacher': '合成教师',
            'room': '教学楼A101',
            'weekday': 2,
            'startSection': 3,
            'endSection': 4,
            'zcd': '1-16周',
            'weeks': [for (var w = 1; w <= 16; w++) w],
          },
        ],
        'sjk': <dynamic>[],
        'student': <String, dynamic>{},
      }),
      'cache_ts_$cacheKey': DateTime.now().millisecondsSinceEpoch,
      'cache_timetable_schema': '2',
    });
    final offline = _FixtureJwClient(kbList: const [], offline: true);
    await offline.ready;
    final container = _containerWith(offline);
    container.read(termProvider('timetable').notifier).state = term;
    await container.read(settingsProvider.notifier).load();

    final timetable = await container.read(timetableProvider.future);
    expect(timetable.courses, hasLength(1));
    expect(timetable.courses.single.kcmc, '旧学期课程');
    expect(timetable.courses.single.effectiveTime!.label, '10:20-11:50');
  });

  test('再次编辑能保存，恢复默认后清除手动覆写并重新加载为基础表', () async {
    List<SectionTime> editSection3(int startMinutes) => [
      for (final t in kDefaultSectionTimes)
        t.section == 3 ? SectionTime(3, startMinutes, 11 * 60) : t,
    ];

    SharedPreferences.setMockInitialValues({});
    final first = ProviderContainer();
    addTearDown(first.dispose);
    await first.read(settingsProvider.notifier).load();

    await first
        .read(settingsProvider.notifier)
        .setSectionTimes(editSection3(10 * 60 + 20));
    var prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('settings_section_times_manual'), '3=10:20-11:00');
    expect(
      prefs.getString('settings_section_times'),
      contains('3=10:20-11:00'),
    );

    await first
        .read(settingsProvider.notifier)
        .setSectionTimes(editSection3(10 * 60 + 25));
    prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('settings_section_times_manual'), '3=10:25-11:00');

    final second = ProviderContainer();
    addTearDown(second.dispose);
    await second.read(settingsProvider.notifier).load();
    expect(
      second
          .read(settingsProvider)
          .sectionTimes
          .firstWhere((t) => t.section == 3)
          .startLabel,
      '10:25',
    );
    expect(second.read(settingsProvider).manualSectionTimes.keys, [3]);

    await second
        .read(settingsProvider.notifier)
        .setSectionTimes(kDefaultSectionTimes);
    expect(second.read(settingsProvider).manualSectionTimes, isEmpty);
    prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('settings_section_times_manual'), '');
    expect(
      prefs.getString('settings_section_times'),
      SectionTimes.encode(kDefaultSectionTimes),
    );

    final third = ProviderContainer();
    addTearDown(third.dispose);
    await third.read(settingsProvider.notifier).load();
    expect(
      third
          .read(settingsProvider)
          .sectionTimes
          .firstWhere((t) => t.section == 3)
          .startLabel,
      '10:15',
    );
    expect(third.read(settingsProvider).manualSectionTimes, isEmpty);
  });

  testWidgets('原编辑页没有新增常驻控件，恢复按钮清空手动覆写', (tester) async {
    SharedPreferences.setMockInitialValues({
      'settings_section_times_manual': '3=10:20-11:00',
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await container.read(settingsProvider.notifier).load();

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light,
          home: const SectionTimesPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('课程时间修改'), findsOneWidget);
    expect(find.text('节次时间'), findsOneWidget);
    expect(find.text('10:20'), findsOneWidget);
    expect(find.text('恢复默认作息'), findsOneWidget);
    expect(find.byType(Switch), findsNothing);
    expect(find.byType(Checkbox), findsNothing);
    expect(find.byType(Slider), findsNothing);

    await tester.ensureVisible(find.text('恢复默认作息'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('恢复默认作息'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('恢复'));
    await tester.pumpAndSettle();

    expect(container.read(settingsProvider).manualSectionTimes, isEmpty);
    expect(find.text('10:15'), findsWidgets);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('settings_section_times_manual'), '');
  });

  testWidgets('旧缓存后台刷新为待选校区后仍弹出选择并应用所选作息', (tester) async {
    final term = TermUtils.currentTerm();
    final cacheKey = TimetableNotifier.keyOf(term);
    final legacyJson = jsonEncode({
      'courses': [
        {
          'kcmc': '旧缓存未知课程',
          'teacher': '合成教师',
          'room': 'A302',
          'weekday': 2,
          'startSection': 3,
          'endSection': 4,
          'zcd': '1-25周',
          'weeks': <int>[],
        },
      ],
      'sjk': <dynamic>[],
      'student': <String, dynamic>{},
    });
    SharedPreferences.setMockInitialValues({
      cacheKey: legacyJson,
      '${cacheKey}_schema': '3',
      'cache_ts_$cacheKey': DateTime.now().millisecondsSinceEpoch,
    });
    final gate = Completer<void>();
    final client = _FixtureJwClient(
      kbList: [
        _yangjiangCourse(
          kcmc: '旧缓存未知课程',
          xqmc: '',
          xqh1: '',
          xqhId: '',
          lh: '慎思楼',
          cdmc: 'A302',
        ),
      ],
    );
    client.gate = gate;
    await client.ready;
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ..._overridesFor(client),
          termProvider('timetable').overrideWith((ref) => term),
          examsProvider.overrideWith(_FixtureExams.new),
          partnerSnapshotProvider.overrideWith((ref) => const Stream.empty()),
        ],
        child: MaterialApp(theme: AppTheme.light, home: const TimetablePage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('旧缓存未知课程'), findsOneWidget);
    expect(find.text('选择课表校区'), findsNothing);

    gate.complete();
    await tester.pumpAndSettle();

    expect(find.text('选择课表校区'), findsOneWidget);
    await tester.tap(find.text('阳江校区'));
    await tester.pumpAndSettle();

    expect(find.text('选择课表校区'), findsNothing);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(TimetablePage)),
    );
    expect(
      container
          .read(timetableProvider)
          .requireValue
          .courses
          .single
          .effectiveTime
          ?.label,
      '10:20-12:00',
    );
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
    final client = _FixtureJwClient(
      kbList: [
        for (final c in cases)
          _yangjiangCourse(
            kcmc: c.$1,
            zcd: c.$2,
            xqj: '1',
            jcs: '1-2',
            lh: '慎思楼',
          ),
        _yangjiangCourse(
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
    final container = _containerWith(client);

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
    final client = _FixtureJwClient(kbList: [_yangjiangCourse()]);
    await client.ready;
    final container = _containerWith(client);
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
    final client = _FixtureJwClient(
      kbList: [
        _yangjiangCourse(kcmc: '有效课程', zcd: '1-2周', xqj: '2', jcs: '3-4'),
        _yangjiangCourse(kcmc: '坏周次1', zcd: '11周,未知'),
        _yangjiangCourse(kcmc: '坏周次2', zcd: '11垃圾13周'),
        _yangjiangCourse(kcmc: '坏周次3', zcd: '13-11周'),
        _yangjiangCourse(kcmc: '坏周次4', zcd: '0周'),
        _yangjiangCourse(kcmc: '坏节次1', jcs: '1,3'),
        _yangjiangCourse(kcmc: '坏节次2', jcs: '1.5'),
        _yangjiangCourse(kcmc: '坏节次3', jcs: '4-3'),
        _yangjiangCourse(zcd: '1-999999999999999999999周'),
        _yangjiangCourse(jcs: '999999999999999999999'),
        _yangjiangCourse(kcmc: '坏星期', xqj: '1.5'),
      ],
    );
    await client.ready;
    final container = _containerWith(client);

    final timetable = await container.read(timetableProvider.future);
    expect(timetable.courses, hasLength(1));
    expect(timetable.courses.single.kcmc, '有效课程');
    expect(timetable.courses.single.weeks, {1, 2});
    expect(timetable.courses.single.effectiveTime?.label, '10:10-11:40');
  });

  test('湖光指定编号无有效作息时也使用空编号重试', () async {
    SharedPreferences.setMockInitialValues({});
    final client = _FixtureJwClient(
      kbList: [
        _yangjiangCourse(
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
    final container = _containerWith(client);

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
    final client = _FixtureJwClient(
      kbList: [_yangjiangCourse(kcmc: '阳江动态', jcs: '1', lh: '慎思楼')],
      sectionRows: rows,
    );
    await client.ready;
    final container = _containerWith(client);

    final timetable = await container.read(timetableProvider.future);
    expect(timetable.courses.single.effectiveTime?.label, '08:00-08:45');
  });

  test('阳江动态作息不足十行时回退预设', () async {
    SharedPreferences.setMockInitialValues({});
    final client = _FixtureJwClient(
      kbList: [_yangjiangCourse(kcmc: '阳江短表', jcs: '1', lh: '慎思楼')],
      sectionRows: [
        {'jcmc': '1', 'qssj': '08:00', 'jssj': '08:45'},
        {'jcmc': '2', 'qssj': '08:50', 'jssj': '09:35'},
      ],
    );
    await client.ready;
    final container = _containerWith(client);

    final timetable = await container.read(timetableProvider.future);
    expect(timetable.courses.single.effectiveTime?.label, '08:10-08:55');
  });

  test('登录获取学籍时可跳过校区作息请求', () async {
    SharedPreferences.setMockInitialValues({});
    final client = _FixtureJwClient(
      kbList: [
        _yangjiangCourse(kcmc: '登录课', xqmc: '湖光校区', xqhId: '', jcs: '1'),
      ],
      sectionRows: [
        {'jcmc': '1', 'qssj': '08:20', 'jssj': '09:05'},
      ],
    );
    await client.ready;
    final container = _containerWith(client);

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

  test('整表未知手选三校区并断网重开保留选择', () async {
    final term = TermUtils.currentTerm();
    for (final campus in GdouCampus.values) {
      SharedPreferences.setMockInitialValues({});
      final online = _FixtureJwClient(
        kbList: [
          _yangjiangCourse(
            kcmc: '未知课程',
            xqmc: '',
            xqh1: '',
            xqhId: '',
            lh: '慎思楼',
            cdmc: 'A302',
          ),
        ],
      );
      await online.ready;
      final first = ProviderContainer(overrides: _overridesFor(online));
      late String expectedLabel;
      try {
        final initial = await first.read(timetableProvider.future);
        expect(initial.needsCampusSelection, isTrue);
        await first.read(timetableProvider.notifier).selectCampus(term, campus);
        final selected = first.read(timetableProvider).requireValue;
        expect(selected.selectedCampus, campus, reason: campus.name);
        expect(selected.needsCampusSelection, isFalse);
        expectedLabel = campus == GdouCampus.yangjiang
            ? '10:20-12:00'
            : '10:15-11:50';
        expect(
          selected.courses.single.effectiveTime?.label,
          expectedLabel,
          reason: campus.name,
        );
      } finally {
        first.dispose();
      }
      final offline = _FixtureJwClient(kbList: const [], offline: true);
      await offline.ready;
      final reopened = await _containerWith(offline)
          .read(timetableProvider.future);
      expect(reopened.selectedCampus, campus, reason: '${campus.name} 重开');
      expect(reopened.needsCampusSelection, isFalse);
      expect(reopened.courses.single.effectiveTime?.label, expectedLabel);
    }
  });

  testWidgets('混合校区课表在页面显示各自时间轴与错峰卡片', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 760);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final client = _FixtureJwClient(
      kbList: [
        _yangjiangCourse(
          kcmc: '湖光普通课',
          xqmc: '湖光校区',
          xqhId: '',
          lh: '',
          cdmc: '教学楼A201',
          xqj: '1',
          jcs: '3-4',
          zcd: '1-25周',
        ),
        _yangjiangCourse(
          kcmc: '湖光广学楼课',
          xqmc: '湖光校区',
          xqhId: '',
          lh: '',
          cdmc: '广学楼A101',
          xqj: '2',
          jcs: '3-4',
          zcd: '1-25周',
        ),
        _yangjiangCourse(
          kcmc: '海滨实验楼课',
          xqmc: '海滨校区',
          xqhId: '',
          lh: '',
          cdmc: '实验楼301',
          xqj: '3',
          jcs: '7-8',
          zcd: '1-25周',
        ),
        _yangjiangCourse(
          kcmc: '阳江博学楼课',
          xqmc: '',
          xqhId: _yangjiangCampusId,
          lh: '博学楼',
          cdmc: 'A302',
          xqj: '4',
          jcs: '3-4',
          zcd: '1-25周',
        ),
      ],
      sectionRows: [
        {'jcmc': '1', 'qssj': '08:15', 'jssj': '09:00'},
        {'jcmc': '2', 'qssj': '09:05', 'jssj': '09:50'},
        {'jcmc': '3', 'qssj': '10:12', 'jssj': '10:57'},
        {'jcmc': '4', 'qssj': '11:02', 'jssj': '11:47'},
      ],
    );
    await client.ready;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ..._overridesFor(client),
          termProvider('timetable')
              .overrideWith((ref) => TermUtils.currentTerm()),
          examsProvider.overrideWith(_FixtureExams.new),
          partnerSnapshotProvider.overrideWith((ref) => const Stream.empty()),
        ],
        child: MaterialApp(theme: AppTheme.light, home: const TimetablePage()),
      ),
    );
    await tester.pumpAndSettle();

    for (final name in ['湖光普通课', '湖光广学楼课', '海滨实验楼课', '阳江博学楼课']) {
      expect(find.text(name), findsOneWidget);
    }
    expect(find.text('10:12'), findsWidgets);
    expect(find.text('11:47'), findsWidgets);
    Finder card(String name) => find
        .ancestor(of: find.text(name), matching: find.byType(InkWell))
        .first;
    for (final label in ['10:05', '11:35']) {
      expect(
        find.descendant(of: card('湖光广学楼课'), matching: find.text(label)),
        findsOneWidget,
      );
    }
    for (final label in ['16:25', '17:50']) {
      expect(
        find.descendant(of: card('海滨实验楼课'), matching: find.text(label)),
        findsOneWidget,
      );
    }
    for (final label in ['10:10', '11:40']) {
      expect(
        find.descendant(of: card('阳江博学楼课'), matching: find.text(label)),
        findsOneWidget,
      );
    }
    expect(
      find.descendant(of: card('湖光普通课'), matching: find.text('10:12')),
      findsNothing,
    );

    await tester.ensureVisible(find.text('湖光广学楼课'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('湖光广学楼课'));
    await tester.pumpAndSettle();
    expect(find.text('星期二 第3-4节，10:05-11:35'), findsOneWidget);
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
        _FixtureJwClient(
            kbList: [
              _yangjiangCourse(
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
    final container = _containerWith(client);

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
