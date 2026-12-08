import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:prism_client/layouts/main_layout.dart';
import 'package:prism_client/screens/remote_mirror_screen.dart';
import 'package:prism_client/screens/test_screen.dart';
import 'package:prism_client/services/notification_service.dart';
import 'package:prism_client/services/server_service.dart';
import 'package:prism_client/widgets/test_progress_view.dart';
import 'package:provider/provider.dart';

BootstrapData _makeTestBootstrapData() {
  return BootstrapData.fromJson({
    'TestData': {
      'Categories': ['Receiver'],
      'Configurations': {
        'Receiver': ['Rx-1-CFG'],
      },
      'Tests': {
        'Rx-1-CFG': [
          {
            'TestName': 'Gain',
            'TestCategory': 'Rx',
            'Configuration': 'Rx-1-CFG',
          },
        ],
      },
      'Losses': {'Rx-1-CFG': '1.2 dB'},
      'OK': true,
      'Message': '',
    },
  });
}

Widget _buildHarness({
  required ServerService serverService,
  required NotificationService notificationService,
  required Widget child,
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<ServerService>.value(value: serverService),
      ChangeNotifierProvider<NotificationService>.value(
        value: notificationService,
      ),
    ],
    child: MaterialApp(
      home: MainLayout(
        selectedIndex: 1,
        onDestinationSelected: (_) {},
        child: child,
      ),
    ),
  );
}

void main() {
  GoogleFonts.config.allowRuntimeFetching = false;

  group('Remote UI Model & ServerService Tests', () {
    test('ServerStatus.fromJson parses RemoteUIState and staged params', () {
      final status = ServerStatus.fromJson({
        'SatelliteName': 'GSAT-X',
        'TestPhase': 'TVAC',
        'MemoryUsed': 42.5,
        'CPUUsed': 18.0,
        'IsOperationRunning': true,
        'LockOwner': 'remote',
        'ActiveOperation': 'start_test',
        'Remote': {
          'connected': true,
          'client_ip': '172.20.1.5',
          'state': 'RUNNING',
          'active_action': 'start_test',
          'session_id': 'sess-123',
          'test_id': 77,
          'phase': 'TVAC',
          'disconnect_grace_sec': 30,
          'grace_remaining_sec': 0,
          'staged_params': {
            'configuration': 'Rx-1-CFG',
            'test_type': 'Gain',
            'test_category': 'Rx',
            'remark': 'CORE Run',
            'power': -75.5,
            'doppler': true,
            'fast_uplink': false,
            'tsm': 'TSM-1',
            'tsm_path': 'P1',
            'attn_no': 2,
            'attn_value': 10.5,
            'sa': 'SA-1',
            'vsa': 'VSA-1',
            'profile': 'Trace',
          },
          'progress': {
            'TestStatus': [
              {
                'TestName': 'Gain',
                'TestCategory': 'Rx',
                'Configuration': 'Rx-1-CFG',
                'TestStatus': 'Running',
              },
            ],
            'Progress': {
              'TestName': 'Gain',
              'TestCategory': 'Rx',
              'Configuration': 'Rx-1-CFG',
              'CurrentStep': 'Measurement',
              'ErrorMessage': '',
              'DBValidationStatus': 'OK',
              'Instruments': ['SA-1'],
              'InstrumentStatus': ['Connected'],
              'PreTestTMMnemonics': [],
              'PreTestTMValues': [],
              'MeasurementSteps': ['Gain Step'],
              'MeasurementValues': ['-50.0 dBm'],
              'MeasurementStatus': ['Success'],
              'PostTestTMMnemonics': [],
              'PostTestTMValues': [],
            },
            'Summary': [],
            'UI': {},
            'OK': true,
            'Message': '',
          },
          'elapsed_ms': 2500,
        },
      }, true);

      expect(status.isConnected, isTrue);
      expect(status.isOperationRunning, isTrue);
      expect(status.lockOwner, 'remote');
      expect(status.activeOperation, 'start_test');
      expect(status.remote.connected, isTrue);
      expect(status.remote.clientIP, '172.20.1.5');
      expect(status.remote.state, 'RUNNING');
      expect(status.remote.sessionID, 'sess-123');
      expect(status.remote.testID, 77);
      expect(status.remote.stagedParams.configuration, 'Rx-1-CFG');
      expect(status.remote.stagedParams.power, -75.5);
      expect(status.remote.stagedParams.doppler, isTrue);
      expect(status.remote.stagedParams.attnNo, 2);
      expect(status.remote.stagedParams.attnValue, 10.5);
      expect(status.remote.stagedParams.profile, 'Trace');
      expect(status.remote.progress, isNotNull);
      expect(status.remote.progress!.testStatus.length, 1);
      expect(status.remote.isActive, isTrue);
    });

    test('ServerService toggles and auto-resets Remote view when CORE leaves idle', () {
      final service = ServerService(autoConnect: false);
      addTearDown(service.dispose);

      expect(service.showRemoteToggle, isFalse);
      expect(service.isRemoteView, isFalse);

      service.updateStatusForTest(
        ServerStatus(
          isConnected: true,
          remote: const RemoteUIState(
            connected: true,
            clientIP: '172.20.1.10',
            state: 'IDLE',
          ),
        ),
      );
      expect(service.showRemoteToggle, isTrue);
      expect(service.isRemoteView, isFalse);

      service.setRemoteView(true);
      expect(service.isRemoteView, isTrue);

      service.updateStatusForTest(
        ServerStatus(
          isConnected: true,
          remote: const RemoteUIState(connected: false, state: 'IDLE'),
        ),
      );
      expect(service.showRemoteToggle, isFalse);
      expect(service.isRemoteView, isFalse);
    });
  });

  group('MainLayout & RemoteMirrorScreen Widget Tests', () {
    testWidgets('Shows [Local | Remote] toggle defaulting to Local, locks local controls, shows grace banner, and renders read-only mirror', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final serverService = ServerService(autoConnect: false);
      final notificationService = NotificationService();
      addTearDown(serverService.dispose);
      addTearDown(notificationService.dispose);

      final bootstrap = _makeTestBootstrapData();

      // 1. Disconnected & idle: no toggle, START TEST enabled on TestScreen
      serverService.updateStatusForTest(
        ServerStatus(
          satelliteName: 'GSAT-X',
          testPhase: 'TVAC',
          isConnected: true,
          bootstrapData: bootstrap,
          remote: const RemoteUIState(connected: false, state: 'IDLE'),
        ),
      );

      await tester.pumpWidget(
        _buildHarness(
          serverService: serverService,
          notificationService: notificationService,
          child: const TestScreen(),
        ),
      );
      await tester.pump();

      expect(find.text('Local'), findsNothing);
      expect(find.text('Remote'), findsNothing);
      expect(find.byType(RemoteMirrorScreen, skipOffstage: false), findsOneWidget);
      expect(find.text('CORE Remote Operations Mirror'), findsNothing);

      final startBtnFinder = find.widgetWithText(ElevatedButton, 'START TEST');
      expect(startBtnFinder, findsOneWidget);
      expect(tester.widget<ElevatedButton>(startBtnFinder).onPressed, isNotNull);

      // 2. CORE connects and starts remote test: toggle visible (defaults Local),
      //    active banner shown, START TEST button disabled.
      serverService.updateStatusForTest(
        ServerStatus(
          satelliteName: 'GSAT-X',
          testPhase: 'TVAC',
          isConnected: true,
          isOperationRunning: true,
          lockOwner: 'remote',
          activeOperation: 'start_test',
          bootstrapData: bootstrap,
          remote: RemoteUIState.fromJson({
            'connected': true,
            'client_ip': '172.20.1.5',
            'state': 'RUNNING',
            'active_action': 'start_test',
            'session_id': 'sess-abc',
            'staged_params': {
              'configuration': 'Rx-1-CFG',
              'test_type': 'Gain',
              'test_category': 'Rx',
              'power': -80.0,
            },
            'progress': {
              'TestStatus': [
                {
                  'TestName': 'Gain',
                  'TestCategory': 'Rx',
                  'Configuration': 'Rx-1-CFG',
                  'TestStatus': 'InProgress',
                },
              ],
              'Progress': {
                'TestName': 'Gain',
                'TestCategory': 'Rx',
                'Configuration': 'Rx-1-CFG',
                'CurrentStep': 'Measurement',
                'ErrorMessage': '',
                'DBValidationStatus': 'OK',
                'Instruments': ['SA-1'],
                'InstrumentStatus': ['Connected'],
                'PreTestTMMnemonics': [],
                'PreTestTMValues': [],
                'MeasurementSteps': ['Gain Check'],
                'MeasurementValues': ['41.2 dB'],
                'MeasurementStatus': ['Success'],
                'PostTestTMMnemonics': [],
                'PostTestTMValues': [],
              },
              'Summary': [],
              'UI': {},
              'OK': true,
              'Message': '',
            },
          }),
        ),
      );
      await tester.pump();

      expect(find.text('Local'), findsOneWidget);
      expect(find.text('Remote'), findsOneWidget);
      expect(find.text('CORE Controller Connected (172.20.1.5)'), findsOneWidget);
      expect(
        find.text(
          'Remote operation (CORE) in progress — local start and hardware controls are locked',
        ),
        findsOneWidget,
      );
      expect(serverService.isRemoteView, isFalse);
      expect(tester.widget<ElevatedButton>(startBtnFinder).onPressed, isNull);

      // 3. Switch to Remote Mirror view -> shows TestProgressView (live, no ABORT)
      await tester.tap(find.text('Remote'));
      await tester.pump();

      expect(serverService.isRemoteView, isTrue);
      expect(find.text('CORE Remote Operations Mirror'), findsOneWidget);
      expect(find.text('READ-ONLY'), findsOneWidget);
      expect(find.byType(TestProgressView), findsOneWidget);
      expect(find.text('PLANNED TESTS'), findsOneWidget);
      expect(find.textContaining('ABORT'), findsNothing);

      // 4. Grace countdown banner while disconnected mid-operation
      serverService.updateStatusForTest(
        serverService.status.copyWith(
          remote: RemoteUIState.fromJson({
            'connected': false,
            'client_ip': '172.20.1.5',
            'state': 'RUNNING',
            'active_action': 'start_test',
            'grace_remaining_sec': 19,
          }),
        ),
      );
      await tester.pump();

      expect(
        find.text('CORE disconnected — auto-stopping in 19s unless reconnected'),
        findsOneWidget,
      );

      // 5. Completed result summary + read-only View PDF Report button (no progress spinner)
      serverService.updateStatusForTest(
        serverService.status.copyWith(
          isOperationRunning: false,
          lockOwner: '',
          activeOperation: '',
          remote: RemoteUIState.fromJson({
            'connected': true,
            'client_ip': '172.20.1.5',
            'state': 'COMPLETED',
            'active_action': 'start_test',
            'elapsed_ms': 1400,
            'staged_params': {
              'configuration': 'Rx-1-CFG',
              'test_type': 'Gain',
              'test_category': 'Rx',
              'power': -80.0,
            },
            'last_result': {
              'status': 'OK',
              'summary': 'Gain passed',
              'active_action': 'start_test',
              'configuration': 'Rx-1-CFG',
              'test_type': 'Gain',
              'test_category': 'Rx',
              'date': '2026-12-03',
              'time': '10:30:00',
              'tables': [
                {
                  'name': 'Gain Summary',
                  'header': ['Parameter', 'Measured'],
                  'rows': [
                    [
                      {'value': 'Average Gain'},
                      {'value': '41.2 dB', 'success': true},
                    ],
                  ],
                },
              ],
            },
          }),
        ),
      );
      await tester.pump();

      expect(find.text('Gain passed'), findsOneWidget);
      expect(find.text('Gain Summary'), findsOneWidget);
      expect(find.text('41.2 dB'), findsOneWidget);
      expect(find.text('View PDF Report'), findsOneWidget);
      expect(find.text('STAGED REMOTE PARAMETERS'), findsOneWidget);

      // 6. CORE disconnects while idle -> returns to Local view and hides toggle
      serverService.updateStatusForTest(
        serverService.status.copyWith(
          remote: const RemoteUIState(connected: false, state: 'IDLE'),
        ),
      );
      await tester.pump();

      expect(serverService.isRemoteView, isFalse);
      expect(find.text('Local'), findsNothing);
      expect(find.text('Remote'), findsNothing);
      expect(find.text('CORE Remote Operations Mirror'), findsNothing);
      expect(tester.widget<ElevatedButton>(startBtnFinder).onPressed, isNotNull);
    });
  });
}
