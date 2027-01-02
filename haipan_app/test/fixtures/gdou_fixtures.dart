import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jw_app/api/jw_apis.dart';
import 'package:jw_app/api/jw_client.dart';
import 'package:jw_app/api/jw_endpoints.dart';
import 'package:jw_app/models/models.dart';
import 'package:jw_app/providers/data_providers.dart';
import 'package:jw_app/providers/session_provider.dart';
import 'package:jw_app/util/section_times.dart';

/// 教务公开返回里明确的阳江校区编号（见拾光 gdou.js 固定版本）。
const yangjiangCampusId = 'BBF8A51ACEA2144EE053768926D2788B';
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

class FixtureJwClient extends JwClient {
  FixtureJwClient({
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

class FixtureExams extends ExamsNotifier {
  @override
  Future<List<Exam>> build() async => [];
}

class _FakeSessionNotifier extends SessionNotifier {
  @override
  SessionState build() => const SessionState(status: SessionStatus.loggedOut);

  @override
  Future<void> mergeStudent(StudentInfo info) async {}
}

List<Override> overridesFor(FixtureJwClient client) => [
  jwClientProvider.overrideWithValue(client),
  timetableApiProvider.overrideWithValue(TimetableApi(client)),
  sessionProvider.overrideWith(_FakeSessionNotifier.new),
];

ProviderContainer containerWith(FixtureJwClient client) {
  final container = ProviderContainer(overrides: overridesFor(client));
  addTearDown(container.dispose);
  return container;
}

Map<String, dynamic> yangjiangCourse({
  String kcmc = '合成课程',
  String xqmc = '',
  String xqh1 = '',
  String xqhId = yangjiangCampusId,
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

void setUpGdouTests() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    _mockPathProvider();
    SectionTimes.reset();
  });
}
