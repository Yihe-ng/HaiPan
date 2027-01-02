import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jw_app/models/models.dart';
import 'package:jw_app/util/home_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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
