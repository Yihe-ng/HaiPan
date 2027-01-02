import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jw_app/gdou/gdou_campus.dart';
import 'package:jw_app/providers/data_providers.dart';
import 'package:jw_app/theme/app_theme.dart';
import 'package:jw_app/ui/timetable/timetable_page.dart';
import 'package:jw_app/util/term_utils.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures/gdou_fixtures.dart';

void main() {
  setUpGdouTests();

  testWidgets('全部有效课程校区未知时可手选阳江并打开正确详情', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final client = FixtureJwClient(
      kbList: [yangjiangCourse(xqhId: '', lh: '慎思楼')],
    );
    await client.ready;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...overridesFor(client),
          termProvider('timetable')
              .overrideWith((ref) => const Term('2024', '12')),
          partnerSnapshotProvider.overrideWith((ref) => const Stream.empty()),
          examsProvider.overrideWith(FixtureExams.new),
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
      final client = FixtureJwClient(
        kbList: [
          if (scenario != '空课表') yangjiangCourse(xqhId: ''),
          if (scenario == '部分校区未知')
            yangjiangCourse(kcmc: '已知课程', xqmc: '湖光', xqhId: ''),
        ],
      );
      await client.ready;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...overridesFor(client),
            termProvider('timetable')
                .overrideWith((ref) => const Term('2024', '12')),
            partnerSnapshotProvider.overrideWith((ref) => const Stream.empty()),
            examsProvider.overrideWith(FixtureExams.new),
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

  testWidgets('打开阳江非慎思楼 3–4 节课程详情，显示 10:10–11:40 及原星期、节次、周次', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final client = FixtureJwClient(kbList: [yangjiangCourse()]);
    await client.ready;

    await tester.pumpWidget(
      ProviderScope(
        overrides: overridesFor(client),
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
    final client = FixtureJwClient(
      kbList: [
        yangjiangCourse(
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
          ...overridesFor(client),
          termProvider('timetable').overrideWith((ref) => term),
          examsProvider.overrideWith(FixtureExams.new),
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

  test('整表未知手选三校区并断网重开保留选择', () async {
    final term = TermUtils.currentTerm();
    for (final campus in GdouCampus.values) {
      SharedPreferences.setMockInitialValues({});
      final online = FixtureJwClient(
        kbList: [
          yangjiangCourse(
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
      final first = ProviderContainer(overrides: overridesFor(online));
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
      final offline = FixtureJwClient(kbList: const [], offline: true);
      await offline.ready;
      final reopened = await containerWith(offline)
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
    final client = FixtureJwClient(
      kbList: [
        yangjiangCourse(
          kcmc: '湖光普通课',
          xqmc: '湖光校区',
          xqhId: '',
          lh: '',
          cdmc: '教学楼A201',
          xqj: '1',
          jcs: '3-4',
          zcd: '1-25周',
        ),
        yangjiangCourse(
          kcmc: '湖光广学楼课',
          xqmc: '湖光校区',
          xqhId: '',
          lh: '',
          cdmc: '广学楼A101',
          xqj: '2',
          jcs: '3-4',
          zcd: '1-25周',
        ),
        yangjiangCourse(
          kcmc: '海滨实验楼课',
          xqmc: '海滨校区',
          xqhId: '',
          lh: '',
          cdmc: '实验楼301',
          xqj: '3',
          jcs: '7-8',
          zcd: '1-25周',
        ),
        yangjiangCourse(
          kcmc: '阳江博学楼课',
          xqmc: '',
          xqhId: yangjiangCampusId,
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
          ...overridesFor(client),
          termProvider('timetable')
              .overrideWith((ref) => TermUtils.currentTerm()),
          examsProvider.overrideWith(FixtureExams.new),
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
}
