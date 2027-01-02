import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jw_app/models/models.dart';
import 'package:jw_app/providers/data_providers.dart';
import 'package:jw_app/util/term_utils.dart';
import 'package:jw_app/util/home_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures/gdou_fixtures.dart';

void main() {
  setUpGdouTests();

  test('浏览历史学期时保留桌面上的本学期课程', () async {
    SharedPreferences.setMockInitialValues({
      'widget.payload': jsonEncode({
        'courses': [
          {'n': '当前课程'},
        ],
      }),
    });
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final client = FixtureJwClient(kbList: [yangjiangCourse(kcmc: '历史课程')]);
    await client.ready;
    final container = ProviderContainer(
      overrides: [
        ...overridesFor(client),
        termProvider('timetable')
            .overrideWith((ref) => const Term('2020', '3')),
        examsProvider.overrideWith(FixtureExams.new),
      ],
    );
    addTearDown(container.dispose);
    await container.read(timetableProvider.future);
    await container.read(examsProvider.future);
    const channel = MethodChannel('cn.gdou.xiuhong/widget');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final refreshed = Completer<void>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (!refreshed.isCompleted) refreshed.complete();
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    container.read(homeWidgetSyncProvider);
    await refreshed.future.timeout(const Duration(seconds: 5));
    final prefs = await SharedPreferences.getInstance();
    final snapshot = jsonDecode(prefs.getString('widget.payload')!) as Map;
    expect((snapshot['courses'] as List).single['n'], '当前课程');
  });

  test('桌面组件重绘时沿用原节次并读到课程实际起止', () async {
    SharedPreferences.setMockInitialValues({});
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const channel = MethodChannel('cn.gdou.xiuhong/widget');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    Map<String, dynamic>? snapshot;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'refresh') {
        final prefs = await SharedPreferences.getInstance();
        snapshot = jsonDecode(
          prefs.getString('widget.payload')!,
        ) as Map<String, dynamic>;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await HomeWidgetSync.update(
      timetable: const Timetable(
        student: StudentInfo(),
        sjk: [],
        courses: [
          CourseEntry(
            kcmc: '错峰合成课',
            room: 'A302',
            building: '博学楼',
            weekday: 2,
            startSection: 3,
            endSection: 4,
            specialStartMinutes: 610,
            specialEndMinutes: 700,
          ),
        ],
      ),
    );
    final course = (snapshot!['courses'] as List).single as Map;
    expect(course['s'], 3);
    expect(course['e'], 4);
    expect(course['sm'], 610);
    expect(course['em'], 700);
    expect(course['r'], '博学楼 A302');
  });
}
