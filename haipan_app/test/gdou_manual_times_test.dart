import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jw_app/models/models.dart';
import 'package:jw_app/providers/data_providers.dart';
import 'package:jw_app/providers/settings_provider.dart';
import 'package:jw_app/theme/app_theme.dart';
import 'package:jw_app/ui/profile/section_times_page.dart';
import 'package:jw_app/util/custom_course_store.dart';
import 'package:jw_app/util/section_times.dart';
import 'package:jw_app/util/term_utils.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures/gdou_fixtures.dart';

void main() {
  setUpGdouTests();

  testWidgets('作息设置恢复默认后显示教务基础时间', (tester) async {
    SharedPreferences.setMockInitialValues({
      'settings_section_times_manual': '1=08:30-09:15',
    });
    final client = FixtureJwClient(
      kbList: [yangjiangCourse(xqmc: '湖光', xqhId: '', jcs: '1')],
      sectionRows: [
        {'jcmc': '1', 'qssj': '08:20', 'jssj': '09:05'},
      ],
    );
    await client.ready;
    final container = containerWith(client);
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
    final client = FixtureJwClient(
      kbList: [
        yangjiangCourse(kcmc: '阳江错峰'),
        yangjiangCourse(
          kcmc: '普通课程',
          xqmc: '湖光校区',
          xqhId: '',
          lh: '',
          cdmc: '教学楼A101',
        ),
      ],
    );
    await client.ready;
    final container = containerWith(client);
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
    final offline = FixtureJwClient(kbList: const [], offline: true);
    await offline.ready;
    final container = containerWith(offline);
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
}
