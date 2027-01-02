import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jw_app/models/models.dart';
import 'package:jw_app/util/lesson_notifier.dart';
import 'package:jw_app/util/section_times.dart';
import 'package:jw_app/util/term_utils.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('错峰课在实际开始前十分钟排程，点击保留原排课字段', () async {
    SharedPreferences.setMockInitialValues({});
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    addTearDown(() => TermUtils.semesterStartOverride = null);
    addTearDown(() => LessonNotifier.setSessionActive(false));
    SectionTimes.reset();

    const channel = MethodChannel('cn.gdou.xiuhong/notify');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final sent = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      sent.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final now = DateTime.now();
    final next = DateTime(now.year, now.month, now.day + 1);
    TermUtils.semesterStartOverride = DateTime(now.year, now.month, now.day);
    await LessonNotifier.setSessionActive(true);
    Timetable timetable(int start) => Timetable(
      student: const StudentInfo(),
      sjk: const [],
      courses: [
        CourseEntry(
          kcmc: '错峰合成课',
          room: 'A302',
          weekday: next.weekday,
          startSection: 3,
          endSection: 4,
          specialStartMinutes: start,
          specialEndMinutes: 700,
        ),
      ],
    );
    await LessonNotifier.scheduleLessons(timetable(610));

    final items = (sent.single.arguments as Map)['items'] as List;
    final first = items.first as Map;
    expect(
      first['at'],
      DateTime(next.year, next.month, next.day, 10).millisecondsSinceEpoch,
    );
    expect(first['name'], '错峰合成课');
    expect(first['room'], 'A302');
    expect(first['startSection'], 3);
    expect(first['weekday'], next.weekday);

    await LessonNotifier.scheduleLessons(timetable(620));
    await LessonNotifier.scheduleLessons(timetable(620));
    expect(sent, hasLength(2));
    final replaced = (sent.last.arguments as Map)['items'] as List;
    expect(
      (replaced.first as Map)['at'],
      DateTime(next.year, next.month, next.day, 10, 10).millisecondsSinceEpoch,
    );
  });
}
