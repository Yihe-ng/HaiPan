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
import 'package:jw_app/models/models.dart';
import 'package:jw_app/providers/data_providers.dart';
import 'package:jw_app/providers/session_provider.dart';
import 'package:jw_app/theme/app_theme.dart';
import 'package:jw_app/ui/timetable/timetable_page.dart';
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
  _FixtureJwClient({required this.kbList, this.offline = false});

  final List<Map<String, dynamic>> kbList;
  final bool offline;
  final List<String> requests = [];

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
    final options = RequestOptions(path: path);
    if (path == JwPaths.timetable) {
      return Response(
        requestOptions: options,
        statusCode: 200,
        data: jsonEncode({
          'kbList': kbList,
          'sjkList': <dynamic>[],
          'xsxx': <String, dynamic>{},
        }),
      );
    }
    if (path.startsWith(JwPaths.calendar)) {
      return Response(requestOptions: options, statusCode: 200, data: '[]');
    }
    throw StateError('Unexpected request in fixture: $path');
  }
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
  setUp(_mockPathProvider);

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
    expect(course.effectiveTime, isNotNull);
    expect(course.effectiveTime, isA<CourseTimeRange>());
    expect(course.effectiveTime!.startLabel, '10:10');
    expect(course.effectiveTime!.endLabel, '11:40');
    expect(client.requests, contains(JwPaths.timetable));
  });

  testWidgets('打开阳江非慎思楼 3–4 节课程详情，显示 10:10–11:40 及原星期、节次、周次', (
    tester,
  ) async {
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
        _yangjiangCourse(
          kcmc: '空地点课程',
          lh: '',
          cdmc: '',
          xqj: '2',
          jcs: '3-4',
        ),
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
    expect(byName['慎思楼课程']!.effectiveTime!.label, '10:15-11:50');
    expect(byName['空地点课程']!.effectiveTime!.label, '10:15-11:50');
    expect(byName['一二节课程']!.effectiveTime!.label, '08:10-09:45');
    expect(byName['七八节课程']!.effectiveTime!.label, '16:30-18:05');
  });
}
