import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jw_app/models/couple_models.dart';
import 'package:jw_app/models/models.dart';
import 'package:jw_app/providers/data_providers.dart';
import 'package:jw_app/theme/app_theme.dart';
import 'package:jw_app/ui/timetable/timetable_page.dart';
import 'package:jw_app/util/section_times.dart';
import 'package:jw_app/util/term_utils.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FixtureTimetable extends TimetableNotifier {
  @override
  Future<Timetable> build() async => const Timetable(
    student: StudentInfo(),
    sjk: [],
    baseTimes: {
      3: SectionTime(3, 620, 665),
      4: SectionTime(4, 675, 720),
    },
    courses: [
      CourseEntry(
        kcmc: '普通课',
        weekday: 1,
        startSection: 3,
        endSection: 4,
        baseStartMinutes: 620,
        baseEndMinutes: 720,
      ),
      CourseEntry(
        kcmc: '前一节空闲的课',
        weekday: 3,
        startSection: 3,
        endSection: 4,
        specialStartMinutes: 610,
        specialEndMinutes: 700,
      ),
      CourseEntry(
        kcmc: '紧邻的上一门长课程',
        weekday: 2,
        startSection: 2,
        endSection: 2,
      ),
      CourseEntry(
        kcmc: '时间提前且名字较长的错峰课',
        weekday: 2,
        startSection: 3,
        endSection: 4,
        specialStartMinutes: 610,
        specialEndMinutes: 700,
      ),
    ],
  );
}

class _BoundaryTimetable extends TimetableNotifier {
  @override
  Future<Timetable> build() async => const Timetable(
    student: StudentInfo(),
    sjk: [],
    baseTimes: {12: SectionTime(12, 1270, 1320)},
    courses: [
      CourseEntry(
        kcmc: '首节课',
        weekday: 1,
        startSection: 1,
        endSection: 1,
        specialStartMinutes: 480,
        specialEndMinutes: 535,
      ),
      CourseEntry(
        kcmc: '末节课',
        weekday: 3,
        startSection: 12,
        endSection: 12,
        specialStartMinutes: 1270,
        specialEndMinutes: 1330,
      ),
    ],
  );
}

class _EmptyExams extends ExamsNotifier {
  @override
  Future<List<Exam>> build() async => [];
}

void main() {
  testWidgets('首节提前和末节延后时仍在时间网格内', (tester) async {
    SharedPreferences.setMockInitialValues({});
    SectionTimes.reset();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1100);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          timetableProvider.overrideWith(_BoundaryTimetable.new),
          examsProvider.overrideWith(_EmptyExams.new),
          partnerSnapshotProvider.overrideWith((ref) => const Stream.empty()),
        ],
        child: MaterialApp(theme: AppTheme.light, home: const TimetablePage()),
      ),
    );
    await tester.pumpAndSettle();
    Rect rowAround(String text) => tester.getRect(
      find
          .ancestor(
            of: find.text(text),
            matching: find.byWidgetPredicate(
              (w) => w is SizedBox && w.height == 66,
            ),
          )
          .first,
    );
    Rect cardAround(String text) => tester.getRect(
      find.ancestor(of: find.text(text), matching: find.byType(InkWell)).first,
    );
    expect(cardAround('首节课').top, greaterThanOrEqualTo(rowAround('08:10').top));
    expect(
      cardAround('末节课').bottom,
      lessThanOrEqualTo(rowAround('22:00').bottom),
    );

    await tester.tap(find.text('末节课'));
    await tester.pumpAndSettle();
    expect(find.text('星期三 第12-12节，21:10-22:10'), findsOneWidget);
  });
  testWidgets('合看保留 TA 课程并在同一时段清单显示我的实际作息', (tester) async {
    SharedPreferences.setMockInitialValues({});
    SectionTimes.reset();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          timetableProvider.overrideWith(_FixtureTimetable.new),
          examsProvider.overrideWith(_EmptyExams.new),
          partnerSnapshotProvider.overrideWith(
            (ref) => Stream.value(
              const CouplePartner(
                courses: [
                  CoupleCourse(
                    name: 'TA 的课程',
                    weekday: 2,
                    startSection: 3,
                    endSection: 4,
                  ),
                ],
              ),
            ),
          ),
        ],
        child: MaterialApp(theme: AppTheme.light, home: const TimetablePage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('时间提前且名字较长的错峰课'));
    await tester.pumpAndSettle();
    expect(find.text('同一时段，共 2 门'), findsOneWidget);
    expect(find.text('TA 的课程'), findsWidgets);
    expect(find.text('第3-4节，10:10-11:40，我'), findsOneWidget);
  });
  testWidgets('提前上课时卡片与同节顶边对齐，提前下课时底边上移，详情显示实际时间', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 760);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    SectionTimes.reset();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          termProvider('timetable')
              .overrideWith((ref) => const Term('2024', '12')),
          timetableProvider.overrideWith(_FixtureTimetable.new),
          examsProvider.overrideWith(_EmptyExams.new),
          partnerSnapshotProvider.overrideWith((ref) => const Stream.empty()),
        ],
        child: MaterialApp(theme: AppTheme.light, home: const TimetablePage()),
      ),
    );
    await tester.pumpAndSettle();

    final regular = find.text('普通课');
    final special = find.text('时间提前且名字较长的错峰课');
    Finder card(Finder title) =>
        find.ancestor(of: title, matching: find.byType(InkWell)).first;
    final regularRect = tester.getRect(card(regular));
    final specialRect = tester.getRect(card(special));
    for (final label in ['10:10', '11:40']) {
      expect(
        find.descendant(of: card(special), matching: find.text(label)),
        findsOneWidget,
      );
    }
    expect(find.text('10:20-12:00'), findsNothing);
    final freeRect = tester.getRect(card(find.text('前一节空闲的课')));
    expect(freeRect.top, regularRect.top);
    expect(freeRect.bottom, specialRect.bottom);
    expect(specialRect.top, regularRect.top);
    expect(
      specialRect.top,
      greaterThanOrEqualTo(tester.getRect(card(find.text('紧邻的上一门长课程'))).bottom),
    );
    expect(specialRect.bottom, lessThan(regularRect.bottom));

    await tester.tap(special);
    await tester.pumpAndSettle();
    expect(find.text('星期二 第3-4节，10:10-11:40'), findsOneWidget);
  });
}
