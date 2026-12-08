import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';
// Note: dart:html is for web only. Flutter web client specific.
// Using conditional import would be better if multi-platform, but this is a web project.
import 'package:web/web.dart' as web;

class RemoteStagedParams {
  final String configuration;
  final String testType;
  final String testCategory;
  final String remark;
  final double power;
  final bool doppler;
  final bool fastUplink;
  final String tsm;
  final String tsmPath;
  final int attnNo;
  final double attnValue;
  final String sa;
  final String vsa;
  final String profile;

  const RemoteStagedParams({
    this.configuration = '',
    this.testType = '',
    this.testCategory = '',
    this.remark = '',
    this.power = -90.0,
    this.doppler = false,
    this.fastUplink = false,
    this.tsm = '',
    this.tsmPath = '',
    this.attnNo = 1,
    this.attnValue = 0.0,
    this.sa = '',
    this.vsa = '',
    this.profile = 'Screenshot',
  });

  factory RemoteStagedParams.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const RemoteStagedParams();
    return RemoteStagedParams(
      configuration: json['configuration'] ?? '',
      testType: json['test_type'] ?? '',
      testCategory: json['test_category'] ?? '',
      remark: json['remark'] ?? '',
      power: (json['power'] as num?)?.toDouble() ?? -90.0,
      doppler: json['doppler'] == true,
      fastUplink: json['fast_uplink'] == true,
      tsm: json['tsm'] ?? '',
      tsmPath: json['tsm_path'] ?? '',
      attnNo: (json['attn_no'] as num?)?.toInt() ?? 1,
      attnValue: (json['attn_value'] as num?)?.toDouble() ?? 0.0,
      sa: json['sa'] ?? '',
      vsa: json['vsa'] ?? '',
      profile: json['profile'] ?? 'Screenshot',
    );
  }
}

class RemoteUIState {
  final bool connected;
  final String clientIP;
  final String state;
  final String activeAction;
  final String sessionID;
  final int testID;
  final String phase;
  final int disconnectGraceSec;
  final int graceRemainingSec;
  final RemoteStagedParams stagedParams;
  final TestProgressResponse? progress;
  final Map<String, dynamic>? lastResult;
  final String lastError;
  final int elapsedMS;

  const RemoteUIState({
    this.connected = false,
    this.clientIP = '',
    this.state = 'IDLE',
    this.activeAction = '',
    this.sessionID = '',
    this.testID = 0,
    this.phase = 'IDLE',
    this.disconnectGraceSec = 30,
    this.graceRemainingSec = 0,
    this.stagedParams = const RemoteStagedParams(),
    this.progress,
    this.lastResult,
    this.lastError = '',
    this.elapsedMS = 0,
  });

  factory RemoteUIState.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const RemoteUIState();
    return RemoteUIState(
      connected: json['connected'] == true,
      clientIP: json['client_ip'] ?? '',
      state: json['state'] ?? 'IDLE',
      activeAction: json['active_action'] ?? '',
      sessionID: json['session_id'] ?? '',
      testID: (json['test_id'] as num?)?.toInt() ?? 0,
      phase: json['phase'] ?? 'IDLE',
      disconnectGraceSec: (json['disconnect_grace_sec'] as num?)?.toInt() ?? 30,
      graceRemainingSec: (json['grace_remaining_sec'] as num?)?.toInt() ?? 0,
      stagedParams: RemoteStagedParams.fromJson(
        json['staged_params'] is Map
            ? Map<String, dynamic>.from(json['staged_params'] as Map)
            : null,
      ),
      progress: json['progress'] is Map
          ? TestProgressResponse.fromJson(
              Map<String, dynamic>.from(json['progress'] as Map),
            )
          : null,
      lastResult: json['last_result'] != null
          ? Map<String, dynamic>.from(json['last_result'] as Map)
          : null,
      lastError: json['last_error'] ?? '',
      elapsedMS: (json['elapsed_ms'] as num?)?.toInt() ?? 0,
    );
  }

  bool get isActive => state == 'RUNNING' || state == 'PROCESSING';
}

class ServerStatus {
  final String satelliteName;
  final String testPhase;
  final double memoryUsed;
  final double cpuUsed;
  final bool isConnected;
  final bool isOperationRunning;
  final String lockOwner;
  final String activeOperation;
  final RemoteUIState remote;
  final BootstrapData? bootstrapData;

  ServerStatus({
    this.satelliteName = 'Unknown',
    this.testPhase = 'Unknown',
    this.memoryUsed = 0.0,
    this.cpuUsed = 0.0,
    this.isConnected = false,
    this.isOperationRunning = false,
    this.lockOwner = '',
    this.activeOperation = '',
    this.remote = const RemoteUIState(),
    this.bootstrapData,
  });

  ServerStatus copyWith({
    String? satelliteName,
    String? testPhase,
    double? memoryUsed,
    double? cpuUsed,
    bool? isConnected,
    bool? isOperationRunning,
    String? lockOwner,
    String? activeOperation,
    RemoteUIState? remote,
    BootstrapData? bootstrapData,
  }) {
    return ServerStatus(
      satelliteName: satelliteName ?? this.satelliteName,
      testPhase: testPhase ?? this.testPhase,
      memoryUsed: memoryUsed ?? this.memoryUsed,
      cpuUsed: cpuUsed ?? this.cpuUsed,
      isConnected: isConnected ?? this.isConnected,
      isOperationRunning: isOperationRunning ?? this.isOperationRunning,
      lockOwner: lockOwner ?? this.lockOwner,
      activeOperation: activeOperation ?? this.activeOperation,
      remote: remote ?? this.remote,
      bootstrapData: bootstrapData ?? this.bootstrapData,
    );
  }

  factory ServerStatus.fromJson(
    Map<String, dynamic> json,
    bool connected, {
    BootstrapData? bootstrap,
  }) {
    return ServerStatus(
      satelliteName: json['SatelliteName'] ?? 'Unknown',
      testPhase: json['TestPhase'] ?? 'Unknown',
      memoryUsed: (json['MemoryUsed'] as num?)?.toDouble() ?? 0.0,
      cpuUsed: (json['CPUUsed'] as num?)?.toDouble() ?? 0.0,
      isConnected: connected,
      isOperationRunning: json['IsOperationRunning'] == true,
      lockOwner: json['LockOwner'] ?? '',
      activeOperation: json['ActiveOperation'] ?? '',
      remote: RemoteUIState.fromJson(json['Remote'] as Map<String, dynamic>?),
      bootstrapData: bootstrap,
    );
  }
}

class BootstrapData {
  final RFUplinkMetaData rfuData;
  final AllTests testData;
  final StabilityMetadata stabilityData;
  final StabilityReportMetadataResponse stabilityReportsData;
  final SpectrumDumpMetadata spectrumDumpData;
  final MonitorMetadata monitorData;
  final TVACCableLossMetadata tvacCableLossData;
  final CableLossMetadata cableLossData;
  final DatabaseMetadata databaseData;
  final ReportsResponse reportsData;
  final TSMInternalLossMetadata tsmInternalLossData;
  final UCDCMetadata ucdcData;
  final AttnMetaData attnData;
  final GTxMeasurementMetadata gtxData;
  final SCPIDetails scpiData;
  final String plannerData;
  final List<String> plannerList;

  BootstrapData({
    required this.rfuData,
    required this.testData,
    required this.stabilityData,
    required this.stabilityReportsData,
    required this.spectrumDumpData,
    required this.monitorData,
    required this.tvacCableLossData,
    required this.cableLossData,
    required this.databaseData,
    required this.reportsData,
    required this.tsmInternalLossData,
    required this.ucdcData,
    required this.attnData,
    required this.gtxData,
    required this.scpiData,
    required this.plannerData,
    required this.plannerList,
  });

  factory BootstrapData.fromJson(Map<String, dynamic> json) {
    return BootstrapData(
      rfuData: _parseField(
        'RFUplinkData',
        () => RFUplinkMetaData.fromJson(json['RFUplinkData'] ?? {}),
      ),
      testData: _parseField(
        'TestData',
        () => AllTests.fromJson(json['TestData'] ?? {}),
      ),
      stabilityData: _parseField(
        'StabilityData',
        () => StabilityMetadata.fromJson(json['StabilityData'] ?? {}),
      ),
      stabilityReportsData: _parseField(
        'StabilityReportsData',
        () => StabilityReportMetadataResponse.fromJson(
          json['StabilityReportsData'] ?? {},
        ),
      ),
      spectrumDumpData: _parseField(
        'SpectrumDumpData',
        () => SpectrumDumpMetadata.fromJson(json['SpectrumDumpData'] ?? {}),
      ),
      monitorData: _parseField(
        'MonitorData',
        () => MonitorMetadata.fromJson(json['MonitorData'] ?? {}),
      ),
      tvacCableLossData: _parseField(
        'TVACCableLossData',
        () => TVACCableLossMetadata.fromJson(json['TVACCableLossData'] ?? {}),
      ),
      cableLossData: _parseField(
        'CableLossData',
        () => CableLossMetadata.fromJson(json['CableLossData'] ?? {}),
      ),
      databaseData: _parseField(
        'DatabaseData',
        () => DatabaseMetadata.fromJson(json['DatabaseData'] ?? {}),
      ),
      reportsData: _parseField(
        'ReportsData',
        () => ReportsResponse.fromJson(json['ReportsData'] ?? {}),
      ),
      tsmInternalLossData: _parseField(
        'TSMInternalLossData',
        () =>
            TSMInternalLossMetadata.fromJson(json['TSMInternalLossData'] ?? {}),
      ),
      ucdcData: _parseField(
        'UCDCData',
        () => UCDCMetadata.fromJson(json['UCDCData'] ?? {}),
      ),
      attnData: _parseField(
        'AttnData',
        () => AttnMetaData.fromJson(json['AttnData'] ?? {}),
      ),
      gtxData: _parseField(
        'GTxData',
        () => GTxMeasurementMetadata.fromJson(json['GTxData'] ?? {}),
      ),
      scpiData: _parseField(
        'SCPIData',
        () => SCPIDetails.fromJson(json['SCPIData'] ?? {}),
      ),
      plannerData: json['PlannerData'] ?? '',
      plannerList: List<String>.from(json['PlannerList'] ?? []),
    );
  }

  static T _parseField<T>(String name, T Function() parser) {
    try {
      return parser();
    } catch (e) {
      debugPrint('Error parsing BootstrapData field "$name": $e');
      throw 'Error in $name: $e';
    }
  }
}

class UplinkConfigInformation {
  final double powerAtSC;
  final double saLoss;
  final double scLoss;

  UplinkConfigInformation({
    required this.powerAtSC,
    required this.saLoss,
    required this.scLoss,
  });

  factory UplinkConfigInformation.fromJson(Map<String, dynamic> json) {
    return UplinkConfigInformation(
      powerAtSC: (json['PowerAtSC'] as num?)?.toDouble() ?? 0.0,
      saLoss: (json['SALoss'] as num?)?.toDouble() ?? 0.0,
      scLoss: (json['SCLoss'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class ConfigPathInformation {
  final String path;
  final String mnemonic;

  ConfigPathInformation({required this.path, required this.mnemonic});

  factory ConfigPathInformation.fromJson(Map<String, dynamic> json) {
    return ConfigPathInformation(
      path: json['Path'] ?? '',
      mnemonic: json['Mnemonic'] ?? '',
    );
  }
}

class RFUplinkMetaData {
  final List<String> uplinkConfigs;
  final Map<String, UplinkConfigInformation> uplinkConfigInformation;
  final List<String> tsms;
  final List<String> allConfigs;
  final Map<String, List<ConfigPathInformation>> configPathInformation;
  final bool ok;
  final String message;

  RFUplinkMetaData({
    required this.uplinkConfigs,
    required this.uplinkConfigInformation,
    required this.tsms,
    required this.allConfigs,
    required this.configPathInformation,
    required this.ok,
    required this.message,
  });

  factory RFUplinkMetaData.fromJson(Map<String, dynamic> json) {
    var uplinkConfigInfoMap = <String, UplinkConfigInformation>{};
    if (json['UplinkConfigInformation'] != null &&
        json['UplinkConfigInformation'] is Map) {
      (json['UplinkConfigInformation'] as Map).forEach((key, value) {
        if (value is Map<String, dynamic>) {
          uplinkConfigInfoMap[key.toString()] =
              UplinkConfigInformation.fromJson(value);
        }
      });
    }

    var configPathInfoMap = <String, List<ConfigPathInformation>>{};
    if (json['ConfigPathInformation'] != null &&
        json['ConfigPathInformation'] is Map) {
      (json['ConfigPathInformation'] as Map).forEach((key, value) {
        if (value is List) {
          configPathInfoMap[key.toString()] = value
              .map(
                (i) =>
                    ConfigPathInformation.fromJson(i as Map<String, dynamic>),
              )
              .toList();
        }
      });
    }

    return RFUplinkMetaData(
      uplinkConfigs:
          (json['UplinkConfigs'] as List?)?.map((e) => e.toString()).toList() ??
          [],
      uplinkConfigInformation: uplinkConfigInfoMap,
      tsms: (json['TSMs'] as List?)?.map((e) => e.toString()).toList() ?? [],
      allConfigs:
          (json['AllConfigs'] as List?)?.map((e) => e.toString()).toList() ??
          [],
      configPathInformation: configPathInfoMap,
      ok: json['OK'] == true,
      message: json['Message']?.toString() ?? '',
    );
  }
}

class LinkStatus {
  final List<String> removeConfigs;
  final bool tsmConnected;
  final List<String> switchStatus;
  final double attn1Value;
  final double attn2Value;
  final bool ok;
  final String message;

  LinkStatus({
    required this.removeConfigs,
    required this.tsmConnected,
    required this.switchStatus,
    required this.attn1Value,
    required this.attn2Value,
    required this.ok,
    required this.message,
  });

  factory LinkStatus.fromJson(Map<String, dynamic> json) {
    return LinkStatus(
      removeConfigs: List<String>.from(json['RemoveConfigs'] ?? []),
      tsmConnected: json['TSMConnected'] ?? false,
      switchStatus: List<String>.from(json['SwitchStatus'] ?? []),
      attn1Value: (json['Attn1Value'] as num?)?.toDouble() ?? 0.0,
      attn2Value: (json['Attn2Value'] as num?)?.toDouble() ?? 0.0,
      ok: json['OK'] ?? false,
      message: json['Message'] ?? '',
    );
  }
}

class Ack {
  final bool ok;
  final String message;

  Ack({required this.ok, required this.message});

  factory Ack.fromJson(Map<String, dynamic> json) {
    return Ack(ok: json['OK'] ?? false, message: json['Message'] ?? '');
  }
}

class TestStatus {
  final String testType;
  final String testCategory;
  final String config;
  final String testStatus;

  TestStatus({
    required this.testType,
    required this.testCategory,
    required this.config,
    required this.testStatus,
  });

  factory TestStatus.fromJson(Map<String, dynamic> json) {
    return TestStatus(
      testType: json['TestType'] ?? '',
      testCategory: json['TestCategory'] ?? '',
      config: json['Config'] ?? '',
      testStatus: json['TestStatus'] ?? '',
    );
  }
}

class SummaryCell {
  final String value;
  final bool error;
  final bool success;
  final bool warning;

  SummaryCell({
    required this.value,
    this.error = false,
    this.success = false,
    this.warning = false,
  });

  factory SummaryCell.fromJson(Map<String, dynamic> json) {
    return SummaryCell(
      value: (json['Value'] ?? json['value'])?.toString() ?? '',
      error: (json['Error'] ?? json['error']) == true,
      success: (json['Success'] ?? json['success']) == true,
      warning: (json['Warning'] ?? json['warning']) == true,
    );
  }
}

class SummaryTable {
  final List<String> header;
  final List<List<SummaryCell>> data;

  SummaryTable({required this.header, required this.data});

  factory SummaryTable.fromJson(Map<String, dynamic> json) {
    var headerData = json['Header'] ?? json['header'];
    var header = headerData != null
        ? List<String>.from(headerData)
        : <String>[];

    var dataRows = <List<SummaryCell>>[];
    var dataField = json['Data'] ?? json['data'];
    if (dataField != null && dataField is List) {
      for (var row in dataField) {
        if (row is List) {
          dataRows.add(
            row
                .map((c) => SummaryCell.fromJson(c as Map<String, dynamic>))
                .toList(),
          );
        }
      }
    }
    return SummaryTable(header: header, data: dataRows);
  }
}

class StabilityMetadata {
  final List<String> instrumentTypes;
  final Map<String, List<String>> instruments;
  final Map<String, List<String>> parameters;
  final List<SpectrumProfile> profiles;
  final List<String> plConfigs;
  final List<String> pulseProfiles;
  final List<String> ppmChannels;
  final bool ok;
  final String message;

  StabilityMetadata({
    required this.instrumentTypes,
    required this.instruments,
    required this.parameters,
    required this.profiles,
    required this.plConfigs,
    required this.pulseProfiles,
    required this.ppmChannels,
    required this.ok,
    required this.message,
  });

  factory StabilityMetadata.fromJson(Map<String, dynamic> json) {
    return StabilityMetadata(
      instrumentTypes:
          (json['InstrumentTypes'] as List?)
              ?.map((e) => e.toString())
              .toList() ??
          [],
      instruments:
          (json['Instruments'] as Map?)?.map(
            (key, value) => MapEntry(
              key.toString(),
              (value as List?)?.map((e) => e.toString()).toList() ?? [],
            ),
          ) ??
          {},
      parameters:
          (json['Parameters'] as Map?)?.map(
            (key, value) => MapEntry(
              key.toString(),
              (value as List?)?.map((e) => e.toString()).toList() ?? [],
            ),
          ) ??
          {},
      profiles:
          (json['Profiles'] as List?)
              ?.map((e) => SpectrumProfile.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
      plConfigs:
          (json['PLConfigs'] as List?)?.map((e) => e.toString()).toList() ?? [],
      pulseProfiles:
          (json['PulseProfiles'] as List?)?.map((e) => e.toString()).toList() ??
          [],
      ppmChannels:
          (json['PPMChannels'] as List?)?.map((e) => e.toString()).toList() ??
          [],
      ok: json['OK'] == true,
      message: json['Message']?.toString() ?? '',
    );
  }
}

class DeviceProfileDetails {
  final String gtxName;
  final String saName;
  final String vsaName;
  final String pmName;
  final String ppmName;
  final String sgName;
  final String tsmName;

  DeviceProfileDetails({
    required this.gtxName,
    required this.saName,
    required this.vsaName,
    required this.pmName,
    required this.ppmName,
    required this.sgName,
    required this.tsmName,
  });

  factory DeviceProfileDetails.fromJson(Map<String, dynamic> json) {
    return DeviceProfileDetails(
      gtxName: json['GTxName'] ?? '',
      saName: json['SAName'] ?? '',
      vsaName: json['VSAName'] ?? '',
      pmName: json['PMName'] ?? '',
      ppmName: json['PPMName'] ?? '',
      sgName: json['SGName'] ?? '',
      tsmName: json['TSMName'] ?? '',
    );
  }
}

class FrequencyPair {
  final int input;
  final int output;

  FrequencyPair({required this.input, required this.output});

  factory FrequencyPair.fromJson(Map<dynamic, dynamic> json) => FrequencyPair(
        input: (json['Input'] is num
                ? (json['Input'] as num).toInt()
                : int.tryParse(json['Input']?.toString() ?? '')) ?? 0,
        output: (json['Output'] is num
                ? (json['Output'] as num).toInt()
                : int.tryParse(json['Output']?.toString() ?? '')) ?? 0,
      );
}

class UCDCDetails {
  final double inputFrequency;
  final double outputFrequency;
  final double loFrequency;
  final int stageFactor;
  final List<FrequencyPair> frequencyMap;

  UCDCDetails({
    required this.inputFrequency,
    required this.outputFrequency,
    required this.loFrequency,
    this.stageFactor = 1,
    this.frequencyMap = const [],
  });

  factory UCDCDetails.fromJson(Map<dynamic, dynamic> json) {
    var rawMap = json['frequencyMap'] ?? json['FrequencyMap'];
    var mapList = <FrequencyPair>[];
    if (rawMap is List) {
      for (var item in rawMap) {
        if (item is Map) {
          mapList.add(FrequencyPair.fromJson(item));
        }
      }
    }
    return UCDCDetails(
      inputFrequency: (json['InputFrequency'] is num
              ? (json['InputFrequency'] as num).toDouble()
              : double.tryParse(json['InputFrequency']?.toString() ?? '')) ?? 0.0,
      outputFrequency: (json['OutputFrequency'] is num
              ? (json['OutputFrequency'] as num).toDouble()
              : double.tryParse(json['OutputFrequency']?.toString() ?? '')) ?? 0.0,
      loFrequency: (json['LOFrequency'] is num
              ? (json['LOFrequency'] as num).toDouble()
              : double.tryParse(json['LOFrequency']?.toString() ?? '')) ?? 0.0,
      stageFactor: (json['stageFactor'] is num
              ? (json['stageFactor'] as num).toInt()
              : int.tryParse(json['stageFactor']?.toString() ?? '')) ??
          (json['StageFactor'] is num
              ? (json['StageFactor'] as num).toInt()
              : int.tryParse(json['StageFactor']?.toString() ?? '')) ??
          1,
      frequencyMap: mapList,
    );
  }
}

class UCDCTestMetadata {
  final String code;
  final String displayName;
  final String category;

  UCDCTestMetadata({
    required this.code,
    required this.displayName,
    required this.category,
  });

  factory UCDCTestMetadata.fromJson(Map<String, dynamic> json) {
    return UCDCTestMetadata(
      code: json['Code'] ?? '',
      displayName: json['DisplayName'] ?? '',
      category: json['Category'] ?? '',
    );
  }
}

class UCDCMetadata {
  final List<String> converters;
  final List<String> resultConverters;
  final Map<String, UCDCDetails> converterDetails;
  final List<String> deviceProfiles;
  final Map<String, DeviceProfileDetails> deviceMapping;
  final List<String> signalGenerators;
  final List<UCDCTestMetadata> availableTests;
  final bool ok;
  final String message;

  UCDCMetadata({
    required this.converters,
    required this.resultConverters,
    required this.converterDetails,
    required this.deviceProfiles,
    required this.deviceMapping,
    required this.signalGenerators,
    required this.availableTests,
    required this.ok,
    required this.message,
  });

  factory UCDCMetadata.fromJson(Map<String, dynamic> json) {
    var converterDetailsMap = <String, UCDCDetails>{};
    if (json['ConverterDetails'] is Map) {
      (json['ConverterDetails'] as Map).forEach((key, value) {
        if (value is Map) {
          converterDetailsMap[key.toString()] =
              UCDCDetails.fromJson(Map<dynamic, dynamic>.from(value));
        }
      });
    }

    var deviceMappingMap = <String, DeviceProfileDetails>{};
    if (json['DeviceMapping'] is Map) {
      (json['DeviceMapping'] as Map).forEach((key, value) {
        if (value is Map) {
          deviceMappingMap[key.toString()] =
              DeviceProfileDetails.fromJson(Map<String, dynamic>.from(value));
        }
      });
    }

    return UCDCMetadata(
      converters: List<String>.from(json['Converters'] ?? []),
      resultConverters: List<String>.from(json['ResultConverters'] ?? []),
      converterDetails: converterDetailsMap,
      deviceProfiles: List<String>.from(json['DeviceProfiles'] ?? []),
      deviceMapping: deviceMappingMap,
      signalGenerators: List<String>.from(json['SignalGenerators'] ?? []),
      availableTests:
          (json['AvailableTests'] as List?)
              ?.map((e) => UCDCTestMetadata.fromJson(e))
              .toList() ??
          [],
      ok: json['OK'] ?? false,
      message: json['Message'] ?? '',
    );
  }
}

class GTxMeasurementMetadata {
  final List<String> deviceProfile;
  final Map<String, DeviceProfileDetails> deviceMapping;
  final bool ok;
  final String message;

  GTxMeasurementMetadata({
    required this.deviceProfile,
    required this.deviceMapping,
    required this.ok,
    required this.message,
  });

  factory GTxMeasurementMetadata.fromJson(Map<String, dynamic> json) {
    var deviceMappingMap = <String, DeviceProfileDetails>{};
    if (json['DeviceMapping'] != null) {
      (json['DeviceMapping'] as Map<String, dynamic>).forEach((key, value) {
        deviceMappingMap[key] = DeviceProfileDetails.fromJson(value);
      });
    }

    return GTxMeasurementMetadata(
      deviceProfile: List<String>.from(json['DeviceProfile'] ?? []),
      deviceMapping: deviceMappingMap,
      ok: json['OK'] ?? false,
      message: json['Message'] ?? '',
    );
  }
}

class SpectrumProfile {
  final String profileName;
  final double centerFrequency;
  final double span;
  final double rbw;
  final double vbw;

  SpectrumProfile({
    required this.profileName,
    required this.centerFrequency,
    required this.span,
    required this.rbw,
    required this.vbw,
  });

  factory SpectrumProfile.fromJson(Map<String, dynamic> json) {
    return SpectrumProfile(
      profileName: json['ProfileName'] ?? '',
      centerFrequency: (json['CenterFrequency'] as num?)?.toDouble() ?? 0.0,
      span: (json['Span'] as num?)?.toDouble() ?? 0.0,
      rbw: (json['RBW'] as num?)?.toDouble() ?? 0.0,
      vbw: (json['VBW'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class SpectrumDumpMetadata {
  final List<String> spectrumDumpMode;
  final Map<String, List<String>> instruments;
  final List<SpectrumProfile> spectrumProfiles;
  final List<String> screenshotProfiles;
  final bool ok;
  final String message;

  SpectrumDumpMetadata({
    required this.spectrumDumpMode,
    required this.instruments,
    required this.spectrumProfiles,
    required this.screenshotProfiles,
    required this.ok,
    required this.message,
  });

  factory SpectrumDumpMetadata.fromJson(Map<String, dynamic> json) {
    return SpectrumDumpMetadata(
      spectrumDumpMode: List<String>.from(json['SpectrumDumpMode'] ?? []),
      instruments:
          (json['Instruments'] as Map<String, dynamic>?)?.map(
            (key, value) => MapEntry(key, List<String>.from(value ?? [])),
          ) ??
          {},
      spectrumProfiles:
          (json['SpectrumProfiles'] as List?)
              ?.map((e) => SpectrumProfile.fromJson(e))
              .toList() ??
          [],
      screenshotProfiles: List<String>.from(json['ScreenshotProfiles'] ?? []),
      ok: json['OK'] ?? false,
      message: json['Message'] ?? '',
    );
  }
}

class MonitorMetadata {
  final List<String> instrumentTypes;
  final Map<String, List<String>> instruments;
  final bool ok;
  final String message;

  MonitorMetadata({
    required this.instrumentTypes,
    required this.instruments,
    required this.ok,
    required this.message,
  });

  factory MonitorMetadata.fromJson(Map<String, dynamic> json) {
    return MonitorMetadata(
      instrumentTypes: List<String>.from(json['InstrumentTypes'] ?? []),
      instruments:
          (json['Instruments'] as Map<String, dynamic>?)?.map(
            (key, value) => MapEntry(key, List<String>.from(value ?? [])),
          ) ??
          {},
      ok: json['OK'] ?? false,
      message: json['Message'] ?? '',
    );
  }
}

class MonitorResponse {
  final String image;
  final double pmChannelA;
  final double pmChannelB;
  final double ppmChannelAPeakPower;
  final double ppmChannelBPeakPower;
  final double ppmChannelAAvgPower;
  final double ppmChannelBAvgPower;
  final bool ok;
  final String message;

  MonitorResponse({
    required this.image,
    required this.pmChannelA,
    required this.pmChannelB,
    required this.ppmChannelAPeakPower,
    required this.ppmChannelBPeakPower,
    required this.ppmChannelAAvgPower,
    required this.ppmChannelBAvgPower,
    required this.ok,
    required this.message,
  });

  factory MonitorResponse.fromJson(Map<String, dynamic> json) {
    return MonitorResponse(
      image: json['Image'] ?? '',
      pmChannelA: (json['PMChannelA'] as num?)?.toDouble() ?? 0.0,
      pmChannelB: (json['PMChannelB'] as num?)?.toDouble() ?? 0.0,
      ppmChannelAPeakPower:
          (json['PPMChannelAPeakPower'] as num?)?.toDouble() ?? 0.0,
      ppmChannelBPeakPower:
          (json['PPMChannelBPeakPower'] as num?)?.toDouble() ?? 0.0,
      ppmChannelAAvgPower:
          (json['PPMChannelAAvgPower'] as num?)?.toDouble() ?? 0.0,
      ppmChannelBAvgPower:
          (json['PPMChannelBAvgPower'] as num?)?.toDouble() ?? 0.0,
      ok: json['OK'] ?? false,
      message: json['Message'] ?? '',
    );
  }
}

class MeasurementPoint {
  final double frequency;
  final double loss;
  final double delta;

  MeasurementPoint({
    required this.frequency,
    required this.loss,
    this.delta = 0.0,
  });

  factory MeasurementPoint.fromJson(Map<String, dynamic> json) {
    return MeasurementPoint(
      frequency: ((json['frequency'] as num?)?.toDouble() ?? 0.0) / 1e6,
      loss: (json['loss'] as num?)?.toDouble() ?? 0.0,
      delta: (json['delta'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class TVACCableLossRecord {
  final int slNo;
  final String cableName;
  final String cycleName;
  final String phase;
  final String date;
  final String time;
  final bool isReference;
  final List<MeasurementPoint> measurements;

  TVACCableLossRecord({
    required this.slNo,
    required this.cableName,
    required this.cycleName,
    required this.phase,
    required this.date,
    required this.time,
    required this.isReference,
    required this.measurements,
  });

  factory TVACCableLossRecord.fromJson(Map<String, dynamic> json) {
    return TVACCableLossRecord(
      slNo: json['slNo'] ?? 0,
      cableName: json['cableName'] ?? '',
      cycleName: json['cycleName'] ?? '',
      phase: json['phase'] ?? '',
      date: json['date'] ?? '',
      time: json['time'] ?? '',
      isReference: json['isReference'] ?? false,
      measurements:
          (json['measurements'] as List?)
              ?.map((e) => MeasurementPoint.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
    );
  }
}

class TVACCableLossMetadata {
  final List<double> frequencies;
  final List<String> deviceProfiles;
  final List<String> existingCables;
  final bool isPmZeroed;
  final bool ok;
  final String message;

  TVACCableLossMetadata({
    required this.frequencies,
    required this.deviceProfiles,
    required this.existingCables,
    required this.isPmZeroed,
    required this.ok,
    required this.message,
  });

  factory TVACCableLossMetadata.fromJson(Map<String, dynamic> json) {
    return TVACCableLossMetadata(
      frequencies:
          (json['frequencies'] as List?)
              ?.map((e) => (e as num).toDouble() / 1e6)
              .toList() ??
          [],
      deviceProfiles: List<String>.from(json['deviceProfiles'] ?? []),
      existingCables: List<String>.from(json['existingCables'] ?? []),
      isPmZeroed: json['isPmZeroed'] ?? false,
      ok: json['ok'] ?? false,
      message: json['message'] ?? '',
    );
  }
}

class CableLossMetadata {
  final List<String> frequencies;
  final List<String> deviceProfiles;
  final List<String> existingCables;
  final bool isPmZeroed;
  final bool ok;
  final String message;

  CableLossMetadata({
    required this.frequencies,
    required this.deviceProfiles,
    required this.existingCables,
    required this.isPmZeroed,
    required this.ok,
    required this.message,
  });

  factory CableLossMetadata.fromJson(Map<String, dynamic> json) {
    return CableLossMetadata(
      frequencies:
          (json['frequencies'] as List?)?.map((e) => e.toString()).toList() ??
          [],
      deviceProfiles:
          (json['deviceProfiles'] as List?)
              ?.map((e) => e.toString())
              .toList() ??
          [],
      existingCables:
          (json['existingCables'] as List?)
              ?.map((e) => e.toString())
              .toList() ??
          [],
      isPmZeroed: json['isPmZeroed'] == true,
      ok: json['ok'] == true,
      message: json['message']?.toString() ?? '',
    );
  }
}

class InternalLossPMOrCableEntry {
  final List<double> frequencies;
  final List<double> losses;
  final bool measured;

  InternalLossPMOrCableEntry({
    required this.frequencies,
    required this.losses,
    required this.measured,
  });

  factory InternalLossPMOrCableEntry.fromJson(Map<String, dynamic> json) {
    return InternalLossPMOrCableEntry(
      frequencies:
          (json['Frequencies'] as List?)
              ?.map((e) => (e as num).toDouble())
              .toList() ??
          [],
      losses:
          (json['Losses'] as List?)
              ?.map((e) => (e as num).toDouble())
              .toList() ??
          [],
      measured: json['Measured'] ?? false,
    );
  }
}

class InternalLossEntry {
  final String inputPort;
  final String outputPort;
  final String pathMnemonic;
  final List<double> frequencies;
  final List<double> losses;
  final bool measured;

  InternalLossEntry({
    required this.inputPort,
    required this.outputPort,
    required this.pathMnemonic,
    required this.frequencies,
    required this.losses,
    required this.measured,
  });

  factory InternalLossEntry.fromJson(Map<String, dynamic> json) {
    return InternalLossEntry(
      inputPort: json['InputPort'] ?? '',
      outputPort: json['OutputPort'] ?? '',
      pathMnemonic: json['PathMnemonic'] ?? '',
      frequencies:
          (json['Frequencies'] as List?)
              ?.map((e) => (e as num).toDouble() / 1e6)
              .toList() ??
          [],
      losses:
          (json['Losses'] as List?)
              ?.map((e) => (e as num).toDouble())
              .toList() ??
          [],
      measured: json['Measured'] ?? false,
    );
  }
}

class TSMInternalLossMeasured {
  final InternalLossPMOrCableEntry pm;
  final InternalLossPMOrCableEntry cable;
  final List<InternalLossEntry> paths;

  TSMInternalLossMeasured({
    required this.pm,
    required this.cable,
    required this.paths,
  });

  factory TSMInternalLossMeasured.fromJson(Map<String, dynamic> json) {
    return TSMInternalLossMeasured(
      pm: InternalLossPMOrCableEntry.fromJson(json['PM'] ?? {}),
      cable: InternalLossPMOrCableEntry.fromJson(json['Cable'] ?? {}),
      paths:
          (json['Paths'] as List?)
              ?.map((e) => InternalLossEntry.fromJson(e))
              .toList() ??
          [],
    );
  }
}

class TSMInternalLossMetadata {
  final List<String> deviceProfiles;
  final TSMInternalLossMeasured measuredLoss;
  final bool ok;
  final String message;

  TSMInternalLossMetadata({
    required this.deviceProfiles,
    required this.measuredLoss,
    required this.ok,
    required this.message,
  });

  factory TSMInternalLossMetadata.fromJson(Map<String, dynamic> json) {
    return TSMInternalLossMetadata(
      deviceProfiles: List<String>.from(json['DeviceProfile'] ?? []),
      measuredLoss: TSMInternalLossMeasured.fromJson(
        json['MeasuredLoss'] ?? {},
      ),
      ok: json['OK'] ?? false,
      message: json['Message'] ?? '',
    );
  }
}

class InternalLossMeasurementRequest {
  final String deviceProfile;
  final String pmChannel;
  final String mode;
  final String inputPort;
  final String outputPort;

  InternalLossMeasurementRequest({
    required this.deviceProfile,
    required this.pmChannel,
    required this.mode,
    required this.inputPort,
    required this.outputPort,
  });

  Map<String, dynamic> toJson() {
    return {
      'DeviceProfile': deviceProfile,
      'PMChannel': pmChannel,
      'Mode': mode,
      'InputPort': inputPort,
      'OutputPort': outputPort,
    };
  }
}

class AttnRange {
  final double max;
  final double min;
  final double stepSize;

  AttnRange({required this.max, required this.min, required this.stepSize});

  factory AttnRange.fromJson(Map<String, dynamic> json) {
    return AttnRange(
      max: (json['Max'] as num?)?.toDouble() ?? 0.0,
      min: (json['Min'] as num?)?.toDouble() ?? 0.0,
      stepSize: (json['StepSize'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class InstrumentDetails {
  final String ipAddress;
  final int portNo;

  InstrumentDetails({required this.ipAddress, required this.portNo});

  factory InstrumentDetails.fromJson(Map<String, dynamic> json) {
    return InstrumentDetails(
      ipAddress: json['IPAddress'] ?? '',
      portNo: (json['PortNo'] as num?)?.toInt() ?? 0,
    );
  }
}

class CommandDetails {
  final String mnemonic;
  final String command;
  final bool argument;
  final bool write;

  CommandDetails({
    required this.mnemonic,
    required this.command,
    required this.argument,
    required this.write,
  });

  factory CommandDetails.fromJson(Map<String, dynamic> json) {
    return CommandDetails(
      mnemonic: json['Mnemonic'] ?? '',
      command: json['Command'] ?? '',
      argument: json['Argument'] ?? false,
      write: json['Write'] ?? false,
    );
  }
}

class SCPIDetails {
  final List<String> instruments;
  final Map<String, InstrumentDetails> instrumentDetails;
  final Map<String, List<CommandDetails>> commands;
  final bool ok;
  final String message;

  SCPIDetails({
    required this.instruments,
    required this.instrumentDetails,
    required this.commands,
    required this.ok,
    required this.message,
  });

  factory SCPIDetails.fromJson(Map<String, dynamic> json) {
    var instrDetailsMap = <String, InstrumentDetails>{};
    if (json['InstrumentDetails'] != null) {
      (json['InstrumentDetails'] as Map<String, dynamic>).forEach((key, value) {
        instrDetailsMap[key] = InstrumentDetails.fromJson(value);
      });
    }

    var commandsMap = <String, List<CommandDetails>>{};
    if (json['Commands'] != null) {
      (json['Commands'] as Map<String, dynamic>).forEach((key, value) {
        if (value is List) {
          commandsMap[key] = value
              .map((e) => CommandDetails.fromJson(e as Map<String, dynamic>))
              .toList();
        }
      });
    }

    return SCPIDetails(
      instruments: List<String>.from(json['Instruments'] ?? []),
      instrumentDetails: instrDetailsMap,
      commands: commandsMap,
      ok: json['OK'] ?? false,
      message: json['Message'] ?? '',
    );
  }
}

class SCPICommandRequest {
  final String ipAddress;
  final int portNo;
  final List<String> commands;
  final List<double> delays;
  final List<bool> read;

  SCPICommandRequest({
    required this.ipAddress,
    required this.portNo,
    required this.commands,
    required this.delays,
    required this.read,
  });

  Map<String, dynamic> toJson() {
    return {
      'IPAddress': ipAddress,
      'PortNo': portNo,
      'Commands': commands,
      'Delays': delays,
      'Read': read,
    };
  }
}

class SCPICommandResponse {
  final String command;
  final String response;
  final bool ok;
  final String message;

  SCPICommandResponse({
    required this.command,
    required this.response,
    required this.ok,
    required this.message,
  });

  factory SCPICommandResponse.fromJson(Map<String, dynamic> json) {
    return SCPICommandResponse(
      command: json['Command'] ?? '',
      response: json['Response'] ?? '',
      ok: json['OK'] ?? false,
      message: json['Message'] ?? '',
    );
  }
}

class AttnMetaData {
  final List<String> deviceProfile;
  final List<String> receiver;
  final List<String> sprectrumProfile;
  final List<String> tsmConfig;
  final List<String> gtxComponents;
  final Map<String, AttnRange> attnRanges;
  final bool ok;
  final String message;

  AttnMetaData({
    required this.deviceProfile,
    required this.receiver,
    required this.sprectrumProfile,
    required this.tsmConfig,
    required this.gtxComponents,
    required this.attnRanges,
    required this.ok,
    required this.message,
  });

  factory AttnMetaData.fromJson(Map<String, dynamic> json) {
    var attnRangesMap = <String, AttnRange>{};
    if (json['AttnRanges'] != null) {
      (json['AttnRanges'] as Map<String, dynamic>).forEach((key, value) {
        attnRangesMap[key] = AttnRange.fromJson(value);
      });
    }

    return AttnMetaData(
      deviceProfile: List<String>.from(json['DeviceProfile'] ?? []),
      receiver: List<String>.from(json['Receiver'] ?? []),
      sprectrumProfile: List<String>.from(json['SprectrumProfile'] ?? []),
      tsmConfig: List<String>.from(json['TSMConfig'] ?? []),
      gtxComponents: List<String>.from(json['GTxComponents'] ?? []),
      attnRanges: attnRangesMap,
      ok: json['OK'] ?? false,
      message: json['Message'] ?? '',
    );
  }
}

class AttnMeasurementStatus {
  final int slNo;
  final double setAttn;
  final double measuredAttn;
  final double deviation;
  final bool hasData;
  final bool completed;
  final bool error;
  final String message;
  final bool plotDeviation;

  AttnMeasurementStatus({
    required this.slNo,
    required this.setAttn,
    required this.measuredAttn,
    required this.deviation,
    required this.hasData,
    required this.completed,
    required this.error,
    required this.message,
    required this.plotDeviation,
  });

  factory AttnMeasurementStatus.fromJson(Map<String, dynamic> json) {
    return AttnMeasurementStatus(
      slNo: json['SlNo'] ?? 0,
      setAttn: (json['SetAttn'] as num?)?.toDouble() ?? 0.0,
      measuredAttn: (json['MeasuredAttn'] as num?)?.toDouble() ?? 0.0,
      deviation: (json['Deviation'] as num?)?.toDouble() ?? 0.0,
      hasData: json['HasData'] ?? false,
      completed: json['Completed'] ?? false,
      error: json['Error'] ?? false,
      message: json['Message'] ?? '',
      plotDeviation: json['PlotDeviation'] ?? false,
    );
  }
}

class CorrectedDeviation {
  final double setValue;
  final double measuredDeviation;
  final double correctedDeviation;

  CorrectedDeviation({
    required this.setValue,
    required this.measuredDeviation,
    required this.correctedDeviation,
  });

  factory CorrectedDeviation.fromJson(Map<String, dynamic> json) {
    return CorrectedDeviation(
      setValue: (json['SetValue'] as num?)?.toDouble() ?? 0.0,
      measuredDeviation: (json['MeasuredDeviation'] as num?)?.toDouble() ?? 0.0,
      correctedDeviation:
          (json['CorrectedDeviation'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class AttnProgressResponse {
  final AttnMeasurementStatus? measurementStatus;
  final List<CorrectedDeviation>? deviations;
  final bool ok;
  final String message;

  AttnProgressResponse({
    this.measurementStatus,
    this.deviations,
    required this.ok,
    required this.message,
  });

  factory AttnProgressResponse.fromJson(Map<String, dynamic> json) {
    return AttnProgressResponse(
      measurementStatus: json['measurementStatus'] != null
          ? AttnMeasurementStatus.fromJson(json['measurementStatus'])
          : null,
      deviations: (json['deviations'] as List?)
          ?.map((e) => CorrectedDeviation.fromJson(e))
          .toList(),
      ok: json['ok'] ?? false,
      message: json['message'] ?? '',
    );
  }
}

class CableLossRecord {
  final int slNo;
  final String cableName;
  final double length;
  final String date;
  final String time;
  final List<MeasurementPoint> measurements;

  CableLossRecord({
    required this.slNo,
    required this.cableName,
    required this.length,
    required this.date,
    required this.time,
    required this.measurements,
  });

  factory CableLossRecord.fromJson(Map<String, dynamic> json) {
    return CableLossRecord(
      slNo: json['slNo'] ?? 0,
      cableName: json['cableName'] ?? '',
      length: (json['length'] as num?)?.toDouble() ?? 0.0,
      date: json['date'] ?? '',
      time: json['time'] ?? '',
      measurements:
          (json['measurements'] as List?)
              ?.map((e) => MeasurementPoint.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
    );
  }
}

class CableLossResponse {
  final List<CableLossRecord> history;
  final bool ok;
  final String message;

  CableLossResponse({
    required this.history,
    required this.ok,
    required this.message,
  });

  factory CableLossResponse.fromJson(Map<String, dynamic> json) {
    return CableLossResponse(
      history:
          (json['history'] as List?)
              ?.map((e) => CableLossRecord.fromJson(e))
              .toList() ??
          [],
      ok: json['ok'] ?? false,
      message: json['message'] ?? '',
    );
  }
}

class TVACCableLossResponse {
  final TVACCableLossRecord? latestRecord;
  final List<TVACCableLossRecord> history;
  final bool isPmZeroed;
  final bool ok;
  final String message;

  TVACCableLossResponse({
    this.latestRecord,
    required this.history,
    required this.isPmZeroed,
    required this.ok,
    required this.message,
  });

  factory TVACCableLossResponse.fromJson(Map<String, dynamic> json) {
    return TVACCableLossResponse(
      latestRecord: json['latestRecord'] != null
          ? TVACCableLossRecord.fromJson(json['latestRecord'])
          : null,
      history:
          (json['history'] as List?)
              ?.map((e) => TVACCableLossRecord.fromJson(e))
              .toList() ??
          [],
      isPmZeroed: json['isPmZeroed'] ?? false,
      ok: json['ok'] ?? false,
      message: json['message'] ?? '',
    );
  }
}

class ReportMetadata {
  final String phase;
  final String config;
  final String testType;
  final String testCategory;
  final String date;
  final String time;
  final String remarks;
  final bool vsaUsed;
  final bool ppmUsed;
  final bool success;

  ReportMetadata({
    required this.phase,
    required this.config,
    required this.testType,
    required this.testCategory,
    required this.date,
    required this.time,
    required this.remarks,
    required this.vsaUsed,
    required this.ppmUsed,
    required this.success,
  });

  factory ReportMetadata.fromJson(Map<String, dynamic> json) {
    return ReportMetadata(
      phase: json['phase'] ?? '',
      config: json['config'] ?? '',
      testType: json['testType'] ?? '',
      testCategory: json['testCategory'] ?? '',
      date: json['date'] ?? '',
      time: json['time'] ?? '',
      remarks: json['remarks'] ?? '',
      vsaUsed: json['vsaUsed'] ?? false,
      ppmUsed: json['ppmUsed'] ?? false,
      success: json['success'] ?? true,
    );
  }
}

class ReportsResponse {
  final bool ok;
  final String message;
  final List<ReportMetadata> reports;
  final List<String> allVsaParams;
  final List<String> selectedVsaParams;
  final List<String> allPpmParams;
  final List<String> selectedPpmParams;

  ReportsResponse({
    required this.ok,
    required this.message,
    required this.reports,
    required this.allVsaParams,
    required this.selectedVsaParams,
    required this.allPpmParams,
    required this.selectedPpmParams,
  });

  factory ReportsResponse.fromJson(Map<String, dynamic> json) {
    return ReportsResponse(
      ok: json['ok'] ?? false,
      message: json['message'] ?? '',
      reports:
          (json['reports'] as List?)
              ?.map((e) => ReportMetadata.fromJson(e))
              .toList() ??
          [],
      allVsaParams: (json['allVsaParams'] as List?)?.cast<String>() ?? [],
      selectedVsaParams:
          (json['selectedVsaParams'] as List?)?.cast<String>() ?? [],
      allPpmParams: (json['allPpmParams'] as List?)?.cast<String>() ?? [],
      selectedPpmParams:
          (json['selectedPpmParams'] as List?)?.cast<String>() ?? [],
    );
  }
}

class ReportDataCell {
  final String value;
  final bool error;
  final bool success;
  final bool warning;

  ReportDataCell({
    required this.value,
    required this.error,
    required this.success,
    required this.warning,
  });

  factory ReportDataCell.fromJson(Map<String, dynamic> json) {
    return ReportDataCell(
      value: json['Value'] ?? '',
      error: json['Error'] ?? false,
      success: json['Success'] ?? false,
      warning: json['Warning'] ?? false,
    );
  }
}

class TestReportTable {
  final List<String> header;
  final List<List<ReportDataCell>> data;

  TestReportTable({
    required this.header,
    required this.data,
  });

  factory TestReportTable.fromJson(Map<String, dynamic> json) {
    var rawData = json['Data'] as List? ?? [];
    List<List<ReportDataCell>> parsedData = [];
    for (var row in rawData) {
      if (row is List) {
        parsedData.add(row.map((e) => ReportDataCell.fromJson(e)).toList());
      }
    }
    return TestReportTable(
      header: (json['Header'] as List?)?.cast<String>() ?? [],
      data: parsedData,
    );
  }
}

class TestReport {
  final String spacecraft;
  final String testType;
  final String testCategory;
  final String config;
  final String date;
  final String time;
  final String testPhase;
  final Map<String, TestReportTable> results;
  final List<String> order;
  final String remarks;

  TestReport({
    required this.spacecraft,
    required this.testType,
    required this.testCategory,
    required this.config,
    required this.date,
    required this.time,
    required this.testPhase,
    required this.results,
    required this.order,
    required this.remarks,
  });

  factory TestReport.fromJson(Map<String, dynamic> json) {
    var header = json['Header'] ?? {};
    var rawResults = json['Results'] as Map<String, dynamic>? ?? {};
    Map<String, TestReportTable> parsedResults = {};
    rawResults.forEach((key, value) {
      parsedResults[key] = TestReportTable.fromJson(value);
    });

    return TestReport(
      spacecraft: header['Spacecraft'] ?? '',
      testType: header['TestType'] ?? '',
      testCategory: header['TestCategory'] ?? '',
      config: header['Config'] ?? '',
      date: header['Date'] ?? '',
      time: header['Time'] ?? '',
      testPhase: header['TestPhase'] ?? '',
      results: parsedResults,
      order: (json['Order'] as List?)?.cast<String>() ?? [],
      remarks: json['Remarks'] ?? '',
    );
  }
}

class ReportsDataResponse {
  final bool ok;
  final String message;
  final List<TestReport> reports;

  ReportsDataResponse({
    required this.ok,
    required this.message,
    required this.reports,
  });

  factory ReportsDataResponse.fromJson(Map<String, dynamic> json) {
    var rawReports = json['reports'] as List? ?? [];
    return ReportsDataResponse(
      ok: json['ok'] ?? false,
      message: json['message'] ?? '',
      reports: rawReports.map((e) => TestReport.fromJson(e)).toList(),
    );
  }
}


class MeasurementStatus {
  final String message;
  final bool error;
  final bool completed;
  final bool success;

  MeasurementStatus({
    required this.message,
    required this.error,
    this.completed = false,
    this.success = false,
  });

  factory MeasurementStatus.fromJson(Map<String, dynamic> json) {
    return MeasurementStatus(
      message: json['message'] ?? '',
      error: json['error'] ?? false,
      completed: json['completed'] ?? false,
      success: json['success'] ?? false,
    );
  }
}

class RTStatus {
  final String message;
  final bool completed;
  final bool success;
  final bool error;

  RTStatus({
    required this.message,
    required this.completed,
    required this.success,
    required this.error,
  });

  factory RTStatus.fromJson(Map<String, dynamic> json) {
    return RTStatus(
      message: json['message'] ?? '',
      completed: json['completed'] ?? false,
      success: json['success'] ?? false,
      error: json['error'] ?? false,
    );
  }
}

class GTxSpectrum {
  final double span;
  final double rbw;
  final double vbw;

  GTxSpectrum({required this.span, required this.rbw, required this.vbw});

  Map<String, dynamic> toJson() => {'Span': span, 'RBW': rbw, 'VBW': vbw};
}

class GTxTneRequest {
  final String deviceProfile;
  final String component;
  final double intermediateFrequency;
  final double cableLoss;
  final String modulationScheme;
  final double subCarrierFrequency;
  final double modIndex;
  final double frequencyDeviation;
  final GTxSpectrum frequencySpectrum;
  final GTxSpectrum powerSpectrum;
  final GTxSpectrum inBandSpectrum;
  final GTxSpectrum outBandSpectrum;

  GTxTneRequest({
    required this.deviceProfile,
    required this.component,
    required this.intermediateFrequency,
    required this.cableLoss,
    required this.modulationScheme,
    required this.subCarrierFrequency,
    required this.modIndex,
    required this.frequencyDeviation,
    required this.frequencySpectrum,
    required this.powerSpectrum,
    required this.inBandSpectrum,
    required this.outBandSpectrum,
  });

  Map<String, dynamic> toJson() => {
    'DeviceProfile': deviceProfile,
    'Component': component,
    'IntermediateFrequency': intermediateFrequency,
    'CableLoss': cableLoss,
    'ModulationScheme': modulationScheme,
    'SubCarrierFrequency': subCarrierFrequency,
    'ModIndex': modIndex,
    'FrequencyDeviation': frequencyDeviation,
    'FrequencySpectrum': frequencySpectrum.toJson(),
    'PowerSpectrum': powerSpectrum.toJson(),
    'InBandSpectrum': inBandSpectrum.toJson(),
    'OutBandSpectrum': outBandSpectrum.toJson(),
  };
}

class GTxResult {
  final double powerSpec;
  final double powerMeasured;
  final double powerDeviation;
  final bool powerMeasurementCompleted;
  final double freqSpecMHz;
  final double freqMeasuredMHz;
  final double freqDeviationkHz;
  final bool freqMeasurementCompleted;
  final List<double> inBandSpuriousFreqOffsetskHz;
  final List<double> inBandPowerOffsets;
  final bool inBandSpuriousMeasurementCompleted;
  final List<double> outBandSpuriousFreqOffsetskHz;
  final List<double> outBandPowerOffsets;
  final bool outBandSpuriousMeasurementCompleted;
  final List<double> harmonicsFreqMHz;
  final List<double> harmonicsMeasureddBm;
  final List<bool> harmonicsPresent;
  final List<double> harmonicsNoiseFloor;
  final bool harmonicsMeasurementCompleted;
  final bool modIndexApplicable;
  final double modIndexSet;
  final double modIndexMeasured;
  final double modIndexDeviation;
  final bool modIndexMeasurementCompleted;
  final bool frequencyDeviationApplicable;
  final double frequencyDeviationSet;
  final double frequencyDeviationMeasured;
  final double frequencyDeviationDeviation;
  final bool frequencyDeviationMeasurementCompleted;
  final double phaseNoiseAt1Khz;
  final double phaseNoiseAt10Khz;
  final double phaseNoiseAt100Khz;
  final double phaseNoiseAt1Mhz;
  final bool phaseNoiseMeasurementCompleted;

  GTxResult({
    required this.powerSpec,
    required this.powerMeasured,
    required this.powerDeviation,
    required this.powerMeasurementCompleted,
    required this.freqSpecMHz,
    required this.freqMeasuredMHz,
    required this.freqDeviationkHz,
    required this.freqMeasurementCompleted,
    required this.inBandSpuriousFreqOffsetskHz,
    required this.inBandPowerOffsets,
    required this.inBandSpuriousMeasurementCompleted,
    required this.outBandSpuriousFreqOffsetskHz,
    required this.outBandPowerOffsets,
    required this.outBandSpuriousMeasurementCompleted,
    required this.harmonicsFreqMHz,
    required this.harmonicsMeasureddBm,
    required this.harmonicsPresent,
    required this.harmonicsNoiseFloor,
    required this.harmonicsMeasurementCompleted,
    required this.modIndexApplicable,
    required this.modIndexSet,
    required this.modIndexMeasured,
    required this.modIndexDeviation,
    required this.modIndexMeasurementCompleted,
    required this.frequencyDeviationApplicable,
    required this.frequencyDeviationSet,
    required this.frequencyDeviationMeasured,
    required this.frequencyDeviationDeviation,
    required this.frequencyDeviationMeasurementCompleted,
    required this.phaseNoiseAt1Khz,
    required this.phaseNoiseAt10Khz,
    required this.phaseNoiseAt100Khz,
    required this.phaseNoiseAt1Mhz,
    required this.phaseNoiseMeasurementCompleted,
  });

  factory GTxResult.fromJson(Map<String, dynamic> json) {
    return GTxResult(
      powerSpec: (json['PowerSpec'] as num?)?.toDouble() ?? 0.0,
      powerMeasured: (json['PowerMeasured'] as num?)?.toDouble() ?? 0.0,
      powerDeviation: (json['PowerDeviation'] as num?)?.toDouble() ?? 0.0,
      powerMeasurementCompleted: json['PowerMeasurementCompleted'] ?? false,
      freqSpecMHz: (json['FreqSpecMHz'] as num?)?.toDouble() ?? 0.0,
      freqMeasuredMHz: (json['FreqMeasuredMHz'] as num?)?.toDouble() ?? 0.0,
      freqDeviationkHz: (json['FreqDeviationkHz'] as num?)?.toDouble() ?? 0.0,
      freqMeasurementCompleted: json['FreqMeasurementCompleted'] ?? false,
      inBandSpuriousFreqOffsetskHz:
          (json['InBandSpuriousFreqOffsetskHz'] as List?)
              ?.map((e) => (e as num).toDouble())
              .toList() ??
          [],
      inBandPowerOffsets:
          (json['InBandPowerOffsets'] as List?)
              ?.map((e) => (e as num).toDouble())
              .toList() ??
          [],
      inBandSpuriousMeasurementCompleted:
          json['InBandSpuriousMeasurementCompleted'] ?? false,
      outBandSpuriousFreqOffsetskHz:
          (json['OutBandSpuriousFreqOffsetskHz'] as List?)
              ?.map((e) => (e as num).toDouble())
              .toList() ??
          [],
      outBandPowerOffsets:
          (json['OutBandPowerOffsets'] as List?)
              ?.map((e) => (e as num).toDouble())
              .toList() ??
          [],
      outBandSpuriousMeasurementCompleted:
          json['OutBandSpuriousMeasurementCompleted'] ?? false,
      harmonicsFreqMHz:
          (json['HarmonicsFreqMHz'] as List?)
              ?.map((e) => (e as num).toDouble())
              .toList() ??
          [],
      harmonicsMeasureddBm:
          (json['HarmonicsMeasureddBm'] as List?)
              ?.map((e) => (e as num).toDouble())
              .toList() ??
          [],
      harmonicsPresent: (json['HarmonicsPresent'] as List?)?.cast<bool>() ?? [],
      harmonicsNoiseFloor:
          (json['HarmonicsNoiseFloor'] as List?)
              ?.map((e) => (e as num).toDouble())
              .toList() ??
          [],
      harmonicsMeasurementCompleted:
          json['HarmonicsMeasurementCompleted'] ?? false,
      modIndexApplicable: json['ModIndexApplicable'] ?? false,
      modIndexSet: (json['ModIndexSet'] as num?)?.toDouble() ?? 0.0,
      modIndexMeasured: (json['ModIndexMeasured'] as num?)?.toDouble() ?? 0.0,
      modIndexDeviation: (json['ModIndexDeviation'] as num?)?.toDouble() ?? 0.0,
      modIndexMeasurementCompleted:
          json['ModIndexMeasurementCompleted'] ?? false,
      frequencyDeviationApplicable:
          json['FrequencyDeviationApplicable'] ?? false,
      frequencyDeviationSet:
          (json['FrequencyDeviationSet'] as num?)?.toDouble() ?? 0.0,
      frequencyDeviationMeasured:
          (json['FrequencyDeviationMeasured'] as num?)?.toDouble() ?? 0.0,
      frequencyDeviationDeviation:
          (json['FrequencyDeviationDeviation'] as num?)?.toDouble() ?? 0.0,
      frequencyDeviationMeasurementCompleted:
          json['FrequencyDeviationMeasurementCompleted'] ?? false,
      phaseNoiseAt1Khz: (json['PhaseNoiseAt1Khz'] as num?)?.toDouble() ?? 0.0,
      phaseNoiseAt10Khz: (json['PhaseNoiseAt10Khz'] as num?)?.toDouble() ?? 0.0,
      phaseNoiseAt100Khz:
          (json['PhaseNoiseAt100Khz'] as num?)?.toDouble() ?? 0.0,
      phaseNoiseAt1Mhz: (json['PhaseNoiseAt1Mhz'] as num?)?.toDouble() ?? 0.0,
      phaseNoiseMeasurementCompleted:
          json['PhaseNoiseMeasurementCompleted'] ?? false,
    );
  }
}

class UCDCCableLoss {
  final double inputCableLoss;
  final double loCableLoss;
  final List<double> outputCableLoss;

  UCDCCableLoss({
    required this.inputCableLoss,
    required this.loCableLoss,
    required this.outputCableLoss,
  });

  Map<String, dynamic> toJson() => {
    'InputCableLoss': inputCableLoss,
    'LOCableLoss': loCableLoss,
    'OutputCableLoss': outputCableLoss,
  };

  factory UCDCCableLoss.fromJson(Map<String, dynamic> json) => UCDCCableLoss(
    inputCableLoss: (json['InputCableLoss'] as num?)?.toDouble() ??
        (json['inputCableLoss'] as num?)?.toDouble() ??
        0.0,
    loCableLoss: (json['LOCableLoss'] as num?)?.toDouble() ??
        (json['loCableLoss'] as num?)?.toDouble() ??
        0.0,
    outputCableLoss: (json['OutputCableLoss'] as List<dynamic>?)
            ?.map((e) => (e as num).toDouble())
            .toList() ??
        (json['outputCableLoss'] as List<dynamic>?)
            ?.map((e) => (e as num).toDouble())
            .toList() ??
        [0.0, 0.0, 0.0],
  );
}

class UCDCRequest {
  final String converterName;
  final String deviceProfile;
  final String externalSGName;
  final double inputCableLoss;
  final double inputPower;
  final double loCableLoss;
  final List<double> outputCableLoss;
  final List<UCDCCableLoss>? cableLosses;
  final GTxSpectrum powerSpectrum;
  final GTxSpectrum frequencySpectrum;
  final GTxSpectrum inBandSpectrum;
  final GTxSpectrum outBandSpectrum;
  final double stepSize;
  final List<String> testsSelected;

  UCDCRequest({
    required this.converterName,
    required this.deviceProfile,
    required this.externalSGName,
    required this.inputCableLoss,
    required this.inputPower,
    required this.loCableLoss,
    required this.outputCableLoss,
    this.cableLosses,
    required this.powerSpectrum,
    required this.frequencySpectrum,
    required this.inBandSpectrum,
    required this.outBandSpectrum,
    required this.stepSize,
    required this.testsSelected,
  });

  Map<String, dynamic> toJson() => {
    'ConverterName': converterName,
    'DeviceProfile': deviceProfile,
    'ExternalSGName': externalSGName,
    'InputCableLoss': inputCableLoss,
    'InputPower': inputPower,
    'LOCableLoss': loCableLoss,
    'OutputCableLoss': outputCableLoss,
    if (cableLosses != null)
      'CableLosses': cableLosses!.map((e) => e.toJson()).toList(),
    'PowerSpectrum': powerSpectrum.toJson(),
    'FrequencySpectrum': frequencySpectrum.toJson(),
    'InBandSpectrum': inBandSpectrum.toJson(),
    'OutBandSpectrum': outBandSpectrum.toJson(),
    'StepSize': stepSize,
    'TestsSelected': testsSelected,
  };
}

class ConvertorResults {
  final String testName;
  final String testCode;
  final bool gainResults;
  final bool frequencyResults;
  final bool harmonicsResults;
  final bool spuriousResults;
  final bool powerOrLeakageResults;
  final bool phaseNoiseResults;
  final bool powerMatchingResults;
  final GainResults? gainResultValue;
  final FrequencyResults? frequencyResultValue;
  final HarmonicResults? harmonicResultValue;
  final SpuriousResults? spuriousResultValue;
  final PowerOrLeakageResults? powerOrLeakageResultValue;
  final PhaseNoiseResults? phaseNoiseResultValue;
  final PowerMatchingResults? powerMatchingResultValue;
  final double? inputFrequency;
  final double? outputFrequency;
  final double? loFrequency;
  final int? stageFactor;
  final String? frequencyMap;

  ConvertorResults({
    required this.testName,
    required this.testCode,
    required this.gainResults,
    required this.frequencyResults,
    required this.harmonicsResults,
    required this.spuriousResults,
    required this.powerOrLeakageResults,
    required this.phaseNoiseResults,
    required this.powerMatchingResults,
    this.gainResultValue,
    this.frequencyResultValue,
    this.harmonicResultValue,
    this.spuriousResultValue,
    this.powerOrLeakageResultValue,
    this.phaseNoiseResultValue,
    this.powerMatchingResultValue,
    this.inputFrequency,
    this.outputFrequency,
    this.loFrequency,
    this.stageFactor,
    this.frequencyMap,
  });

  factory ConvertorResults.fromJson(Map<dynamic, dynamic> json) {
    return ConvertorResults(
      testName: json['TestName']?.toString() ?? '',
      testCode: json['TestCode']?.toString() ?? '',
      gainResults: json['GainResults'] == true,
      frequencyResults: json['FrequencyResults'] == true,
      harmonicsResults: json['HarmonicsResults'] == true,
      spuriousResults: json['SpuriousResults'] == true,
      powerOrLeakageResults: json['PowerOrLeakageResults'] == true,
      phaseNoiseResults: json['PhaseNoiseResults'] == true,
      powerMatchingResults: json['PowerMatchingResults'] == true,
      gainResultValue: json['GainResultValue'] != null
          ? GainResults.fromJson(json['GainResultValue'])
          : null,
      frequencyResultValue: json['FrequencyResultValue'] != null
          ? FrequencyResults.fromJson(json['FrequencyResultValue'])
          : null,
      harmonicResultValue: json['HarmonicResultValue'] != null
          ? HarmonicResults.fromJson(json['HarmonicResultValue'])
          : null,
      spuriousResultValue: json['SpuriousResultValue'] != null
          ? SpuriousResults.fromJson(json['SpuriousResultValue'])
          : null,
      powerOrLeakageResultValue: json['PowerOrLeakageResultValue'] != null
          ? PowerOrLeakageResults.fromJson(json['PowerOrLeakageResultValue'])
          : null,
      phaseNoiseResultValue: json['PhaseNoiseResultValue'] != null
          ? PhaseNoiseResults.fromJson(json['PhaseNoiseResultValue'])
          : null,
      powerMatchingResultValue: json['PowerMatchingResultValue'] != null
          ? PowerMatchingResults.fromJson(json['PowerMatchingResultValue'])
          : null,
      inputFrequency: (json['InputFrequency'] as num?)?.toDouble(),
      outputFrequency: (json['OutputFrequency'] as num?)?.toDouble(),
      loFrequency: (json['LOFrequency'] as num?)?.toDouble(),
      stageFactor: (json['StageFactor'] as num?)?.toInt(),
      frequencyMap: json['FrequencyMap']?.toString(),
    );
  }
}

class UCDCResultRequest {
  final String name;
  final List<String> dates;
  final List<String> times;
  final double? inputFrequency;
  final double? outputFrequency;

  UCDCResultRequest({
    required this.name,
    required this.dates,
    required this.times,
    this.inputFrequency,
    this.outputFrequency,
  });

  Map<String, dynamic> toJson() {
    return {
      'Name': name,
      'Dates': dates,
      'Times': times,
      if (inputFrequency != null) 'InputFrequency': inputFrequency,
      if (outputFrequency != null) 'OutputFrequency': outputFrequency,
    };
  }
}

class UCDCResultEntry {
  final int id;
  final String name;
  final String testType;
  final String date;
  final String time;
  final ConvertorResults results;

  UCDCResultEntry({
    required this.id,
    required this.name,
    required this.testType,
    required this.date,
    required this.time,
    required this.results,
  });

  factory UCDCResultEntry.fromJson(Map<String, dynamic> json) {
    return UCDCResultEntry(
      id: json['id'] ?? 0,
      name: json['name'] ?? '',
      testType: json['testType'] ?? '',
      date: json['date'] ?? '',
      time: json['time'] ?? '',
      results: ConvertorResults.fromJson(json['results'] ?? {}),
    );
  }
}

class UCDCHistoryResponse {
  final bool ok;
  final List<UCDCResultEntry> history;

  UCDCHistoryResponse({required this.ok, required this.history});

  factory UCDCHistoryResponse.fromJson(Map<String, dynamic> json) {
    return UCDCHistoryResponse(
      ok: json['ok'] ?? false,
      history:
          (json['history'] as List?)
              ?.map((e) => UCDCResultEntry.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
    );
  }
}

class GainResults {
  final List<double> setPower;
  final List<double> outputPower;
  final List<double> gain;
  final double averageGain;

  GainResults({
    required this.setPower,
    required this.outputPower,
    required this.gain,
    required this.averageGain,
  });

  factory GainResults.fromJson(Map<String, dynamic> json) {
    return GainResults(
      setPower:
          (json['SetPower'] as List?)
              ?.map((e) => (e as num).toDouble())
              .toList() ??
          [],
      outputPower:
          (json['OutputPower'] as List?)
              ?.map((e) => (e as num).toDouble())
              .toList() ??
          [],
      gain:
          (json['Gain'] as List?)?.map((e) => (e as num).toDouble()).toList() ??
          [],
      averageGain: (json['AverageGain'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class FrequencyResults {
  final double expectedFrequency;
  final double measuredFrequency;
  final double deviation;

  FrequencyResults({
    required this.expectedFrequency,
    required this.measuredFrequency,
    required this.deviation,
  });

  factory FrequencyResults.fromJson(Map<String, dynamic> json) {
    return FrequencyResults(
      expectedFrequency: (json['ExpectedFrequency'] as num?)?.toDouble() ?? 0.0,
      measuredFrequency: (json['MeasuredFrequency'] as num?)?.toDouble() ?? 0.0,
      deviation: (json['Deviation'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class HarmonicResults {
  final List<int> harmonicNo;
  final List<String> harmonicFrequency;
  final List<String> carrierLevel;
  final List<double> noiseFloor;

  HarmonicResults({
    required this.harmonicNo,
    required this.harmonicFrequency,
    required this.carrierLevel,
    required this.noiseFloor,
  });

  factory HarmonicResults.fromJson(Map<String, dynamic> json) {
    return HarmonicResults(
      harmonicNo:
          (json['HarmonicNo'] as List?)
              ?.map((e) => (e as num).toInt())
              .toList() ??
          [],
      harmonicFrequency: List<String>.from(json['HarmonicFrequency'] ?? []),
      carrierLevel: List<String>.from(json['CarrierLevel'] ?? []),
      noiseFloor:
          (json['NoiseFloor'] as List?)
              ?.map((e) => (e as num).toDouble())
              .toList() ??
          [],
    );
  }
}

class SpuriousResults {
  final List<String> frequency;
  final List<String> measuredPowerdBm;
  final List<String> spuriousLeveldBC;

  SpuriousResults({
    required this.frequency,
    required this.measuredPowerdBm,
    required this.spuriousLeveldBC,
  });

  factory SpuriousResults.fromJson(Map<String, dynamic> json) {
    return SpuriousResults(
      frequency: List<String>.from(json['Frequency'] ?? []),
      measuredPowerdBm: List<String>.from(json['MeasuredPowerdBm'] ?? []),
      spuriousLeveldBC: List<String>.from(json['SpuriousLeveldBC'] ?? []),
    );
  }
}

class PowerOrLeakageResults {
  final double frequency;
  final double power;

  PowerOrLeakageResults({required this.frequency, required this.power});

  factory PowerOrLeakageResults.fromJson(Map<String, dynamic> json) {
    return PowerOrLeakageResults(
      frequency: (json['Frequency'] as num?)?.toDouble() ?? 0.0,
      power: (json['Power'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class PhaseNoiseResults {
  final List<double> frequency;
  final List<double> phaseNoise;

  PhaseNoiseResults({required this.frequency, required this.phaseNoise});

  factory PhaseNoiseResults.fromJson(Map<String, dynamic> json) {
    return PhaseNoiseResults(
      frequency:
          (json['Frequency'] as List?)
              ?.map((e) => (e as num).toDouble())
              .toList() ??
          [],
      phaseNoise:
          (json['PhaseNoise'] as List?)
              ?.map((e) => (e as num).toDouble())
              .toList() ??
          [],
    );
  }
}

class PowerMatchingResults {
  final double internalLOPowerMeasured;
  final double externalLOPowerMeasured;
  final double externalSGPowerSet;

  PowerMatchingResults({
    required this.internalLOPowerMeasured,
    required this.externalLOPowerMeasured,
    required this.externalSGPowerSet,
  });

  factory PowerMatchingResults.fromJson(Map<String, dynamic> json) {
    return PowerMatchingResults(
      internalLOPowerMeasured:
          (json['InternalLOPowerMeasured'] as num?)?.toDouble() ?? 0.0,
      externalLOPowerMeasured:
          (json['ExternalLOPowerMeasured'] as num?)?.toDouble() ?? 0.0,
      externalSGPowerSet:
          (json['ExternalSGPowerSet'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class DatabaseMetadata {
  final List<String> testPhases;
  final bool ok;
  final String message;

  DatabaseMetadata({
    required this.testPhases,
    required this.ok,
    required this.message,
  });

  factory DatabaseMetadata.fromJson(Map<String, dynamic> json) {
    return DatabaseMetadata(
      testPhases: List<String>.from(json['TestPhases'] ?? []),
      ok: json['OK'] ?? false,
      message: json['Message'] ?? '',
    );
  }
}

class ConfigsForLossResponse {
  final List<String> configs;
  final bool ok;
  final String message;

  ConfigsForLossResponse({
    required this.configs,
    required this.ok,
    required this.message,
  });

  factory ConfigsForLossResponse.fromJson(Map<String, dynamic> json) {
    return ConfigsForLossResponse(
      configs: List<String>.from(json['Configs'] ?? []),
      ok: json['OK'] ?? false,
      message: json['Message'] ?? '',
    );
  }
}

class LossProfileResponse {
  final String profile;
  final bool ok;
  final String message;

  LossProfileResponse({
    required this.profile,
    required this.ok,
    required this.message,
  });

  factory LossProfileResponse.fromJson(Map<String, dynamic> json) {
    return LossProfileResponse(
      profile: json['Profile'] ?? '',
      ok: json['OK'] ?? false,
      message: json['Message'] ?? '',
    );
  }
}

class TestResult {
  final String testName;
  final String testCategory;
  final String configuration;
  final List<String> name;
  final List<SummaryTable> result;

  TestResult({
    required this.testName,
    required this.testCategory,
    required this.configuration,
    required this.name,
    required this.result,
  });

  factory TestResult.fromJson(Map<String, dynamic> json) {
    var nameData = json['Name'] ?? json['name'];
    var resultData = json['Result'] ?? json['result'];

    return TestResult(
      testName: (json['TestName'] ?? json['testName'])?.toString() ?? '',
      testCategory:
          (json['TestCategory'] ?? json['testCategory'])?.toString() ?? '',
      configuration:
          (json['Configuration'] ?? json['configuration'])?.toString() ?? '',
      name: nameData != null ? List<String>.from(nameData) : <String>[],
      result: (resultData != null && resultData is List)
          ? resultData
                .map((e) => SummaryTable.fromJson(e as Map<String, dynamic>))
                .toList()
          : <SummaryTable>[],
    );
  }
}

class SingleTestProgress {
  final String testName;
  final String testCategory;
  final String configuration;
  final String currentStep;
  final String errorMessage;
  final String dbValidationStatus;
  final List<String> instruments;
  final List<String> instrumentStatus;
  final List<String> preTestTMMnemonics;
  final List<String> preTestTMValues;
  final List<String> measurementSteps;
  final List<String> measurementValues;
  final List<String> measurementStatus;
  final List<String> postTestTMMnemonics;
  final List<String> postTestTMValues;

  SingleTestProgress({
    required this.testName,
    required this.testCategory,
    required this.configuration,
    required this.currentStep,
    required this.errorMessage,
    required this.dbValidationStatus,
    required this.instruments,
    required this.instrumentStatus,
    required this.preTestTMMnemonics,
    required this.preTestTMValues,
    required this.measurementSteps,
    required this.measurementValues,
    required this.measurementStatus,
    required this.postTestTMMnemonics,
    required this.postTestTMValues,
  });

  factory SingleTestProgress.fromJson(Map<String, dynamic> json) {
    return SingleTestProgress(
      testName: (json['TestName'] ?? json['testName'])?.toString() ?? '',
      testCategory:
          (json['TestCategory'] ?? json['testCategory'])?.toString() ?? '',
      configuration:
          (json['Configuration'] ?? json['configuration'])?.toString() ?? '',
      currentStep:
          (json['CurrentStep'] ?? json['currentStep'])?.toString() ?? '',
      errorMessage:
          (json['ErrorMessage'] ?? json['errorMessage'])?.toString() ?? '',
      dbValidationStatus:
          (json['DBValidationStatus'] ?? json['dbValidationStatus'])
              ?.toString() ??
          '',
      instruments: List<String>.from(
        json['Instruments'] ?? json['instruments'] ?? [],
      ),
      instrumentStatus: List<String>.from(
        json['InstrumentStatus'] ?? json['instrumentStatus'] ?? [],
      ),
      preTestTMMnemonics: List<String>.from(
        json['PreTestTMMnemonics'] ?? json['preTestTMMnemonics'] ?? [],
      ),
      preTestTMValues: List<String>.from(
        json['PreTestTMValues'] ?? json['preTestTMValues'] ?? [],
      ),
      measurementSteps: List<String>.from(
        json['MeasurementSteps'] ?? json['measurementSteps'] ?? [],
      ),
      measurementValues: List<String>.from(
        json['MeasurementValues'] ?? json['measurementValues'] ?? [],
      ),
      measurementStatus: List<String>.from(
        json['MeasurementStatus'] ?? json['measurementStatus'] ?? [],
      ),
      postTestTMMnemonics: List<String>.from(
        json['PostTestTMMnemonics'] ?? json['postTestTMMnemonics'] ?? [],
      ),
      postTestTMValues: List<String>.from(
        json['PostTestTMValues'] ?? json['postTestTMValues'] ?? [],
      ),
    );
  }
}

class UserInteraction {
  final bool userConfirmation;
  final bool userInput;
  final String prompt;
  final int timeoutSecs;
  final String defaultValue;

  UserInteraction({
    required this.userConfirmation,
    required this.userInput,
    required this.prompt,
    required this.timeoutSecs,
    required this.defaultValue,
  });

  factory UserInteraction.fromJson(Map<String, dynamic> json) {
    return UserInteraction(
      userConfirmation:
          (json['UserConfirmation'] ?? json['userConfirmation']) == true,
      userInput: (json['UserInput'] ?? json['userInput']) == true,
      prompt: (json['Prompt'] ?? json['prompt'])?.toString() ?? '',
      timeoutSecs: (json['TimeoutSecs'] ?? json['timeoutSecs']) ?? 0,
      defaultValue:
          (json['DefaultValue'] ?? json['defaultValue'])?.toString() ?? '',
    );
  }
}

class TestProgressResponse {
  final List<TestStatus> testStatus;
  final SingleTestProgress progress;
  final List<TestResult> summary;
  final UserInteraction ui;
  final bool ok;
  final String message;

  TestProgressResponse({
    required this.testStatus,
    required this.progress,
    required this.summary,
    required this.ui,
    required this.ok,
    required this.message,
  });

  factory TestProgressResponse.fromJson(Map<String, dynamic> json) {
    return TestProgressResponse(
      testStatus:
          ((json['TestStatus'] ?? json['testStatus']) as List?)
              ?.map((e) => TestStatus.fromJson(Map<String, dynamic>.from(e as Map)))
              .toList() ??
          [],
      progress: SingleTestProgress.fromJson(
        Map<String, dynamic>.from(
          (json['Progress'] ?? json['progress']) as Map? ?? const {},
        ),
      ),
      summary:
          ((json['Summary'] ?? json['summary']) as List?)
              ?.map((e) => TestResult.fromJson(Map<String, dynamic>.from(e as Map)))
              .toList() ??
          [],
      ui: UserInteraction.fromJson(
        Map<String, dynamic>.from(
          (json['UI'] ?? json['ui']) as Map? ?? const {},
        ),
      ),
      ok: (json['OK'] ?? json['ok']) == true,
      message: (json['Message'] ?? json['message'])?.toString() ?? '',
    );
  }
}

class TestDescription {
  final String testName;
  final String testCategory;
  final String? configuration;
  final String? remark;
  final List<String> extraParameters;

  TestDescription({
    required this.testName,
    required this.testCategory,
    this.configuration,
    this.remark,
    this.extraParameters = const [],
  });

  factory TestDescription.fromJson(Map<String, dynamic> json) {
    return TestDescription(
      testName: json['TestName'] ?? '',
      testCategory: json['TestCategory'] ?? '',
      configuration: json['Configuration'],
      remark: json['Remark'],
      extraParameters: List<String>.from(json['ExtraParameters'] ?? []),
    );
  }

  Map<String, dynamic> toJson() => {
    'TestName': testName,
    'TestCategory': testCategory,
    'Configuration': configuration,
    'Remark': remark,
    'ExtraParameters': extraParameters,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TestDescription &&
          runtimeType == other.runtimeType &&
          testName == other.testName &&
          testCategory == other.testCategory &&
          configuration == other.configuration &&
          remark == other.remark &&
          listEquals(extraParameters, other.extraParameters);

  @override
  int get hashCode =>
      testName.hashCode ^
      testCategory.hashCode ^
      configuration.hashCode ^
      remark.hashCode ^
      extraParameters.hashCode;
}

class StabilityDataUpdate {
  final String description;
  final double value;
  final DateTime timestamp;

  StabilityDataUpdate({
    required this.description,
    required this.value,
    required this.timestamp,
  });

  factory StabilityDataUpdate.fromJson(Map<String, dynamic> json) {
    return StabilityDataUpdate(
      description: json['Description'] ?? '',
      value: (json['Value'] as num?)?.toDouble() ?? 0.0,
      timestamp: json['Timestamp'] != null
          ? DateTime.parse(json['Timestamp'])
          : DateTime.now(),
    );
  }
}

class StabilityResponse {
  final List<StabilityDataUpdate> updates;
  final bool ok;
  final String message;

  StabilityResponse({
    required this.updates,
    required this.ok,
    required this.message,
  });

  factory StabilityResponse.fromJson(Map<String, dynamic> json) {
    return StabilityResponse(
      updates:
          (json['Updates'] as List?)
              ?.map(
                (e) => StabilityDataUpdate.fromJson(e as Map<String, dynamic>),
              )
              .toList() ??
          [],
      ok: json['OK'] ?? false,
      message: json['Message'] ?? '',
    );
  }
}

class StabilityParameterSelection {
  final String description;
  final String instrumentType;
  final String instrument;
  final String parameter;
  final String details;
  final Map<String, dynamic>? extraDetails;

  StabilityParameterSelection({
    required this.description,
    required this.instrumentType,
    required this.instrument,
    required this.parameter,
    required this.details,
    this.extraDetails,
  });

  Map<String, dynamic> toJson() => {
    'description': description,
    'instrumentType': instrumentType,
    'instrument': instrument,
    'parameter': parameter,
    'details': details,
    'extraDetails': extraDetails,
  };

  factory StabilityParameterSelection.fromJson(Map<String, dynamic> json) =>
      StabilityParameterSelection(
        description: json['description'] ?? '',
        instrumentType: json['instrumentType'] ?? '',
        instrument: json['instrument'] ?? '',
        parameter: json['parameter'] ?? '',
        details: json['details'] ?? '',
        extraDetails: json['extraDetails'] != null
            ? Map<String, dynamic>.from(json['extraDetails'])
            : null,
      );
}

class StabilityReportMetadataResponse {
  final List<int> id;
  final List<String> date;
  final List<String> time;
  final List<List<String>> parameters;
  final bool ok;
  final String message;

  StabilityReportMetadataResponse({
    required this.id,
    required this.date,
    required this.time,
    required this.parameters,
    required this.ok,
    required this.message,
  });

  factory StabilityReportMetadataResponse.fromJson(Map<String, dynamic> json) {
    return StabilityReportMetadataResponse(
      id: (json['id'] as List?)?.map((e) => (e as num).toInt()).toList() ?? [],
      date: (json['date'] as List?)?.map((e) => e.toString()).toList() ?? [],
      time: (json['time'] as List?)?.map((e) => e.toString()).toList() ?? [],
      parameters:
          (json['parameters'] as List?)
              ?.map((e) => (e as List).map((val) => val.toString()).toList())
              .toList() ??
          [],
      ok: json['ok'] == true,
      message: json['message']?.toString() ?? '',
    );
  }
}

class StabilityPointsResponse {
  final List<StabilityPointData> points;
  final bool ok;
  final String message;

  StabilityPointsResponse({
    required this.points,
    required this.ok,
    required this.message,
  });

  factory StabilityPointsResponse.fromJson(Map<String, dynamic> json) {
    return StabilityPointsResponse(
      points:
          (json['points'] as List?)
              ?.map((e) => StabilityPointData.fromJson(e))
              .toList() ??
          [],
      ok: json['ok'] ?? false,
      message: json['message'] ?? '',
    );
  }
}

class StabilityPointData {
  final int tsInt;
  final String timeStamp;
  final String description;
  final double value;

  StabilityPointData({
    required this.tsInt,
    required this.timeStamp,
    required this.description,
    required this.value,
  });

  factory StabilityPointData.fromJson(Map<String, dynamic> json) {
    return StabilityPointData(
      tsInt: json['TimeStampInt'] ?? 0,
      timeStamp: json['TimeStamp'] ?? '',
      description: json['Description'] ?? '',
      value: (json['Value'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class AllTests {
  final List<String> categories;
  final Map<String, List<String>> configurations;
  final Map<String, List<TestDescription>> tests;
  final Map<String, String> losses;
  final bool ok;
  final String message;

  AllTests({
    required this.categories,
    required this.configurations,
    required this.tests,
    required this.losses,
    required this.ok,
    required this.message,
  });

  factory AllTests.fromJson(Map<String, dynamic> json) {
    var categories =
        (json['Categories'] as List?)?.map((e) => e.toString()).toList() ?? [];
    var configurations = <String, List<String>>{};
    if (json['Configurations'] != null && json['Configurations'] is Map) {
      (json['Configurations'] as Map).forEach((key, value) {
        if (value is List) {
          configurations[key.toString()] = value
              .map((e) => e.toString())
              .toList();
        }
      });
    }
    var tests = <String, List<TestDescription>>{};
    if (json['Tests'] != null && json['Tests'] is Map) {
      (json['Tests'] as Map).forEach((key, value) {
        if (value is List) {
          tests[key.toString()] = value
              .map((i) => TestDescription.fromJson(i as Map<String, dynamic>))
              .toList();
        }
      });
    }
    var losses = <String, String>{};
    if (json['Losses'] != null && json['Losses'] is Map) {
      (json['Losses'] as Map).forEach((key, value) {
        losses[key.toString()] = value?.toString() ?? '';
      });
    }
    return AllTests(
      categories: categories,
      configurations: configurations,
      tests: tests,
      losses: losses,
      ok: json['OK'] == true,
      message: json['Message']?.toString() ?? '',
    );
  }
}

class ReadSpectrumResponse {
  final double centerFrequency;
  final double span;
  final double rbw;
  final double vbw;
  final double referenceLevel;
  final bool ok;
  final String message;

  ReadSpectrumResponse({
    required this.centerFrequency,
    required this.span,
    required this.rbw,
    required this.vbw,
    required this.referenceLevel,
    required this.ok,
    required this.message,
  });

  factory ReadSpectrumResponse.fromJson(Map<String, dynamic> json) {
    return ReadSpectrumResponse(
      centerFrequency: (json['CenterFrequency'] as num?)?.toDouble() ?? 0.0,
      span: (json['Span'] as num?)?.toDouble() ?? 0.0,
      rbw: (json['RBW'] as num?)?.toDouble() ?? 0.0,
      vbw: (json['VBW'] as num?)?.toDouble() ?? 0.0,
      referenceLevel: (json['ReferenceLevel'] as num?)?.toDouble() ?? 0.0,
      ok: json['OK'] ?? false,
      message: json['Message'] ?? '',
    );
  }
}

class ServerService extends ChangeNotifier {
  WebSocketChannel? _channel;
  WebSocketChannel? _attnChannel;
  WebSocketChannel? _cableLossChannel;
  WebSocketChannel? _tvacCableLossChannel;
  ServerStatus _status = ServerStatus();
  bool _isReconnecting = false;
  String? _bootstrapError;
  bool _isRemoteView = false;

  ServerStatus get status => _status;
  String? get bootstrapError => _bootstrapError;
  bool get isRemoteView => _isRemoteView;
  bool get isCoreConnected => _status.remote.connected;
  bool get isRemoteOperationActive =>
      (_status.isOperationRunning && _status.lockOwner == 'remote') ||
      _status.remote.isActive;
  int get remoteGraceRemainingSec => _status.remote.graceRemainingSec;
  bool get showRemoteToggle =>
      _status.remote.connected ||
      isRemoteOperationActive ||
      _status.remote.graceRemainingSec > 0;

  void setRemoteView(bool value) {
    if (_isRemoteView == value) return;
    _isRemoteView = value;
    notifyListeners();
  }

  @visibleForTesting
  void updateStatusForTest(ServerStatus newStatus) {
    _status = newStatus;
    if (!showRemoteToggle && _isRemoteView) {
      _isRemoteView = false;
    }
    notifyListeners();
  }

  ServerService({bool autoConnect = true}) {
    if (autoConnect) {
      _connect();
    }
  }

  String _getWsUrl() {
    String host;
    if (kDebugMode) {
      host = 'localhost:8080';
    } else {
      host = web.window.location.host;
    }
    final protocol = web.window.location.protocol == 'https:' ? 'wss' : 'ws';
    return '$protocol://$host/serverStatus';
  }

  void _connect() {
    if (_isReconnecting) return;
    final url = _getWsUrl();
    debugPrint('Connecting to WebSocket at: $url');
    try {
      _channel?.sink.close();
      _channel = WebSocketChannel.connect(Uri.parse(url));
      _channel!.stream.listen(
        (data) {
          final Map<String, dynamic> json = jsonDecode(data);
          _status = ServerStatus.fromJson(
            json,
            true,
            bootstrap: _status.bootstrapData,
          );
          if (!showRemoteToggle && _isRemoteView) {
            _isRemoteView = false;
          }
          notifyListeners();
        },
        onError: (error) {
          debugPrint('WebSocket Error: $error');
          _handleDisconnect();
        },
        onDone: () {
          debugPrint('WebSocket Connection Closed');
          _handleDisconnect();
        },
      );
    } catch (e) {
      debugPrint('WebSocket Connection failed: $e');
      _handleDisconnect();
    }
  }

  void _handleDisconnect() {
    _status = _status.copyWith(
      isConnected: false,
      isOperationRunning: false,
      lockOwner: '',
      activeOperation: '',
      remote: const RemoteUIState(),
    );
    if (!showRemoteToggle && _isRemoteView) {
      _isRemoteView = false;
    }
    notifyListeners();
    _reconnect();
  }

  void _reconnect() async {
    if (_isReconnecting) return;
    _isReconnecting = true;
    await Future.delayed(const Duration(seconds: 5));
    _isReconnecting = false;
    _connect();
  }

  void manualReconnect() {
    _channel?.sink.close();
    _connect();
  }

  Future<BootstrapData?> fetchBootstrapData() async {
    _bootstrapError = null;
    final host = kDebugMode ? 'localhost:8080' : web.window.location.host;
    final protocol = web.window.location.protocol == 'https:'
        ? 'https'
        : 'http';
    final url = '$protocol://$host/bootstrapData';

    try {
      final response = await http.get(Uri.parse(url));

      if (response.statusCode == 200) {
        try {
          final data = BootstrapData.fromJson(jsonDecode(response.body));
          _status = _status.copyWith(bootstrapData: data);
          notifyListeners();
          return data;
        } catch (e) {
          _bootstrapError = e.toString();
          debugPrint('Bootstrap Data Parsing Error: $e');
          notifyListeners();
          return null;
        }
      } else {
        _bootstrapError = 'Server returned status code: ${response.statusCode}';
        notifyListeners();
      }
    } catch (e) {
      _bootstrapError = 'Network error: $e';
      debugPrint('Error fetching Bootstrap Data: $e');
      notifyListeners();
    }
    return null;
  }

  Future<LinkStatus?> fetchLinkStatus(String tsmSelected) async {
    final host = kDebugMode ? 'localhost:8080' : web.window.location.host;
    final protocol = web.window.location.protocol == 'https:'
        ? 'https'
        : 'http';
    final url = '$protocol://$host/getLinkStatus';

    try {
      final response = await http.post(
        Uri.parse(url),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'TSMSelected': tsmSelected}),
      );

      if (response.statusCode == 200) {
        return LinkStatus.fromJson(jsonDecode(response.body));
      }
    } catch (e) {
      debugPrint('Error fetching Link Status: $e');
    }
    return null;
  }

  Future<Ack?> setTSMRoute(String tsmSelected, String mnemonic) async {
    final host = kDebugMode ? 'localhost:8080' : web.window.location.host;
    final protocol = web.window.location.protocol == 'https:'
        ? 'https'
        : 'http';
    final url = '$protocol://$host/setTSMRoute';

    try {
      final response = await http.post(
        Uri.parse(url),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'TSMSelected': tsmSelected, 'Mnemonic': mnemonic}),
      );

      if (response.statusCode == 200) {
        return Ack.fromJson(jsonDecode(response.body));
      }
    } catch (e) {
      debugPrint('Error setting TSM Route: $e');
    }
    return null;
  }

  Future<Ack?> setTSMAttn(
    String tsmSelected,
    int attnNo,
    double attnValue,
  ) async {
    final host = kDebugMode ? 'localhost:8080' : web.window.location.host;
    final protocol = web.window.location.protocol == 'https:'
        ? 'https'
        : 'http';
    final url = '$protocol://$host/setTSMAttn';

    try {
      final response = await http.post(
        Uri.parse(url),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'TSMSelected': tsmSelected,
          'AttnNo': attnNo,
          'AttnValue': attnValue,
        }),
      );

      if (response.statusCode == 200) {
        return Ack.fromJson(jsonDecode(response.body));
      }
    } catch (e) {
      debugPrint('Error setting TSM Attenuation: $e');
    }
    return null;
  }

  Future<Ack?> startTests(List<TestDescription> tests, String remark) async {
    // Note: The user replaced startTests with testProgress endpoint.
    // However, they might still want an HTTP call or we might transition fully to WebSocket.
    // For now, I'll keep this but the user said "Start tests" will now move to "test progress screen".
    // So usually we will use connectTestProgress instead.
    return Ack(
      ok: true,
      message: "Use connectTestProgress for real-time tracking",
    );
  }

  Timer? _startHeartbeatTimer(WebSocketChannel channel, {dynamic payload}) {
    return Timer.periodic(const Duration(seconds: 10), (timer) {
      try {
        final data = payload ?? jsonEncode({'Parameters': ['ping']});
        channel.sink.add(data);
      } catch (_) {
        timer.cancel();
      }
    });
  }

  WebSocketChannel? _progressChannel;
  Timer? _progressHeartbeatTimer;

  Stream<TestProgressResponse> connectTestProgress(
    List<TestDescription> tests,
  ) {
    String host;
    if (kDebugMode) {
      host = 'localhost:8080';
    } else {
      host = web.window.location.host;
    }
    final protocol = web.window.location.protocol == 'https:' ? 'wss' : 'ws';
    final url = '$protocol://$host/testProgress';

    _progressHeartbeatTimer?.cancel();
    _progressChannel?.sink.close();
    _progressChannel = WebSocketChannel.connect(Uri.parse(url));

    // Send initial request
    _progressChannel!.sink.add(
      jsonEncode({'Tests': tests.map((t) => t.toJson()).toList()}),
    );

    _progressHeartbeatTimer = _startHeartbeatTimer(_progressChannel!);

    return _progressChannel!.stream.map((data) {
      return TestProgressResponse.fromJson(jsonDecode(data));
    });
  }

  void sendClientInput(List<String> parameters) {
    _progressChannel?.sink.add(jsonEncode({'Parameters': parameters}));
  }

  void sendAbort() {
    _progressChannel?.sink.add(
      jsonEncode({
        'Parameters': ['abort'],
      }),
    );
  }

  void closeTestProgress() {
    _progressHeartbeatTimer?.cancel();
    _progressHeartbeatTimer = null;
    _progressChannel?.sink.close();
    _progressChannel = null;
  }

  WebSocketChannel? _monitorChannel;

  Stream<MonitorResponse> connectMonitor(String type, String instrument) {
    String host;
    if (kDebugMode) {
      host = 'localhost:8080';
    } else {
      host = web.window.location.host;
    }
    final protocol = web.window.location.protocol == 'https:' ? 'wss' : 'ws';
    final url = '$protocol://$host/monitor';

    _monitorChannel?.sink.close();
    _monitorChannel = WebSocketChannel.connect(Uri.parse(url));

    // Send initial request
    _monitorChannel!.sink.add(
      jsonEncode({'InstrumentType': type, 'Instrument': instrument}),
    );

    return _monitorChannel!.stream.map((data) {
      return MonitorResponse.fromJson(jsonDecode(data));
    });
  }

  void closeMonitor() {
    _monitorChannel?.sink.close();
    _monitorChannel = null;
  }

  Future<CableLossResponse?> fetchCableMeasuredDetails() async {
    final host = kDebugMode ? 'localhost:8080' : web.window.location.host;
    final protocol = web.window.location.protocol == 'https:'
        ? 'https'
        : 'http';
    final url = '$protocol://$host/getCableMeasuredDetails';

    try {
      final response = await http.post(
        Uri.parse(url),
        headers: {'Content-Type': 'application/json'},
      );

      if (response.statusCode == 200) {
        return CableLossResponse.fromJson(jsonDecode(response.body));
      }
    } catch (e) {
      debugPrint('Error fetching Cable Loss Details: $e');
    }
    return null;
  }

  Future<ReportsResponse?> fetchReportsMetadata() async {
    final host = kDebugMode ? 'localhost:8080' : web.window.location.host;
    final protocol = web.window.location.protocol == 'https:'
        ? 'https'
        : 'http';
    final url = '$protocol://$host/getResultMetadata';

    try {
      final response = await http.post(
        Uri.parse(url),
        headers: {'Content-Type': 'application/json'},
      );

      if (response.statusCode == 200) {
        return ReportsResponse.fromJson(jsonDecode(response.body));
      }
    } catch (e) {
      debugPrint('Error fetching Reports Metadata: $e');
    }
    return null;
  }

  Future<ReportsDataResponse?> fetchReportsData(List<Map<String, String>> sessions) async {
    final host = kDebugMode ? 'localhost:8080' : web.window.location.host;
    final protocol = web.window.location.protocol == 'https:'
        ? 'https'
        : 'http';
    final url = '$protocol://$host/getReportsData';

    try {
      final response = await http.post(
        Uri.parse(url),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'sessions': sessions}),
      );

      if (response.statusCode == 200) {
        return ReportsDataResponse.fromJson(jsonDecode(response.body));
      }
    } catch (e) {
      debugPrint('Error fetching Reports Data: $e');
    }
    return null;
  }

  Future<Ack?> fetchReportPDF(String date, String time) async {
    final host = kDebugMode ? 'localhost:8080' : web.window.location.host;
    final protocol = web.window.location.protocol == 'https:'
        ? 'https'
        : 'http';
    final url = '$protocol://$host/getReportPDF';

    try {
      final response = await http.post(
        Uri.parse(url),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'date': date, 'time': time}),
      );

      if (response.statusCode == 200) {
        return Ack.fromJson(jsonDecode(response.body));
      }
    } catch (e) {
      debugPrint('Error fetching Report PDF: $e');
    }
    return null;
  }

  Future<Ack?> regenerateReport({
    required String date,
    required String time,
    required List<String> ppmParameters,
    required List<String> vsaParameters,
  }) async {
    final host = kDebugMode ? 'localhost:8080' : web.window.location.host;
    final protocol = web.window.location.protocol == 'https:'
        ? 'https'
        : 'http';
    final url = '$protocol://$host/regenerateReport';

    try {
      final response = await http.post(
        Uri.parse(url),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'date': date,
          'time': time,
          'ppmParameters': ppmParameters,
          'vsaParameters': vsaParameters,
        }),
      );

      if (response.statusCode == 200) {
        return Ack.fromJson(jsonDecode(response.body));
      }
    } catch (e) {
      debugPrint('Error regenerating report: $e');
    }
    return null;
  }

  Timer? _cableLossHeartbeatTimer;

  Stream<MeasurementStatus> streamCableLossAction(
    Map<String, dynamic> request,
  ) {
    final host = kDebugMode ? 'localhost:8080' : web.window.location.host;
    final protocol = web.window.location.protocol == 'https:' ? 'wss' : 'ws';
    final url = '$protocol://$host/measureCableLoss';

    _cableLossHeartbeatTimer?.cancel();
    _cableLossChannel?.sink.close();
    _cableLossChannel = WebSocketChannel.connect(Uri.parse(url));
    _cableLossChannel!.sink.add(jsonEncode(request));

    _cableLossHeartbeatTimer = _startHeartbeatTimer(
      _cableLossChannel!,
      payload: 'ping',
    );

    return _cableLossChannel!.stream
        .map((event) {
          return MeasurementStatus.fromJson(jsonDecode(event));
        })
        .handleError((error) {
          debugPrint('Cable Action Stream Error: $error');
          return MeasurementStatus(message: error.toString(), error: true);
        });
  }

  void abortCableLossMeasurement() {
    if (_cableLossChannel != null) {
      _cableLossChannel!.sink.add('abort');
    }
  }

  void closeCableLoss() {
    _cableLossHeartbeatTimer?.cancel();
    _cableLossHeartbeatTimer = null;
    _cableLossChannel?.sink.close();
    _cableLossChannel = null;
  }

  WebSocketChannel? _stabilityChannel;
  Timer? _stabilityHeartbeatTimer;

  Stream<StabilityResponse> connectStability(
    List<StabilityParameterSelection> parameters,
    String profileName,
  ) {
    String host;
    if (kDebugMode) {
      host = 'localhost:8080';
    } else {
      host = web.window.location.host;
    }
    final protocol = web.window.location.protocol == 'https:' ? 'wss' : 'ws';
    final url = '$protocol://$host/stability';

    _stabilityHeartbeatTimer?.cancel();
    _stabilityChannel?.sink.close();
    _stabilityChannel = WebSocketChannel.connect(Uri.parse(url));

    // Send initial request
    _stabilityChannel!.sink.add(
      jsonEncode({
        'ProfileName': profileName,
        'Parameters': parameters.map((p) => p.toJson()).toList(),
      }),
    );

    _stabilityHeartbeatTimer = _startHeartbeatTimer(
      _stabilityChannel!,
      payload: jsonEncode({'Action': 'ping'}),
    );

    return _stabilityChannel!.stream.map((data) {
      return StabilityResponse.fromJson(jsonDecode(data));
    });
  }

  void closeStability() {
    _stabilityHeartbeatTimer?.cancel();
    _stabilityHeartbeatTimer = null;
    _stabilityChannel?.sink.close();
    _stabilityChannel = null;
  }

  void sendAbortStability() {
    _stabilityChannel?.sink.add(jsonEncode({'Action': 'abort'}));
  }

  Future<Ack?> setSpectrum({
    required String sa,
    required double centerFrequency,
    required double span,
    required double rbw,
    required double vbw,
    required bool autoReference,
    required double referenceLevel,
    required String mode,
  }) async {
    final host = kDebugMode ? 'localhost:8080' : web.window.location.host;
    final protocol = web.window.location.protocol == 'https:'
        ? 'https'
        : 'http';
    final url = '$protocol://$host/setSpectrum';

    try {
      final response = await http.post(
        Uri.parse(url),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'SA': sa,
          'CenterFrequency': centerFrequency,
          'Span': span,
          'RBW': rbw,
          'VBW': vbw,
          'AutoReference': autoReference,
          'ReferenceLevel': referenceLevel,
          'Mode': mode,
        }),
      );

      if (response.statusCode == 200) {
        return Ack.fromJson(jsonDecode(response.body));
      }
    } catch (e) {
      debugPrint('Error setting Spectrum: $e');
    }
    return null;
  }

  Future<ReadSpectrumResponse?> readSpectrum(String sa) async {
    final host = kDebugMode ? 'localhost:8080' : web.window.location.host;
    final protocol = web.window.location.protocol == 'https:'
        ? 'https'
        : 'http';
    final url = '$protocol://$host/readSpectrum';

    try {
      final response = await http.post(
        Uri.parse(url),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'SA': sa}),
      );

      if (response.statusCode == 200) {
        return ReadSpectrumResponse.fromJson(jsonDecode(response.body));
      }
    } catch (e) {
      debugPrint('Error reading Spectrum: $e');
    }
    return null;
  }

  Timer? _attnHeartbeatTimer;

  Stream<AttnProgressResponse> streamAttnAction(Map<String, dynamic> request) {
    final host = kDebugMode ? 'localhost:8080' : web.window.location.host;
    final protocol = web.window.location.protocol == 'https:' ? 'wss' : 'ws';
    final url = '$protocol://$host/measureAttn';

    _attnHeartbeatTimer?.cancel();
    _attnChannel?.sink.close();
    _attnChannel = WebSocketChannel.connect(Uri.parse(url));
    _attnChannel!.sink.add(jsonEncode(request));

    _attnHeartbeatTimer = _startHeartbeatTimer(
      _attnChannel!,
      payload: 'ping',
    );

    return _attnChannel!.stream
        .map((event) {
          return AttnProgressResponse.fromJson(jsonDecode(event));
        })
        .handleError((error) {
          debugPrint('Attn Action Stream Error: $error');
          return AttnProgressResponse(ok: false, message: error.toString());
        });
  }

  void abortAttnMeasurement() {
    if (_attnChannel != null) {
      _attnChannel!.sink.add('abort');
    }
  }

  void closeAttn() {
    _attnHeartbeatTimer?.cancel();
    _attnHeartbeatTimer = null;
    _attnChannel?.sink.close();
    _attnChannel = null;
  }

  Future<ReadSpectrumResponse?> dumpSpectrum(String sa) async {
    final host = kDebugMode ? 'localhost:8080' : web.window.location.host;
    final protocol = web.window.location.protocol == 'https:'
        ? 'https'
        : 'http';
    final url = '$protocol://$host/dumpSpectrum';

    try {
      final response = await http.post(
        Uri.parse(url),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'SA': sa}),
      );

      if (response.statusCode == 200) {
        return ReadSpectrumResponse.fromJson(jsonDecode(response.body));
      }
    } catch (e) {
      debugPrint('Error dumping Spectrum: $e');
    }
    return null;
  }

  Future<ReadSpectrumResponse?> dumpTrace({
    required String sa,
    required int tracePoints,
  }) async {
    final host = kDebugMode ? 'localhost:8080' : web.window.location.host;
    final protocol = web.window.location.protocol == 'https:'
        ? 'https'
        : 'http';
    final url = '$protocol://$host/dumpTrace';

    try {
      final response = await http.post(
        Uri.parse(url),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'SA': sa, 'TracePoints': tracePoints}),
      );

      if (response.statusCode == 200) {
        return ReadSpectrumResponse.fromJson(jsonDecode(response.body));
      }
    } catch (e) {
      debugPrint('Error dumping Trace: $e');
    }
    return null;
  }

  Future<ReadSpectrumResponse?> dumpScreenshot({
    required String vsa,
    required String mode,
  }) async {
    final host = kDebugMode ? 'localhost:8080' : web.window.location.host;
    final protocol = web.window.location.protocol == 'https:'
        ? 'https'
        : 'http';
    final url = '$protocol://$host/dumpScreenshot';

    try {
      final response = await http.post(
        Uri.parse(url),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'VSA': vsa, 'Mode': mode}),
      );

      if (response.statusCode == 200) {
        return ReadSpectrumResponse.fromJson(jsonDecode(response.body));
      }
    } catch (e) {
      debugPrint('Error dumping Screenshot: $e');
    }
    return null;
  }

  Future<ReadSpectrumResponse?> saveSpectrum({
    required String spectrumBase64,
    required String remark,
  }) async {
    final host = kDebugMode ? 'localhost:8080' : web.window.location.host;
    final protocol = web.window.location.protocol == 'https:'
        ? 'https'
        : 'http';
    final url = '$protocol://$host/saveSpectrum';

    try {
      final response = await http.post(
        Uri.parse(url),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'Spectrum': spectrumBase64, 'Remark': remark}),
      );

      if (response.statusCode == 200) {
        return ReadSpectrumResponse.fromJson(jsonDecode(response.body));
      }
    } catch (e) {
      debugPrint('Error saving Spectrum: $e');
    }
    return null;
  }

  Future<TVACCableLossResponse?> fetchTVACCableMeasuredDetails() async {
    final host = kDebugMode ? 'localhost:8080' : web.window.location.host;
    final protocol = web.window.location.protocol == 'https:'
        ? 'https'
        : 'http';
    final url = '$protocol://$host/getTVACCableMeasuredDetails';

    try {
      final response = await http.post(
        Uri.parse(url),
        headers: {'Content-Type': 'application/json'},
      );

      if (response.statusCode == 200) {
        return TVACCableLossResponse.fromJson(jsonDecode(response.body));
      }
    } catch (e) {
      debugPrint('Error fetching TVAC Cable Loss Details: $e');
    }
    return null;
  }

  WebSocketChannel? _tsmInternalLossChannel;
  Timer? _tsmInternalLossHeartbeatTimer;

  Stream<dynamic> streamTSMInternalLossAction(
    InternalLossMeasurementRequest request,
  ) {
    final host = kDebugMode ? 'localhost:8080' : web.window.location.host;
    final protocol = web.window.location.protocol == 'https:' ? 'wss' : 'ws';
    final url = '$protocol://$host/measureTSMInternalLoss';

    _tsmInternalLossHeartbeatTimer?.cancel();
    _tsmInternalLossChannel?.sink.close();
    _tsmInternalLossChannel = WebSocketChannel.connect(Uri.parse(url));
    _tsmInternalLossChannel!.sink.add(jsonEncode(request.toJson()));

    _tsmInternalLossHeartbeatTimer = _startHeartbeatTimer(
      _tsmInternalLossChannel!,
      payload: 'ping',
    );

    return _tsmInternalLossChannel!.stream
        .map((event) {
          final data = jsonDecode(event);
          if (data['PM'] != null ||
              data['Cable'] != null ||
              data['Paths'] != null) {
            return TSMInternalLossMeasured.fromJson(data);
          }
          return MeasurementStatus.fromJson(data);
        })
        .handleError((error) {
          debugPrint('TSM Internal Loss Stream Error: $error');
          return MeasurementStatus(
            message: error.toString(),
            error: true,
            completed: true,
          );
        });
  }

  void abortTSMInternalLossMeasurement() {
    if (_tsmInternalLossChannel != null) {
      _tsmInternalLossChannel!.sink.add('abort');
    }
  }

  void closeTSMInternalLoss() {
    _tsmInternalLossHeartbeatTimer?.cancel();
    _tsmInternalLossHeartbeatTimer = null;
    _tsmInternalLossChannel?.sink.close();
    _tsmInternalLossChannel = null;
  }

  Future<Ack?> createNewTSMTable() async {
    final host = kDebugMode ? 'localhost:8080' : web.window.location.host;
    final protocol = web.window.location.protocol == 'https:'
        ? 'https'
        : 'http';
    final url = '$protocol://$host/createNewTSMTable';

    try {
      final response = await http.post(
        Uri.parse(url),
        headers: {'Content-Type': 'application/json'},
      );

      if (response.statusCode == 200) {
        return Ack.fromJson(jsonDecode(response.body));
      }
    } catch (e) {
      debugPrint('Error creating new TSM Table: $e');
    }
    return null;
  }

  Timer? _tvacCableLossHeartbeatTimer;

  Stream<MeasurementStatus> streamTVACCableLossAction(
    Map<String, dynamic> request,
  ) {
    final host = kDebugMode ? 'localhost:8080' : web.window.location.host;
    final protocol = web.window.location.protocol == 'https:' ? 'wss' : 'ws';
    final url = '$protocol://$host/measureTVACCableLoss';

    _tvacCableLossHeartbeatTimer?.cancel();
    _tvacCableLossChannel?.sink.close();
    _tvacCableLossChannel = WebSocketChannel.connect(Uri.parse(url));
    _tvacCableLossChannel!.sink.add(jsonEncode(request));

    _tvacCableLossHeartbeatTimer = _startHeartbeatTimer(
      _tvacCableLossChannel!,
      payload: 'ping',
    );

    return _tvacCableLossChannel!.stream
        .map((event) {
          return MeasurementStatus.fromJson(jsonDecode(event));
        })
        .handleError((error) {
          debugPrint('TVAC Action Stream Error: $error');
          return MeasurementStatus(message: error.toString(), error: true);
        });
  }

  void abortTVACCableLossMeasurement() {
    if (_tvacCableLossChannel != null) {
      _tvacCableLossChannel!.sink.add('abort');
    }
  }

  void closeTVACCableLoss() {
    _tvacCableLossHeartbeatTimer?.cancel();
    _tvacCableLossHeartbeatTimer = null;
    _tvacCableLossChannel?.sink.close();
    _tvacCableLossChannel = null;
  }

  Future<ConfigsForLossResponse?> fetchConfigsForLoss(
    String phase,
    bool isUplink,
  ) async {
    final host = kDebugMode ? 'localhost:8080' : web.window.location.host;
    final protocol = web.window.location.protocol == 'https:'
        ? 'https'
        : 'http';
    final endpoint = isUplink
        ? '/getConfigsForUplink'
        : '/getConfigsForDownlink';
    final url = '$protocol://$host$endpoint';

    try {
      final response = await http.post(
        Uri.parse(url),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'TestPhase': phase}),
      );

      if (response.statusCode == 200) {
        return ConfigsForLossResponse.fromJson(jsonDecode(response.body));
      }
    } catch (e) {
      debugPrint('Error fetching Configs for Loss: $e');
    }
    return null;
  }

  Future<LossProfileResponse?> fetchLossProfile(
    String phase,
    String config,
    bool isUplink,
  ) async {
    final host = kDebugMode ? 'localhost:8080' : web.window.location.host;
    final protocol = web.window.location.protocol == 'https:'
        ? 'https'
        : 'http';
    final endpoint = isUplink
        ? '/getUplinkLossProfile'
        : '/getDownlinkLossProfile';
    final url = '$protocol://$host$endpoint';

    try {
      final response = await http.post(
        Uri.parse(url),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'TestPhase': phase, 'Config': config}),
      );

      if (response.statusCode == 200) {
        return LossProfileResponse.fromJson(jsonDecode(response.body));
      }
    } catch (e) {
      debugPrint('Error fetching Loss Profile: $e');
    }
    return null;
  }

  Future<Ack?> saveLossProfile(
    String phase,
    String config,
    String profile,
    bool isUplink,
  ) async {
    final host = kDebugMode ? 'localhost:8080' : web.window.location.host;
    final protocol = web.window.location.protocol == 'https:'
        ? 'https'
        : 'http';
    final endpoint = isUplink
        ? '/saveUplinkLossProfile'
        : '/saveDownlinkLossProfile';
    final url = '$protocol://$host$endpoint';

    try {
      final response = await http.post(
        Uri.parse(url),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'TestPhase': phase,
          'Config': config,
          'Profile': profile,
        }),
      );

      if (response.statusCode == 200) {
        return Ack.fromJson(jsonDecode(response.body));
      }
    } catch (e) {
      debugPrint('Error saving Loss Profile: $e');
    }
    return null;
  }

  Future<Ack?> selectTestPhase(String phase) async {
    final host = kDebugMode ? 'localhost:8080' : web.window.location.host;
    final protocol = web.window.location.protocol == 'https:'
        ? 'https'
        : 'http';
    final url = '$protocol://$host/selectTestPhase';

    try {
      final response = await http.post(
        Uri.parse(url),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'TestPhase': phase}),
      );

      if (response.statusCode == 200) {
        return Ack.fromJson(jsonDecode(response.body));
      }
    } catch (e) {
      debugPrint('Error selecting Test Phase: $e');
    }
    return null;
  }

  Future<Ack?> addNewTestPhase(String newPhase, String copyFrom) async {
    final host = kDebugMode ? 'localhost:8080' : web.window.location.host;
    final protocol = web.window.location.protocol == 'https:'
        ? 'https'
        : 'http';
    final url = '$protocol://$host/addNewTestPhase';

    try {
      final response = await http.post(
        Uri.parse(url),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'NewPhase': newPhase, 'CopyFrom': copyFrom}),
      );

      if (response.statusCode == 200) {
        return Ack.fromJson(jsonDecode(response.body));
      }
    } catch (e) {
      debugPrint('Error adding new Test Phase: $e');
    }
    return null;
  }

  Future<StabilityPointsResponse?> fetchStabilityPoints(
    int id,
    String parameter,
  ) async {
    final host = kDebugMode ? 'localhost:8080' : web.window.location.host;
    final protocol = web.window.location.protocol == 'https:'
        ? 'https'
        : 'http';
    final url = '$protocol://$host/getStabilityPoints';

    try {
      final response = await http.post(
        Uri.parse(url),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'id': id, 'parameter': parameter}),
      );

      if (response.statusCode == 200) {
        return StabilityPointsResponse.fromJson(jsonDecode(response.body));
      }
    } catch (e) {
      debugPrint('Error fetching Stability Points: $e');
    }
    return null;
  }

  Future<void> fetchStabilityReports() async {
    final host = kDebugMode ? 'localhost:8080' : web.window.location.host;
    final protocol = web.window.location.protocol == 'https:'
        ? 'https'
        : 'http';
    final url = '$protocol://$host/getStabilityReports';

    try {
      final response = await http.post(
        Uri.parse(url),
        headers: {'Content-Type': 'application/json'},
      );

      if (response.statusCode == 200) {
        final reportsData = StabilityReportMetadataResponse.fromJson(
          jsonDecode(response.body),
        );
        if (_status.bootstrapData != null) {
          final oldBootstrap = _status.bootstrapData!;
          final newBootstrap = BootstrapData(
            rfuData: oldBootstrap.rfuData,
            testData: oldBootstrap.testData,
            stabilityData: oldBootstrap.stabilityData,
            stabilityReportsData: reportsData,
            spectrumDumpData: oldBootstrap.spectrumDumpData,
            monitorData: oldBootstrap.monitorData,
            tvacCableLossData: oldBootstrap.tvacCableLossData,
            cableLossData: oldBootstrap.cableLossData,
            databaseData: oldBootstrap.databaseData,
            reportsData: oldBootstrap.reportsData,
            tsmInternalLossData: oldBootstrap.tsmInternalLossData,
            ucdcData: oldBootstrap.ucdcData,
            attnData: oldBootstrap.attnData,
            gtxData: oldBootstrap.gtxData,
            scpiData: oldBootstrap.scpiData,
            plannerData: oldBootstrap.plannerData,
            plannerList: oldBootstrap.plannerList,
          );
          _status = _status.copyWith(bootstrapData: newBootstrap);
          notifyListeners();
        }
      }
    } catch (e) {
      debugPrint('Error fetching Stability Reports: $e');
    }
  }

  WebSocketChannel? _ucdcChannel;
  Timer? _ucdcHeartbeatTimer;

  Stream<dynamic> connectUCDC(UCDCRequest request) {
    String host = kDebugMode ? 'localhost:8080' : web.window.location.host;
    String protocol = web.window.location.protocol == 'https:' ? 'wss' : 'ws';
    String url = '$protocol://$host/upDownConverterMeasurement';

    _ucdcHeartbeatTimer?.cancel();
    _ucdcChannel?.sink.close();
    _ucdcChannel = WebSocketChannel.connect(Uri.parse(url));
    _ucdcChannel!.sink.add(jsonEncode(request.toJson()));

    _ucdcHeartbeatTimer = _startHeartbeatTimer(
      _ucdcChannel!,
      payload: 'ping',
    );

    return _ucdcChannel!.stream.map((data) {
      final decoded = jsonDecode(data);
      if (decoded.containsKey('testName') || decoded.containsKey('TestName')) {
        return ConvertorResults.fromJson(decoded);
      } else {
        return RTStatus.fromJson(decoded);
      }
    });
  }

  void abortUCDC() {
    _ucdcChannel?.sink.add('abort');
  }

  void closeUCDC() {
    _ucdcHeartbeatTimer?.cancel();
    _ucdcHeartbeatTimer = null;
    _ucdcChannel?.sink.close();
    _ucdcChannel = null;
  }

  WebSocketChannel? _gtxTneChannel;
  Timer? _gtxTneHeartbeatTimer;

  Stream<dynamic> connectGTxTne(GTxTneRequest request) {
    String host = kDebugMode ? 'localhost:8080' : web.window.location.host;
    String protocol = web.window.location.protocol == 'https:' ? 'wss' : 'ws';
    String url = '$protocol://$host/conductGTxTne';

    _gtxTneHeartbeatTimer?.cancel();
    _gtxTneChannel?.sink.close();
    _gtxTneChannel = WebSocketChannel.connect(Uri.parse(url));
    _gtxTneChannel!.sink.add(jsonEncode(request.toJson()));

    _gtxTneHeartbeatTimer = _startHeartbeatTimer(
      _gtxTneChannel!,
      payload: 'ping',
    );

    return _gtxTneChannel!.stream.map((data) {
      final decoded = jsonDecode(data);
      if (decoded.containsKey('message')) {
        return RTStatus.fromJson(decoded);
      } else {
        return GTxResult.fromJson(decoded);
      }
    });
  }

  void abortGTxTne() {
    _gtxTneChannel?.sink.add('abort');
  }

  void closeGTxTne() {
    _gtxTneHeartbeatTimer?.cancel();
    _gtxTneHeartbeatTimer = null;
    _gtxTneChannel?.sink.close();
    _gtxTneChannel = null;
  }

  WebSocketChannel? _scpiChannel;

  Stream<SCPICommandResponse> connectSCPI(SCPICommandRequest request) {
    String host = kDebugMode ? 'localhost:8080' : web.window.location.host;
    String protocol = web.window.location.protocol == 'https:' ? 'wss' : 'ws';
    String url = '$protocol://$host/scpi';

    _scpiChannel?.sink.close();
    _scpiChannel = WebSocketChannel.connect(Uri.parse(url));
    _scpiChannel!.sink.add(jsonEncode(request.toJson()));

    return _scpiChannel!.stream.map((data) {
      return SCPICommandResponse.fromJson(jsonDecode(data as String));
    });
  }

  void abortSCPI() {
    _scpiChannel?.sink.add('abort');
  }

  void closeSCPI() {
    _scpiChannel?.sink.close();
    _scpiChannel = null;
  }

  Future<UCDCHistoryResponse> getUCDCResults(String name) async {
    String host = kDebugMode ? 'localhost:8080' : web.window.location.host;
    String protocol = web.window.location.protocol == 'https:'
        ? 'https'
        : web.window.location.protocol.replaceAll(':', '');
    final response = await http.get(
      Uri.parse('$protocol://$host/getUCDCResults?name=$name'),
    );
    if (response.statusCode == 200) {
      return UCDCHistoryResponse.fromJson(jsonDecode(response.body));
    } else {
      return UCDCHistoryResponse(ok: false, history: []);
    }
  }

  Future<Ack> generateUCDCPDF(UCDCResultRequest request) async {
    final host = kDebugMode ? 'localhost:8080' : web.window.location.host;
    final protocol = web.window.location.protocol == 'https:' ? 'https' : 'http';
    final url = '$protocol://$host/upDownConverterResult';

    try {
      final response = await http.post(
        Uri.parse(url),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(request.toJson()),
      );

      if (response.statusCode == 200) {
        return Ack.fromJson(jsonDecode(response.body));
      } else {
        return Ack(ok: false, message: 'Failed with status: ${response.statusCode}');
      }
    } catch (e) {
      debugPrint('Error generating UCDC PDF: $e');
      return Ack(ok: false, message: 'Error: $e');
    }
  }

  @override
  void dispose() {
    _channel?.sink.close();
    _attnChannel?.sink.close();
    _cableLossChannel?.sink.close();
    _tvacCableLossChannel?.sink.close();
    _progressChannel?.sink.close();
    _monitorChannel?.sink.close();
    _stabilityChannel?.sink.close();
    _tsmInternalLossChannel?.sink.close();
    _gtxTneChannel?.sink.close();
    _ucdcChannel?.sink.close();
    _scpiChannel?.sink.close();
    super.dispose();
  }

  Future<bool> savePlannerData(String jsonString, {String? name}) async {
    final host = kDebugMode ? 'localhost:8080' : web.window.location.host;
    final protocol = web.window.location.protocol == 'https:'
        ? 'https'
        : 'http';
    final url = '$protocol://$host/savePlannerData';

    try {
      final response = await http.post(
        Uri.parse(url),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'name': name ?? 'plannerState',
          'data': jsonString,
        }),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return data['ok'] == true;
      }
    } catch (e) {
      debugPrint('Error saving Planner Data: $e');
    }
    return false;
  }

  Future<String?> loadPlannerData(String name) async {
    final host = kDebugMode ? 'localhost:8080' : web.window.location.host;
    final protocol = web.window.location.protocol == 'https:'
        ? 'https'
        : 'http';
    final url = '$protocol://$host/loadPlannerData';

    try {
      final response = await http.post(
        Uri.parse(url),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'name': name}),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['ok'] == true) {
          return data['data'] as String;
        }
      }
    } catch (e) {
      debugPrint('Error loading Planner Data: $e');
    }
    return null;
  }
}
