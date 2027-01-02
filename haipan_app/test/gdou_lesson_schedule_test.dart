import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jw_app/models/models.dart';
import 'package:jw_app/providers/data_providers.dart';
import 'package:jw_app/theme/app_theme.dart';
import 'package:jw_app/ui/timetable/timetable_page.dart';
import 'package:jw_app/util/notify_target.dart';
import 'package:jw_app/util/lesson_notifier.dart';
import 'package:jw_app/util/section_times.dart';
import 'package:jw_app/util/term_utils.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TwoRooms extends TimetableNotifier {
  @override
  Future<Timetable> build() async => const Timetable(
    student: StudentInfo(),
    sjk: [],
    courses: [
      CourseEntry(
        kcmc: '同名课',
        room: 'A301',
        weekday: 2,
        startSection: 3,
        endSection: 4,
      ),
      CourseEntry(
        kcmc: '同名课',
        room: 'A302',
        weekday: 2,
        startSection: 3,
        endSection: 4,
        specialStartMinutes: 610,
        specialEndMinutes: 700,
      ),
    ],
  );
}

class _NoExams extends ExamsNotifier {
  @override
  Future<List<Exam>> build() async => [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('通知点击在同名同节次课程中定位通知携带的教室', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          termProvider('timetable')
              .overrideWith((ref) => const Term('2024', '12')),
          timetableProvider.overrideWith(_TwoRooms.new),
          examsProvider.overrideWith(_NoExams.new),
          partnerSnapshotProvider.overrideWith((ref) => const Stream.empty()),
          notifyTargetProvider.overrideWith(
            (ref) => const NotifyTarget(
              id: 7,
              kind: 'lesson',
              name: '同名课',
              room: 'A302',
              weekday: 2,
              startSection: 3,
              week: 1,
            ),
          ),
        ],
        child: MaterialApp(theme: AppTheme.light, home: const TimetablePage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('星期二 第3-4节，10:10-11:40'), findsOneWidget);
  });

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
    Timetable timetable(int start, [String building = '博学楼']) => Timetable(
      student: const StudentInfo(),
      sjk: const [],
      courses: [
        CourseEntry(
          kcmc: '错峰合成课',
          room: 'A302',
          building: building,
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
    expect(first['body'], contains('博学楼 A302'));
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
    await LessonNotifier.scheduleLessons(timetable(620, '教学楼'));
    final moved = (sent.last.arguments as Map)['items'] as List;
    expect((moved.first as Map)['body'], contains('教学楼 A302'));

    // 11、12 节默认留空，仍应按已知的第 10 节开始时间提醒。
    await LessonNotifier.scheduleLessons(
      Timetable(
        student: const StudentInfo(),
        sjk: const [],
        courses: [
          CourseEntry(
            kcmc: '晚课',
            weekday: next.weekday,
            startSection: 10,
            endSection: 11,
          ),
        ],
      ),
    );
    final late = (sent.last.arguments as Map)['items'] as List;
    expect(
      (late.first as Map)['at'],
      DateTime(next.year, next.month, next.day, 20, 15).millisecondsSinceEpoch,
    );
  });
}
