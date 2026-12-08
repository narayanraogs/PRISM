import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'package:web/web.dart' as web;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:prism_client/services/server_service.dart';
import 'package:prism_client/widgets/content_card.dart';
import 'package:prism_client/widgets/screen_header.dart';
import 'package:prism_client/widgets/instrument_connection_diagram.dart';

class _PairCableLossControllers {
  final TextEditingController inputCableIn;
  final TextEditingController outputCableIn;
  final TextEditingController outputCableOut;
  final TextEditingController outputCableLO;
  final TextEditingController extLOCableLO;

  _PairCableLossControllers({
    String inputCableIn = "",
    String outputCableIn = "",
    String outputCableOut = "",
    String outputCableLO = "",
    String extLOCableLO = "",
  })  : inputCableIn = TextEditingController(text: inputCableIn),
        outputCableIn = TextEditingController(text: outputCableIn),
        outputCableOut = TextEditingController(text: outputCableOut),
        outputCableLO = TextEditingController(text: outputCableLO),
        extLOCableLO = TextEditingController(text: extLOCableLO);

  void dispose() {
    inputCableIn.dispose();
    outputCableIn.dispose();
    outputCableOut.dispose();
    outputCableLO.dispose();
    extLOCableLO.dispose();
  }

  bool get isComplete {
    return _isValid(inputCableIn.text) &&
        _isValid(outputCableIn.text) &&
        _isValid(outputCableOut.text) &&
        _isValid(outputCableLO.text) &&
        _isValid(extLOCableLO.text);
  }

  static bool _isValid(String s) {
    final t = s.trim();
    if (t.isEmpty) return false;
    final val = double.tryParse(t);
    return val != null && !val.isNaN && val >= 0;
  }

  UCDCCableLoss toUCDCCableLoss() {
    return UCDCCableLoss(
      inputCableLoss: double.tryParse(inputCableIn.text.trim()) ?? 0.0,
      loCableLoss: double.tryParse(extLOCableLO.text.trim()) ?? 0.0,
      outputCableLoss: [
        double.tryParse(outputCableIn.text.trim()) ?? 0.0,
        double.tryParse(outputCableOut.text.trim()) ?? 0.0,
        double.tryParse(outputCableLO.text.trim()) ?? 0.0,
      ],
    );
  }
}

class UpDownConverterScreen extends StatefulWidget {
  final bool isActive;
  const UpDownConverterScreen({super.key, this.isActive = true});

  @override
  State<UpDownConverterScreen> createState() => _UpDownConverterScreenState();
}

class _UpDownConverterScreenState extends State<UpDownConverterScreen> {
  @override
  void didUpdateWidget(UpDownConverterScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isActive && !widget.isActive) {
      final serverService = Provider.of<ServerService>(context, listen: false);
      serverService.closeUCDC();
    }
  }

  // --- UI State ---
  bool _isConfigMode = true;
  int _selectedPortIndex = 0;
  bool _isMeasuring = false;
  double _progress = 0.0;
  final List<String> _logs = [];
  int _selectedSpectrumTab = 0;
  bool _isPortConnected = false;

  bool _isHelpOpen = false;
  bool _showConnectionDiagram = false;
  bool _isReportMode = false;
  int? _selectedReportId;
  final Set<int> _selectedReportIds = {};
  List<UCDCResultEntry> _history = [];
  bool _isLoadingHistory = false;
  int _selectedFrequencyIndex = 0;

  bool _matchesSelectedFrequency(UCDCResultEntry session, FrequencyPair? pair) {
    if (pair == null) return true;

    final inFreq = session.results.inputFrequency;
    final outFreq = session.results.outputFrequency;
    if (inFreq != null && inFreq > 0 && outFreq != null && outFreq > 0) {
      return (inFreq - pair.input).abs() < 1e3 && (outFreq - pair.output).abs() < 1e3;
    }

    final inMHz = (pair.input / 1e6).toStringAsFixed(2);
    final inMHz1 = (pair.input / 1e6).toStringAsFixed(1);
    final outMHz = (pair.output / 1e6).toStringAsFixed(2);
    final outMHz1 = (pair.output / 1e6).toStringAsFixed(1);
    if (session.testType.contains(inMHz) || session.testType.contains(inMHz1)) {
      if (session.testType.contains(outMHz) || session.testType.contains(outMHz1)) {
        return true;
      }
    }

    if (!session.testType.contains("In:") && (inFreq == null || inFreq <= 0)) {
      return true;
    }

    return false;
  }

  // --- Real Data from Server ---
  UCDCMetadata? _metadata;
  List<String> _converters = ['UC-S-X-01', 'UC-KA-KU-02', 'DC-Q-V-01'];
  List<String> _resultConverters = [];
  List<String> _deviceProfiles = [
    'Standard Profile',
    'High Temp Profile',
    'Low Power Profile',
  ];
  List<String> _externalSGs = [
    'SG-KEYSIGHT-01',
    'SG-ROHDE-02',
    'Internal Reference',
  ];

  // --- Database Driven Info (Read Only) ---
  String _saName = "N9020B-MXA-01";
  String _sgName = "E8257D-PSG-02";
  String _dbInputFreq = "2100.00 MHz";
  String _dbOutputFreq = "7250.00 MHz";
  String _dbLOFreq = "5150.00 MHz";

  // --- Controllers for Signal Configuration ---
  final TextEditingController _inputPowerController = TextEditingController(
    text: "-30.0",
  );
  final TextEditingController _stepSizeController = TextEditingController(
    text: "5.0",
  );

  // --- Dynamic Controllers for Frequency Pair Cable Losses ---
  int _selectedLossTab = 0;
  final Map<String, List<_PairCableLossControllers>> _converterLossControllers = {};

  List<FrequencyPair> _getCurrentFrequencyPairs() {
    if (_metadata == null) return [];
    final converterDetails = _metadata!.converterDetails[_selectedConverter];
    if (converterDetails == null) return [];
    if (converterDetails.frequencyMap.isNotEmpty) {
      return converterDetails.frequencyMap;
    }
    if (converterDetails.inputFrequency > 0 || converterDetails.outputFrequency > 0) {
      return [
        FrequencyPair(
          input: converterDetails.inputFrequency.round(),
          output: converterDetails.outputFrequency.round(),
        ),
      ];
    }
    return [FrequencyPair(input: 0, output: 0)];
  }

  List<_PairCableLossControllers> _getLossControllersForSelectedConverter() {
    final pairs = _getCurrentFrequencyPairs();
    final count = pairs.isEmpty ? 1 : pairs.length;

    var list = _converterLossControllers[_selectedConverter];
    if (list == null || list.length != count) {
      if (list != null) {
        for (var c in list) {
          c.dispose();
        }
      }
      list = List.generate(count, (_) => _PairCableLossControllers());
      _converterLossControllers[_selectedConverter] = list;
    }
    return list;
  }

  // --- Controllers for Spectrum Settings (GTx Style) ---
  final List<String> _spectrumTabs = [
    "Power",
    "Frequency",
    "In-Band Spurious",
    "Out-Band Spurious",
  ];

  final TextEditingController _powerSpanController = TextEditingController(
    text: "1000000",
  );
  final TextEditingController _powerRBWController = TextEditingController(
    text: "3000",
  );
  final TextEditingController _powerVBWController = TextEditingController(
    text: "1000",
  );

  final TextEditingController _freqSpanController = TextEditingController(
    text: "10000000",
  );
  final TextEditingController _freqRBWController = TextEditingController(
    text: "10000",
  );
  final TextEditingController _freqVBWController = TextEditingController(
    text: "3000",
  );

  final TextEditingController _inBandSpanController = TextEditingController(
    text: "1000000",
  );
  final TextEditingController _inBandRBWController = TextEditingController(
    text: "3000",
  );
  final TextEditingController _inBandVBWController = TextEditingController(
    text: "1000",
  );

  final TextEditingController _outBandSpanController = TextEditingController(
    text: "100000000",
  );
  final TextEditingController _outBandRBWController = TextEditingController(
    text: "10000",
  );
  final TextEditingController _outBandVBWController = TextEditingController();

  String _selectedConverter = 'UC-S-X-01';
  String _selectedResultConverter = '';
  String _selectedDeviceProfile = 'Standard Profile';
  String _selectedExternalSG = 'SG-KEYSIGHT-01';

  // --- Port & Test Definitions ---
  final List<PortConfig> _ports = [];

  final Map<String, dynamic> _mockResults = {};
  StreamSubscription? _ucdcSubscription;
  List<TestDefinition> _currentlyRunningTests = [];
  int _currentBatchTestIndex = 0;

  @override
  void dispose() {
    _inputPowerController.dispose();
    _stepSizeController.dispose();
    for (var list in _converterLossControllers.values) {
      for (var c in list) {
        c.dispose();
      }
    }

    _powerSpanController.dispose();
    _powerRBWController.dispose();
    _powerVBWController.dispose();
    _freqSpanController.dispose();
    _freqRBWController.dispose();
    _freqVBWController.dispose();
    _inBandSpanController.dispose();
    _inBandRBWController.dispose();
    _inBandVBWController.dispose();
    _outBandSpanController.dispose();
    _outBandRBWController.dispose();
    _outBandVBWController.dispose();
    _ucdcSubscription?.cancel();
    final serverService = Provider.of<ServerService>(context, listen: false);
    serverService.closeUCDC();
    super.dispose();
  }

  void _handleUCDCEvent(dynamic event) {
    if (event is RTStatus) {
      _addLog(event.message);
      if (event.error) {
        _addLog("ERROR: ${event.message}");
        setState(() {
          if (_currentBatchTestIndex < _currentlyRunningTests.length) {
            _currentlyRunningTests[_currentBatchTestIndex].status = "ERROR";
          }
          _isMeasuring = false;
        });
        _ucdcSubscription?.cancel();
      } else if (event.completed) {
        setState(() {
          if (_currentBatchTestIndex < _currentlyRunningTests.length) {
            _currentlyRunningTests[_currentBatchTestIndex].status = "COMPLETE";
            _currentBatchTestIndex++;
            _progress = _currentBatchTestIndex / _currentlyRunningTests.length;
          }
        });
      }
    } else if (event is ConvertorResults) {
      setState(() {
        // Use TestCode as primary key for results mapping, fall back to TestName
        final key = event.testCode.isNotEmpty ? event.testCode : event.testName;
        _mockResults[key] = event;

        if (_currentBatchTestIndex < _currentlyRunningTests.length) {
          _currentlyRunningTests[_currentBatchTestIndex].status = "MEASURING";
        }
      });
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _fetchUCDCMetadata();
    });
  }

  Future<void> _fetchUCDCMetadata() async {
    final serverService = Provider.of<ServerService>(context, listen: false);
    final metadata = serverService.status.bootstrapData?.ucdcData;
    if (metadata != null && metadata.ok) {
      if (!mounted) return;
      setState(() {
        _metadata = metadata;
        _converters = metadata.converters;
        _resultConverters = metadata.resultConverters;
        _deviceProfiles = metadata.deviceProfiles;
        _externalSGs = metadata.signalGenerators;

        if (_converters.isNotEmpty) _selectedConverter = _converters.first;
        if (_resultConverters.isNotEmpty) {
          _selectedResultConverter = _resultConverters.first;
        } else if (_converters.isNotEmpty) {
          _selectedResultConverter = _converters.first;
        }
        if (_deviceProfiles.isNotEmpty) {
          _selectedDeviceProfile = _deviceProfiles.first;
        }
        if (_externalSGs.isNotEmpty) _selectedExternalSG = _externalSGs.first;

        _updateDBParams();
        _fetchHistory();
      });
    }
  }

  Future<void> _fetchHistory() async {
    if (_selectedResultConverter.isEmpty) return;

    setState(() => _isLoadingHistory = true);
    try {
      final serverService = Provider.of<ServerService>(context, listen: false);
      final response = await serverService.getUCDCResults(_selectedResultConverter);
      if (response.ok) {
        setState(() {
          _history = response.history.reversed.toList();
        });
      }
    } catch (e) {
      _addLog("Error fetching history: $e");
    } finally {
      setState(() => _isLoadingHistory = false);
    }
  }

  void _addLog(String msg) {
    setState(() {
      _logs.insert(
        0,
        "[${DateTime.now().toString().split(' ')[1].split('.')[0]}] $msg",
      );
    });
  }

  void _updateDBParams() {
    if (_metadata == null) return;
    _getLossControllersForSelectedConverter();
    if (_selectedLossTab >= _getCurrentFrequencyPairs().length) {
      _selectedLossTab = 0;
    }

    setState(() {
      // 1. Update Frequencies from Converter Details
      final converterDetails = _metadata!.converterDetails[_selectedConverter];
      if (converterDetails != null) {
        final sf = converterDetails.stageFactor <= 0 ? 1 : converterDetails.stageFactor;
        final pairs = converterDetails.frequencyMap;
        if (pairs.length > 1) {
          final inList = pairs.map((p) => (p.input / 1e6).toStringAsFixed(1)).join(", ");
          final outList = pairs.map((p) => (p.output / 1e6).toStringAsFixed(1)).join(", ");
          final loList = pairs.map((p) => (((p.input - p.output).abs() / sf) / 1e6).toStringAsFixed(1)).join(", ");
          _dbInputFreq = "$inList MHz (${pairs.length} pairs)";
          _dbOutputFreq = "$outList MHz";
          _dbLOFreq = "$loList MHz (SF=$sf)";
        } else {
          _dbInputFreq =
              "${(converterDetails.inputFrequency / 1e6).toStringAsFixed(2)} MHz";
          _dbOutputFreq =
              "${(converterDetails.outputFrequency / 1e6).toStringAsFixed(2)} MHz";
          final loVal = ((converterDetails.inputFrequency - converterDetails.outputFrequency).abs()) / sf;
          _dbLOFreq =
              "${(loVal / 1e6).toStringAsFixed(2)} MHz";
        }
      }

      // 2. Update Instruments from Device Mapping
      final deviceMapping = _metadata!.deviceMapping[_selectedDeviceProfile];
      if (deviceMapping != null) {
        _saName = deviceMapping.saName;
        _sgName = deviceMapping.sgName;
      }

      // 3. Update Port nomenclature and tests based on Up/Down Converter logic
      _updatePortConfigs();
    });
  }

  void _updatePortConfigs() {
    if (_metadata == null) return;
    final converterDetails = _metadata!.converterDetails[_selectedConverter];
    if (converterDetails == null) return;

    setState(() {
      _ports.clear();

      final categoryStyles = {
        "Output Port": {
          "icon": Icons.output,
          "instruction": "Connect SA to OUTPUT PORT.",
        },
        "Input Port": {
          "icon": Icons.login,
          "instruction": "Connect SA to INPUT PORT.",
        },
        "Output Monitor": {
          "icon": Icons.monitor,
          "instruction": "Connect SA to OUTPUT MONITOR PORT.",
        },
        "Input Monitor": {
          "icon": Icons.input,
          "instruction": "Connect SA to INPUT MONITOR PORT.",
        },
        "LO Monitor": {
          "icon": Icons.settings_input_antenna,
          "instruction": "Connect SA to LO MONITOR PORT.",
        },
      };

      final bool isUpConverter =
          converterDetails.outputFrequency > converterDetails.inputFrequency;

      Map<String, List<TestDefinition>> categorizedTests = {};
      for (var test in _metadata!.availableTests) {
        // Filter out radiated gain tests for UpConverters as requested
        if (isUpConverter &&
            (test.code == "UCDC_GAIN_INT_RAD" ||
                test.code == "UCDC_GAIN_EXT_RAD")) {
          continue;
        }

        if (!categorizedTests.containsKey(test.category)) {
          categorizedTests[test.category] = [];
        }
        categorizedTests[test.category]!.add(
          TestDefinition(test.displayName, code: test.code, isSelected: true),
        );
      }

      // Order ports predictably
      final order = [
        "LO Monitor",
        "Output Port",
        "Output Monitor",
        "Input Monitor",
        "Input Port",
      ];

      for (var cat in order) {
        if (categorizedTests.containsKey(cat)) {
          final style =
              categoryStyles[cat] ??
              {
                "icon": Icons.help_outline,
                "instruction": "Connect SA to $cat.",
              };
          _ports.add(
            PortConfig(
              name: cat,
              icon: style["icon"] as IconData,
              instruction: style["instruction"] as String,
              tests: categorizedTests[cat]!,
            ),
          );
        }
      }

      // Ensure index is valid
      if (_selectedPortIndex >= _ports.length) {
        _selectedPortIndex = 0;
      }
    });
  }

  void _abortBatch() {

    final serverService = Provider.of<ServerService>(context, listen: false);
    serverService.abortUCDC();
    _addLog("Abort request sent to server.");
  }

  Future<void> _runBatch() async {
    final activePort = _ports[_selectedPortIndex];
    final selectedTests = activePort.tests.where((t) => t.isSelected).toList();

    if (selectedTests.isEmpty) return;

    final pairs = _getCurrentFrequencyPairs();
    final lossControllers = _getLossControllersForSelectedConverter();

    // Validate: All cable losses must be entered before proceeding to measurement
    for (int i = 0; i < lossControllers.length; i++) {
      final ctrl = lossControllers[i];
      final pairDesc = (i < pairs.length)
          ? "Freq Pair ${i + 1} (${(pairs[i].input / 1e6).toStringAsFixed(1)} → ${(pairs[i].output / 1e6).toStringAsFixed(1)} MHz)"
          : "Freq Pair ${i + 1}";

      if (ctrl.inputCableIn.text.trim().isEmpty || double.tryParse(ctrl.inputCableIn.text.trim()) == null) {
        setState(() => _selectedLossTab = i);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text("Please enter Input Cable loss at Input Frequency for $pairDesc before proceeding to measurement."),
            backgroundColor: Colors.red.shade700,
          ),
        );
        return;
      }
      if (ctrl.outputCableIn.text.trim().isEmpty || double.tryParse(ctrl.outputCableIn.text.trim()) == null) {
        setState(() => _selectedLossTab = i);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text("Please enter Output Cable loss at Input Frequency for $pairDesc before proceeding to measurement."),
            backgroundColor: Colors.red.shade700,
          ),
        );
        return;
      }
      if (ctrl.outputCableOut.text.trim().isEmpty || double.tryParse(ctrl.outputCableOut.text.trim()) == null) {
        setState(() => _selectedLossTab = i);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text("Please enter Output Cable loss at Output Frequency for $pairDesc before proceeding to measurement."),
            backgroundColor: Colors.red.shade700,
          ),
        );
        return;
      }
      if (ctrl.outputCableLO.text.trim().isEmpty || double.tryParse(ctrl.outputCableLO.text.trim()) == null) {
        setState(() => _selectedLossTab = i);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text("Please enter Output Cable loss at LO Frequency for $pairDesc before proceeding to measurement."),
            backgroundColor: Colors.red.shade700,
          ),
        );
        return;
      }
      if (ctrl.extLOCableLO.text.trim().isEmpty || double.tryParse(ctrl.extLOCableLO.text.trim()) == null) {
        setState(() => _selectedLossTab = i);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text("Please enter Ext LO Cable loss at LO Frequency for $pairDesc before proceeding to measurement."),
            backgroundColor: Colors.red.shade700,
          ),
        );
        return;
      }
    }

    final runningList = <TestDefinition>[];
    if (pairs.length > 1) {
      for (var t in selectedTests) {
        for (var p in pairs) {
          final inM = (p.input / 1e6).toStringAsFixed(1);
          final outM = (p.output / 1e6).toStringAsFixed(1);
          runningList.add(TestDefinition(
            "${t.name} ($inM → $outM MHz)",
            code: t.code,
            isSelected: true,
            status: "PENDING",
          ));
        }
      }
    } else {
      for (var t in selectedTests) {
        t.status = "PENDING";
        runningList.add(t);
      }
    }

    setState(() {
      _isMeasuring = true;
      _progress = 0.0;
      _logs.clear();
      _currentlyRunningTests = runningList;
      _currentBatchTestIndex = 0;
    });

    _addLog("Starting batch measurement for ${activePort.name}...");

    final serverService = Provider.of<ServerService>(context, listen: false);

    final cableLossSets = lossControllers.map((c) => c.toUCDCCableLoss()).toList();
    final firstSet = cableLossSets.isNotEmpty
        ? cableLossSets.first
        : UCDCCableLoss(inputCableLoss: 0.0, loCableLoss: 0.0, outputCableLoss: [0.0, 0.0, 0.0]);

    final request = UCDCRequest(
      converterName: _selectedConverter,
      deviceProfile: _selectedDeviceProfile,
      externalSGName: _selectedExternalSG,
      inputCableLoss: firstSet.inputCableLoss,
      inputPower: double.tryParse(_inputPowerController.text) ?? 0.0,
      loCableLoss: firstSet.loCableLoss,
      outputCableLoss: firstSet.outputCableLoss,
      cableLosses: cableLossSets,
      powerSpectrum: GTxSpectrum(
        span: double.tryParse(_powerSpanController.text) ?? 0.0,
        rbw: double.tryParse(_powerRBWController.text) ?? 0.0,
        vbw: double.tryParse(_powerVBWController.text) ?? 0.0,
      ),
      frequencySpectrum: GTxSpectrum(
        span: double.tryParse(_freqSpanController.text) ?? 0.0,
        rbw: double.tryParse(_freqRBWController.text) ?? 0.0,
        vbw: double.tryParse(_freqVBWController.text) ?? 0.0,
      ),
      inBandSpectrum: GTxSpectrum(
        span: double.tryParse(_inBandSpanController.text) ?? 0.0,
        rbw: double.tryParse(_inBandRBWController.text) ?? 0.0,
        vbw: double.tryParse(_inBandVBWController.text) ?? 0.0,
      ),
      outBandSpectrum: GTxSpectrum(
        span: double.tryParse(_outBandSpanController.text) ?? 0.0,
        rbw: double.tryParse(_outBandRBWController.text) ?? 0.0,
        vbw: double.tryParse(_outBandVBWController.text) ?? 0.0,
      ),
      stepSize: double.tryParse(_stepSizeController.text) ?? 0.0,
      testsSelected: selectedTests.map((t) => t.code).toList(),
    );

    _ucdcSubscription?.cancel();
    _ucdcSubscription = serverService
        .connectUCDC(request)
        .listen(
          _handleUCDCEvent,
          onError: (err) {
            _addLog("Connection Error: $err");
            setState(() => _isMeasuring = false);
          },
          onDone: () {
            _addLog("Measurement session ended.");
            setState(() => _isMeasuring = false);
          },
        );
  }


  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      body: Column(
        children: [
          ScreenHeader(
            title: 'Up/Down Converter Measurement',
            subtitle: _isReportMode
                ? 'Historical measurement analysis and PDF generation'
                : 'Sequential port-based characterization',
            icon: Icons.swap_vert,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildTopStat(
                  _isReportMode ? "VIEWING" : "CONVERTER",
                  _isReportMode ? "REPORTS" : _selectedConverter,
                ),
                const SizedBox(width: 24),
                _buildTopStat(
                  _isReportMode ? "SESSION" : "PORT",
                  _isReportMode
                      ? "Latest Completion"
                      : (_ports.isNotEmpty && _selectedPortIndex < _ports.length
                          ? _ports[_selectedPortIndex].name
                          : "N/A"),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  onPressed: () => setState(
                    () => _showConnectionDiagram = !_showConnectionDiagram,
                  ),
                  icon: Icon(
                    _showConnectionDiagram ? Icons.hub : Icons.hub_outlined,
                  ),
                  tooltip: 'Show Path Diagrams',
                ),
                const SizedBox(width: 12),
                _buildHelpTrigger(theme),
              ],
            ),
          ),
          Expanded(
            child: Stack(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Container(
                        color: const Color(0xFFF8FAFC),
                        padding: const EdgeInsets.all(24),
                        child: SingleChildScrollView(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (!_isReportMode) ...[
                                _buildInstructionBanner(theme),
                                if (_showConnectionDiagram)
                                  _buildConnectionOverlay(theme),
                                const SizedBox(height: 16),
                              ],
                              if (_isReportMode)
                                _buildReportView(theme)
                              else if (_isConfigMode)
                                _buildConfigurationView(theme)
                              else
                                _buildMeasurementView(theme),
                            ],
                          ),
                        ),
                      ),
                    ),
                    _buildSidebar(theme),
                  ],
                ),
                if (_isHelpOpen)
                  GestureDetector(
                    onTap: () => setState(() => _isHelpOpen = false),
                    child: Container(color: Colors.black.withValues(alpha: 0.1)),
                  ),
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeInOut,
                  right: _isHelpOpen ? 0 : -450,
                  top: 0,
                  bottom: 0,
                  child: _buildHelpPanel(theme),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSidebar(ThemeData theme) {
    return ContentCard(
      width: 320,
      isSidebar: true,
      margin: const EdgeInsets.only(left: 0),
      borderRadius: 0,
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          // Mode Switcher
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              border: Border(bottom: BorderSide(color: Colors.grey.shade200)),
            ),
            child: Container(
              decoration: BoxDecoration(
                color: Colors.grey.shade100,
                borderRadius: BorderRadius.circular(12),
              ),
              padding: const EdgeInsets.all(4),
              child: Row(
                children: [
                  Expanded(
                    child: _buildModeTab(
                      label: "MEASURE",
                      icon: Icons.analytics,
                      isActive: !_isReportMode,
                      onTap: () => setState(() => _isReportMode = false),
                      theme: theme,
                    ),
                  ),
                  Expanded(
                    child: _buildModeTab(
                      label: "REPORTS",
                      icon: Icons.picture_as_pdf,
                      isActive: _isReportMode,
                      onTap: () {
                        setState(() {
                          _isReportMode = true;
                          _isConfigMode = false;
                        });
                        _fetchHistory();
                      },
                      theme: theme,
                    ),
                  ),
                ],
              ),
            ),
          ),

          if (!_isReportMode) ...[
            // Measurement Flow Sidebar
            Padding(
              padding: const EdgeInsets.all(20.0),
              child: Row(
                children: [
                  Icon(
                    Icons.settings_suggest,
                    color: theme.colorScheme.primary,
                    size: 20,
                  ),
                  const SizedBox(width: 12),
                  Text(
                    "MEASUREMENT PORTS",
                    style: GoogleFonts.outfit(
                      fontWeight: FontWeight.w900,
                      fontSize: 12,
                      letterSpacing: 1,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView.builder(
                itemCount: _ports.length,
                itemBuilder: (context, index) {
                  final port = _ports[index];
                  final isSelected = _selectedPortIndex == index;
                  final isDone = port.tests.every(
                    (t) => t.status == "COMPLETE",
                  );

                  return InkWell(
                    onTap: _isMeasuring
                        ? null
                        : () => setState(() {
                            _selectedPortIndex = index;
                            _isPortConnected = false;
                          }),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      margin: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 4,
                      ),
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? theme.colorScheme.primary.withValues(alpha: 0.08)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            port.icon,
                            size: 20,
                            color: isSelected
                                ? theme.colorScheme.primary
                                : Colors.grey.shade400,
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Text(
                              port.name,
                              style: GoogleFonts.inter(
                                fontWeight: isSelected
                                    ? FontWeight.bold
                                    : FontWeight.w500,
                                color: isSelected
                                    ? theme.colorScheme.primary
                                    : Colors.black87,
                              ),
                            ),
                          ),
                          if (isDone)
                            const Icon(
                              Icons.check_circle,
                              color: Colors.green,
                              size: 16,
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(20.0),
              child: ElevatedButton.icon(
                onPressed: _isMeasuring
                    ? null
                    : () => setState(() => _isConfigMode = !_isConfigMode),
                icon: Icon(_isConfigMode ? Icons.play_arrow : Icons.settings),
                label: Text(_isConfigMode ? "GO TO MEASURE" : "GO TO SETUP"),
                style: ElevatedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 54),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
          ] else ...[
            // Reports Flow Sidebar
            Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "CONVERTER",
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: Colors.grey.shade500,
                      letterSpacing: 1,
                    ),
                  ),
                  const SizedBox(height: 12),
                  _buildSidebarDropdown(
                    value: _selectedResultConverter,
                    items: _resultConverters.isEmpty ? _converters : _resultConverters,
                    onChanged: (val) {
                      if (val != null) {
                        setState(() {
                          _selectedResultConverter = val;
                          _selectedFrequencyIndex = 0;
                          _selectedReportId = null;
                          _selectedReportIds.clear();
                        });
                        _fetchHistory();
                      }
                    },
                    icon: Icons.swap_vert,
                    theme: theme,
                  ),
                  () {
                    final details = _metadata?.converterDetails[_selectedResultConverter];
                    final pairs = details?.frequencyMap ?? [];
                    if (pairs.length > 1) {
                      final safeIndex = (_selectedFrequencyIndex < pairs.length) ? _selectedFrequencyIndex : 0;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SizedBox(height: 16),
                          Text(
                            "FREQUENCY MAPPING",
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: Colors.grey.shade500,
                              letterSpacing: 1,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: Colors.grey.shade300),
                            ),
                            child: DropdownButtonHideUnderline(
                              child: DropdownButton<int>(
                                value: safeIndex,
                                isExpanded: true,
                                icon: const Icon(Icons.tune, size: 18),
                                items: List.generate(pairs.length, (idx) {
                                  final p = pairs[idx];
                                  final inMHz = (p.input / 1e6).toStringAsFixed(1);
                                  final outMHz = (p.output / 1e6).toStringAsFixed(1);
                                  return DropdownMenuItem<int>(
                                    value: idx,
                                    child: Text(
                                      "Set ${idx + 1}: In $inMHz MHz → Out $outMHz MHz",
                                      style: GoogleFonts.inter(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  );
                                }),
                                onChanged: (newIdx) {
                                  if (newIdx != null) {
                                    setState(() {
                                      _selectedFrequencyIndex = newIdx;
                                      _selectedReportId = null;
                                      _selectedReportIds.clear();
                                    });
                                  }
                                },
                              ),
                            ),
                          ),
                        ],
                      );
                    }
                    return const SizedBox.shrink();
                  }(),
                ],
              ),
            ),
            const Divider(height: 1),
            () {
              final details = _metadata?.converterDetails[_selectedResultConverter];
              final pairs = details?.frequencyMap ?? [];
              final FrequencyPair? activePair = (pairs.length > 1 && _selectedFrequencyIndex < pairs.length)
                  ? pairs[_selectedFrequencyIndex]
                  : null;
              final filteredHistory = _history.where((s) => _matchesSelectedFrequency(s, activePair)).toList();

              return Expanded(
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            "SESSIONS (${filteredHistory.length})",
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: Colors.grey.shade500,
                              letterSpacing: 1,
                            ),
                          ),
                          if (_selectedReportIds.isNotEmpty)
                            TextButton(
                              onPressed: () =>
                                  setState(() => _selectedReportIds.clear()),
                              child: const Text(
                                "Clear Selection",
                                style: TextStyle(fontSize: 11),
                              ),
                            )
                          else if (filteredHistory.isNotEmpty)
                            TextButton(
                              onPressed: () {
                                setState(() {
                                  _selectedReportIds.addAll(filteredHistory.map((s) => s.id));
                                });
                              },
                              child: const Text(
                                "Select All",
                                style: TextStyle(fontSize: 11),
                              ),
                            ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: _isLoadingHistory
                          ? const Center(child: CircularProgressIndicator())
                          : filteredHistory.isEmpty
                          ? Center(
                              child: Text(
                                "No history found for this frequency set",
                                style: TextStyle(color: Colors.grey.shade400, fontSize: 12),
                                textAlign: TextAlign.center,
                              ),
                            )
                          : ListView.builder(
                              itemCount: filteredHistory.length,
                              padding: const EdgeInsets.symmetric(horizontal: 12),
                              itemBuilder: (context, index) {
                                final session = filteredHistory[index];
                                return _buildSidebarSessionCard(session, theme);
                              },
                            ),
                    ),
                  ],
                ),
              );
            }(),
            if (_selectedReportIds.isNotEmpty)
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Colors.white,
                  border: Border(top: BorderSide(color: Colors.grey.shade200)),
                ),
                child: Column(
                  children: [
                    Text(
                      "${_selectedReportIds.length} sessions selected",
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 12),
                    ElevatedButton.icon(
                      onPressed: () => _handleGeneratePDF(),
                      icon: const Icon(Icons.picture_as_pdf),
                      label: const Text("GENERATE PDF"),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: theme.colorScheme.primary,
                        foregroundColor: Colors.white,
                        minimumSize: const Size(double.infinity, 54),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildModeTab({
    required String label,
    required IconData icon,
    required bool isActive,
    required VoidCallback onTap,
    required ThemeData theme,
  }) {
    return InkWell(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: isActive ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          boxShadow: isActive
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.05),
                    blurRadius: 4,
                    offset: const Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 16,
              color: isActive ? theme.colorScheme.primary : Colors.grey,
            ),
            const SizedBox(width: 8),
            Text(
              label,
              style: GoogleFonts.outfit(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: isActive ? theme.colorScheme.primary : Colors.grey,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSidebarDropdown({
    required String value,
    required List<String> items,
    required Function(String?) onChanged,
    required IconData icon,
    required ThemeData theme,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: Colors.grey.shade100,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: value,
          isExpanded: true,
          icon: const Icon(Icons.expand_more, size: 20),
          items: items
              .map(
                (e) => DropdownMenuItem(
                  value: e,
                  child: Text(
                    e,
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              )
              .toList(),
          onChanged: onChanged,
        ),
      ),
    );
  }

  Widget _buildSidebarSessionCard(UCDCResultEntry session, ThemeData theme) {
    final isSelected = _selectedReportIds.contains(session.id);
    final isViewing = _selectedReportId == session.id;

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        onTap: () => setState(() => _selectedReportId = session.id),
        borderRadius: BorderRadius.circular(12),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: isViewing
                ? theme.colorScheme.primary.withValues(alpha: 0.05)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isViewing
                  ? theme.colorScheme.primary.withValues(alpha: 0.2)
                  : Colors.transparent,
            ),
          ),
          child: Row(
            children: [
              Transform.scale(
                scale: 0.8,
                child: Checkbox(
                  value: isSelected,
                  onChanged: (val) {
                    setState(() {
                      if (val == true) {
                        _selectedReportIds.add(session.id);
                      } else {
                        _selectedReportIds.remove(session.id);
                      }
                    });
                  },
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      session.testType,
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        fontWeight: isViewing
                            ? FontWeight.bold
                            : FontWeight.w500,
                        color: isViewing
                            ? theme.colorScheme.primary
                            : Colors.black87,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      "${session.date} • ${session.time}",
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        color: Colors.grey.shade500,
                      ),
                    ),
                  ],
                ),
              ),
              if (isViewing)
                Icon(
                  Icons.arrow_forward_ios,
                  size: 12,
                  color: theme.colorScheme.primary,
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _handleGeneratePDF() async {
    if (_selectedReportIds.isEmpty) return;

    final selectedSessions = _history
        .where((s) => _selectedReportIds.contains(s.id))
        .toList();

    _addLog("Generating PDF for ${selectedSessions.length} sessions...");
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          "Generating PDF for ${selectedSessions.length} sessions...",
        ),
        behavior: SnackBarBehavior.floating,
        backgroundColor: Colors.blue.shade700,
      ),
    );

    try {
      final details = _metadata?.converterDetails[_selectedResultConverter];
      final pairs = details?.frequencyMap ?? [];
      final hasMultipleFreqs = pairs.length > 1;
      final FrequencyPair? activePair = (hasMultipleFreqs && _selectedFrequencyIndex < pairs.length)
          ? pairs[_selectedFrequencyIndex]
          : null;

      final serverService = Provider.of<ServerService>(context, listen: false);
      final request = UCDCResultRequest(
        name: _selectedResultConverter,
        dates: selectedSessions.map((s) => s.date).toList(),
        times: selectedSessions.map((s) => s.time).toList(),
        inputFrequency: activePair?.input.toDouble(),
        outputFrequency: activePair?.output.toDouble(),
      );

      final response = await serverService.generateUCDCPDF(request);
      if (response.ok) {
        final pdfData = base64Decode(response.message);
        final blob = web.Blob(
          [pdfData.toJS].toJS,
          web.BlobPropertyBag(type: 'application/pdf'),
        );
        final url = web.URL.createObjectURL(blob);
        final anchor = web.document.createElement('a') as web.HTMLAnchorElement;
        anchor.href = url;
        final stageTag = activePair != null
            ? '_Set${_selectedFrequencyIndex + 1}_${(activePair.input / 1e6).toStringAsFixed(0)}In_${(activePair.output / 1e6).toStringAsFixed(0)}Out'
            : '';
        anchor.download =
            'UCDC_Report_$_selectedResultConverter${stageTag}_${DateTime.now().millisecondsSinceEpoch}.pdf';
        
        // Append to DOM, click, and remove to guarantee download filename behavior
        web.document.body?.appendChild(anchor);
        anchor.click();
        anchor.remove();

        // Delay revocation to prevent browser from aborting the download
        Timer(const Duration(milliseconds: 200), () {
          web.URL.revokeObjectURL(url);
        });

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text("PDF generated and download started."),
              backgroundColor: Colors.green,
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text("Failed to generate PDF: ${response.message}"),
              backgroundColor: Colors.red,
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      }
    } catch (e) {
      _addLog("Error generating PDF: $e");
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text("Error: $e"),
            backgroundColor: Colors.red,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  Widget _buildReportView(ThemeData theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      "SESSION DETAILS",
                      style: GoogleFonts.outfit(
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                        color: const Color(0xFF1E293B),
                      ),
                    ),
                    () {
                      final details = _metadata?.converterDetails[_selectedResultConverter];
                      final pairs = details?.frequencyMap ?? [];
                      if (pairs.length > 1 && _selectedFrequencyIndex < pairs.length) {
                        final p = pairs[_selectedFrequencyIndex];
                        return Container(
                          margin: const EdgeInsets.only(left: 12),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.blue.shade50,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.blue.shade200),
                          ),
                          child: Text(
                            "Set ${_selectedFrequencyIndex + 1}: ${(p.input / 1e6).toStringAsFixed(1)} MHz → ${(p.output / 1e6).toStringAsFixed(1)} MHz",
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: Colors.blue.shade800,
                            ),
                          ),
                        );
                      }
                      return const SizedBox.shrink();
                    }(),
                  ],
                ),
                Text(
                  _selectedReportId != null
                      ? "Viewing results for session #$_selectedReportId"
                      : "Select a session from the sidebar to view details",
                  style: GoogleFonts.inter(
                    color: Colors.grey.shade600,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
            if (_selectedReportIds.isNotEmpty)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: theme.colorScheme.primary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: theme.colorScheme.primary.withValues(alpha: 0.2),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.check_circle_outline,
                      color: theme.colorScheme.primary,
                      size: 16,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      "${_selectedReportIds.length} SESSIONS SELECTED FOR PDF",
                      style: GoogleFonts.inter(
                        fontWeight: FontWeight.bold,
                        fontSize: 11,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
        const SizedBox(height: 24),
        if (_selectedReportId != null)
          _buildSessionDetails(theme)
        else
          SizedBox(
            height: 400,
            child: Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.analytics_outlined,
                    size: 64,
                    color: Colors.grey.shade200,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    "NO SESSION SELECTED",
                    style: GoogleFonts.outfit(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: Colors.grey.shade400,
                    ),
                  ),
                  Text(
                    "Choose a measurement session from the sidebar",
                    style: GoogleFonts.inter(color: Colors.grey.shade500),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildSessionDetails(ThemeData theme) {
    UCDCResultEntry? session;
    try {
      session = _history.firstWhere((s) => s.id == _selectedReportId);
    } catch (_) {
      return const SizedBox.shrink();
    }

    return ContentCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.analytics_outlined,
                color: theme.colorScheme.primary,
                size: 20,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  session.testType.toUpperCase(),
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: const Color(0xFF1E293B),
                    letterSpacing: 1,
                  ),
                ),
              ),
              if (session.date.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade100,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.grey.shade300),
                  ),
                  child: Text(
                    "${session.date} ${session.time}".trim(),
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Colors.grey.shade700,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 16),
          const Divider(height: 1),
          const SizedBox(height: 16),
          _buildDynamicResult(
            session.results,
            TestDefinition(
              session.testType,
              code: session.results.testCode,
              status: "COMPLETE",
            ),
            isDark: false,
          ),
        ],
      ),
    );
  }

  Widget _buildTopStat(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 9,
            fontWeight: FontWeight.w900,
            color: Colors.grey.shade400,
            letterSpacing: 1,
          ),
        ),
        Text(
          value,
          style: GoogleFonts.outfit(
            fontSize: 15,
            fontWeight: FontWeight.bold,
            color: const Color(0xFF0D47A1),
          ),
        ),
      ],
    );
  }

  Widget _buildInstructionBanner(ThemeData theme) {
    if (_ports.isEmpty || _selectedPortIndex >= _ports.length) {
      return const SizedBox.shrink();
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      decoration: BoxDecoration(
        color: _isPortConnected
            ? const Color(0xFFE8F5E9)
            : const Color(0xFFFFF9C4),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: (_isPortConnected ? Colors.green : Colors.orange).withValues(alpha: 
            0.3,
          ),
        ),
      ),
      child: Row(
        children: [
          Icon(
            _isPortConnected ? Icons.check_circle : Icons.info_outline,
            color: _isPortConnected ? Colors.green : Colors.orange,
            size: 20,
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              _ports[_selectedPortIndex].instruction,
              style: GoogleFonts.inter(
                fontWeight: FontWeight.w600,
                color: _isPortConnected
                    ? Colors.green.shade900
                    : Colors.orange.shade900,
                fontSize: 13,
              ),
            ),
          ),
          TextButton.icon(
            onPressed: () => setState(() => _isPortConnected = true),
            icon: Icon(
              _isPortConnected ? Icons.verified : Icons.check,
              size: 14,
            ),
            label: Text(
              _isPortConnected ? "VERIFIED" : "CONNECTED",
              style: const TextStyle(fontSize: 12),
            ),
            style: TextButton.styleFrom(
              foregroundColor: _isPortConnected
                  ? Colors.green.shade900
                  : Colors.orange.shade900,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildConfigurationView(ThemeData theme) {
    return Column(
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Device Configuration Card
            Expanded(
              flex: 3,
              child: ContentCard(
                child: Column(
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.developer_board,
                          color: theme.colorScheme.primary,
                        ),
                        const SizedBox(width: 12),
                        Text(
                          "DEVICE CONFIGURATION",
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            fontWeight: FontWeight.w900,
                            color: Colors.grey.shade500,
                            letterSpacing: 1.2,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: _buildDropdown(
                            "Converter Model",
                            _selectedConverter,
                            _converters,
                            (v) {
                              setState(() {
                                _selectedConverter = v!;
                                _selectedReportId = null;
                                _history = [];
                                _selectedLossTab = 0;
                              });
                              _updateDBParams();
                              _fetchHistory();
                            },
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: _buildDropdown(
                            "Device Profile",
                            _selectedDeviceProfile,
                            _deviceProfiles,
                            (v) {
                              setState(() => _selectedDeviceProfile = v!);
                              _updateDBParams();
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: _buildDropdown(
                            "External SG for LO",
                            _selectedExternalSG,
                            _externalSGs,
                            (v) => setState(() => _selectedExternalSG = v!),
                          ),
                        ),
                        const SizedBox(width: 16),
                        const Spacer(),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: _buildTextField(
                            label: "Nominal Input Power (dBm)",
                            controller: _inputPowerController,
                            icon: Icons.speed,
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: _buildTextField(
                            label: "Step Size for Gain (dB)",
                            controller: _stepSizeController,
                            icon: Icons.linear_scale,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 24),
            // Database Driven Parameters (Read Only)
            Expanded(
              flex: 2,
              child: ContentCard(
                child: Column(
                  children: [
                    Row(
                      children: [
                        Icon(Icons.storage, color: theme.colorScheme.primary),
                        const SizedBox(width: 12),
                        Text(
                          "DATABASE PARAMETERS",
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            fontWeight: FontWeight.w900,
                            color: Colors.grey.shade500,
                            letterSpacing: 1.2,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    _buildInfoRow(Icons.analytics_outlined, "SA Name", _saName),
                    const Divider(height: 24),
                    _buildInfoRow(
                      Icons.settings_input_antenna,
                      "SG Name",
                      _sgName,
                    ),
                    const Divider(height: 24),
                    _buildInfoRow(Icons.login, "Input Freq", _dbInputFreq),
                    const SizedBox(height: 12),
                    _buildInfoRow(Icons.logout, "Output Freq", _dbOutputFreq),
                    const SizedBox(height: 12),
                    _buildInfoRow(Icons.vibration, "LO Frequency", _dbLOFreq),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 24),
        // Loss Table Card with Frequency Pair Tabs
        _buildCableLossCalibrationCard(theme),
        const SizedBox(height: 24),
        const SizedBox(height: 24),
        // Spectrum Settings Card (GTx Style)
        ContentCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.analytics, color: theme.colorScheme.primary),
                  const SizedBox(width: 12),
                  Text(
                    "SPECTRUM SETTINGS",
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.w900,
                      color: Colors.grey.shade500,
                      letterSpacing: 1.2,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              _buildSpectrumTabs(theme),
            ],
          ),
        ),
        const SizedBox(height: 48),
      ],
    );
  }

  Widget _buildSpectrumTabs(ThemeData theme) {
    return Column(
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: List.generate(_spectrumTabs.length, (index) {
              final isSelected = _selectedSpectrumTab == index;
              return Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(_spectrumTabs[index]),
                  selected: isSelected,
                  onSelected: (val) =>
                      setState(() => _selectedSpectrumTab = index),
                  selectedColor: theme.colorScheme.primary.withValues(alpha: 0.1),
                  labelStyle: TextStyle(
                    color: isSelected
                        ? theme.colorScheme.primary
                        : Colors.grey.shade600,
                    fontWeight: isSelected
                        ? FontWeight.bold
                        : FontWeight.normal,
                    fontSize: 12,
                  ),
                ),
              );
            }),
          ),
        ),
        const SizedBox(height: 24),
        Row(
          children: [
            Expanded(
              child: _buildTextField(
                label: "Span (Hz)",
                controller: _selectedSpectrumTab == 0
                    ? _powerSpanController
                    : _selectedSpectrumTab == 1
                    ? _freqSpanController
                    : _selectedSpectrumTab == 2
                    ? _inBandSpanController
                    : _outBandSpanController,
                icon: Icons.unfold_more,
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: _buildTextField(
                label: "RBW (Hz)",
                controller: _selectedSpectrumTab == 0
                    ? _powerRBWController
                    : _selectedSpectrumTab == 1
                    ? _freqRBWController
                    : _selectedSpectrumTab == 2
                    ? _inBandRBWController
                    : _outBandRBWController,
                icon: Icons.grid_view,
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: _buildTextField(
                label: "VBW (Hz)",
                controller: _selectedSpectrumTab == 0
                    ? _powerVBWController
                    : _selectedSpectrumTab == 1
                    ? _freqVBWController
                    : _selectedSpectrumTab == 2
                    ? _inBandVBWController
                    : _outBandVBWController,
                icon: Icons.blur_on,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildCableLossCalibrationCard(ThemeData theme) {
    final pairs = _getCurrentFrequencyPairs();
    final lossControllers = _getLossControllersForSelectedConverter();
    final safeLossTab = (_selectedLossTab < lossControllers.length) ? _selectedLossTab : 0;
    final currentCtrl = lossControllers[safeLossTab];
    final converterDetails = _metadata?.converterDetails[_selectedConverter];
    final sf = (converterDetails?.stageFactor == null || converterDetails!.stageFactor <= 0) ? 1 : converterDetails.stageFactor;

    final currentPair = (safeLossTab < pairs.length) ? pairs[safeLossTab] : null;
    final inFreqMHz = currentPair != null ? (currentPair.input / 1e6).toStringAsFixed(1) : "-";
    final outFreqMHz = currentPair != null ? (currentPair.output / 1e6).toStringAsFixed(1) : "-";
    final loFreqMHz = currentPair != null
        ? (((currentPair.input - currentPair.output).abs() / sf) / 1e6).toStringAsFixed(1)
        : "-";

    return ContentCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.grid_on, color: theme.colorScheme.primary),
              const SizedBox(width: 12),
              Text(
                "CABLE LOSS CALIBRATION (dB)",
                style: GoogleFonts.inter(
                  fontSize: 11,
                  fontWeight: FontWeight.w900,
                  color: Colors.grey.shade500,
                  letterSpacing: 1.2,
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: currentCtrl.isComplete
                      ? Colors.green.shade50
                      : Colors.orange.shade50,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: currentCtrl.isComplete
                        ? Colors.green.shade300
                        : Colors.orange.shade300,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      currentCtrl.isComplete
                          ? Icons.check_circle_outline
                          : Icons.pending_outlined,
                      size: 13,
                      color: currentCtrl.isComplete
                          ? Colors.green.shade700
                          : Colors.orange.shade800,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      currentCtrl.isComplete
                          ? "Losses Configured"
                          : "Losses Required",
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: currentCtrl.isComplete
                            ? Colors.green.shade700
                            : Colors.orange.shade800,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          // Frequency Pair Tabs
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: List.generate(pairs.length, (index) {
                final isSelected = _selectedLossTab == index;
                final pair = pairs[index];
                final inMHz = (pair.input / 1e6).toStringAsFixed(1);
                final outMHz = (pair.output / 1e6).toStringAsFixed(1);
                final isComplete = (index < lossControllers.length) && lossControllers[index].isComplete;

                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    avatar: Icon(
                      isComplete ? Icons.check_circle : Icons.radio_button_unchecked,
                      size: 16,
                      color: isComplete
                          ? (isSelected ? theme.colorScheme.primary : Colors.green.shade600)
                          : (isSelected ? Colors.amber.shade800 : Colors.grey.shade400),
                    ),
                    label: Text(
                      pairs.length > 1
                          ? "Pair ${index + 1}: $inMHz → $outMHz MHz"
                          : "$inMHz → $outMHz MHz",
                    ),
                    selected: isSelected,
                    onSelected: (val) {
                      setState(() => _selectedLossTab = index);
                    },
                    selectedColor: theme.colorScheme.primary.withValues(alpha: 0.12),
                    labelStyle: TextStyle(
                      color: isSelected
                          ? theme.colorScheme.primary
                          : Colors.grey.shade700,
                      fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                      fontSize: 12,
                    ),
                  ),
                );
              }),
            ),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.grey.shade50,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: Colors.grey.shade200),
            ),
            child: Row(
              children: [
                Icon(Icons.info_outline, size: 15, color: Colors.grey.shade600),
                const SizedBox(width: 8),
                Text(
                  "Pair ${safeLossTab + 1} Target: In = $inFreqMHz MHz | Out = $outFreqMHz MHz | LO = $loFreqMHz MHz",
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Colors.grey.shade700,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Table(
            columnWidths: const {0: FlexColumnWidth(1.5)},
            children: [
              _buildTableRow([
                'Cable',
                'At Input Freq ($inFreqMHz MHz)',
                'At Output Freq ($outFreqMHz MHz)',
                'At LO Freq ($loFreqMHz MHz)',
              ], isHeader: true),
              _buildEditableLossRow(
                'Input Cable',
                currentCtrl.inputCableIn,
                null,
                null,
              ),
              _buildEditableLossRow(
                'Output Cable',
                currentCtrl.outputCableIn,
                currentCtrl.outputCableOut,
                currentCtrl.outputCableLO,
              ),
              _buildEditableLossRow(
                'Ext LO Cable',
                null,
                null,
                currentCtrl.extLOCableLO,
              ),
            ],
          ),
        ],
      ),
    );
  }

  TableRow _buildEditableLossRow(
    String cable,
    TextEditingController? c1,
    TextEditingController? c2,
    TextEditingController? c3,
  ) {
    return TableRow(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Text(
            cable,
            style: const TextStyle(fontWeight: FontWeight.w500),
          ),
        ),
        _buildLossInput(c1),
        _buildLossInput(c2),
        _buildLossInput(c3),
      ],
    );
  }

  Widget _buildLossInput(TextEditingController? controller) {
    if (controller == null) {
      return const Center(
        child: Text("NA", style: TextStyle(color: Colors.grey, fontSize: 12)),
      );
    }
    return Padding(
      padding: const EdgeInsets.all(4.0),
      child: TextFormField(
        controller: controller,
        textAlign: TextAlign.center,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        onChanged: (_) => setState(() {}),
        style: const TextStyle(fontSize: 13),
        decoration: InputDecoration(
          isDense: true,
          hintText: "Enter dB",
          hintStyle: TextStyle(fontSize: 11, color: Colors.grey.shade400),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(6),
          ),
          contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        ),
      ),
    );
  }

  Widget _buildMeasurementView(ThemeData theme) {
    if (_ports.isEmpty) {
      return const Center(child: Padding(
        padding: EdgeInsets.all(32.0),
        child: CircularProgressIndicator(),
      ));
    }
    final activePort = _ports[_selectedPortIndex < _ports.length ? _selectedPortIndex : 0];

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Left Column: Test Selection & Logs
        Expanded(
          flex: 1,
          child: Column(
            children: [
              ContentCard(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.checklist, color: theme.colorScheme.primary),
                        const SizedBox(width: 12),
                        Text(
                          "TEST SELECTION",
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            fontWeight: FontWeight.w900,
                            color: Colors.grey.shade500,
                            letterSpacing: 1.2,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 250),
                      child: ListView(
                        shrinkWrap: true,
                        children: activePort.tests
                            .map(
                              (test) => CheckboxListTile(
                                title: Text(
                                  test.name,
                                  style: GoogleFonts.inter(fontSize: 13),
                                ),
                                value: test.isSelected,
                                onChanged: _isMeasuring
                                    ? null
                                    : (v) =>
                                          setState(() => test.isSelected = v!),
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                controlAffinity:
                                    ListTileControlAffinity.leading,
                              ),
                            )
                            .toList(),
                      ),
                    ),
                    const SizedBox(height: 16),
                    ElevatedButton.icon(
                      onPressed: _isMeasuring ? _abortBatch : (context.watch<ServerService>().isRemoteOperationActive ? null : _runBatch),
                      icon: Icon(
                        _isMeasuring
                            ? Icons.stop_circle_outlined
                            : Icons.play_arrow,
                      ),
                      label: Text(
                        _isMeasuring ? "ABORT BATCH" : "RUN SELECTED TESTS",
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _isMeasuring
                            ? Colors.red
                            : theme.colorScheme.primary,
                        minimumSize: const Size(double.infinity, 52),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                height: 300,
                child: ContentCard(
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.terminal,
                            color: theme.colorScheme.primary,
                          ),
                          const SizedBox(width: 12),
                          Text(
                            "STATUS LOG",
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              fontWeight: FontWeight.w900,
                              color: Colors.grey.shade500,
                              letterSpacing: 1.2,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Expanded(
                        child: ListView.builder(
                          itemCount: _logs.length,
                          itemBuilder: (context, index) {
                            final log = _logs[index];
                            final isError = log.contains("ERROR");
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: Text(
                                log,
                                style: GoogleFonts.robotoMono(
                                  fontSize: 10,
                                  color: isError ? Colors.redAccent : Colors.grey.shade600,
                                  fontWeight: isError ? FontWeight.bold : FontWeight.normal,
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 24),
        // Right Column: Progress & Results
        Expanded(
          flex: 2,
          child: Column(
            children: [
              if (_isMeasuring)
                Container(
                  padding: const EdgeInsets.all(16),
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            "Batch Progress",
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                          Text("${(_progress * 100).toInt()}%"),
                        ],
                      ),
                      const SizedBox(height: 8),
                      LinearProgressIndicator(
                        value: _progress,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ],
                  ),
                ),
              Column(
                children: activePort.tests
                    .where((t) => t.status != "PENDING")
                    .toList()
                    .reversed
                    .map((test) => _buildResultCard(test, theme))
                    .toList(),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // --- Helper Methods ---

  Widget _buildResultCard(TestDefinition test, ThemeData theme) {
    // Try to find result by code first, then by name
    final result = _mockResults[test.code] ?? _mockResults[test.name];

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: const Color(0xFF1A1C1E),
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.1),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            child: Row(
              children: [
                Icon(
                  Icons.analytics_outlined,
                  color: Colors.blue.shade300,
                  size: 18,
                ),
                const SizedBox(width: 12),
                Text(
                  test.name.toUpperCase(),
                  style: GoogleFonts.inter(
                    color: Colors.white.withValues(alpha: 0.6),
                    fontSize: 11,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.2,
                  ),
                ),
                const Spacer(),
                if (test.status == "MEASURING")
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else
                  const Icon(Icons.check_circle, color: Colors.green, size: 16),
              ],
            ),
          ),
          const Divider(color: Colors.white10, height: 1),
          Padding(
            padding: const EdgeInsets.all(24),
            child: _buildDynamicResult(result, test, isDark: true),
          ),
        ],
      ),
    );
  }

  Widget _buildDynamicResult(dynamic result, TestDefinition test, {bool isDark = false}) {
    if (test.status == "MEASURING" && result == null) {
      return Text(
        "Measuring...",
        style: GoogleFonts.robotoMono(
          fontSize: 18,
          color: isDark ? Colors.blue.shade300 : const Color(0xFF0284C7),
        ),
      );
    }

    if (result is! ConvertorResults) {
      return Text(
        result?.toString() ?? "Awaiting Data...",
        style: GoogleFonts.robotoMono(
          fontSize: 18,
          fontWeight: FontWeight.bold,
          color: isDark ? Colors.blue.shade300 : const Color(0xFF0284C7),
        ),
      );
    }

    final res = result;
    List<Widget> children = [];

    if (res.gainResults && res.gainResultValue != null) {
      children.add(_buildGainResultTable(res.gainResultValue!, isDark: isDark));
    }
    if (res.frequencyResults && res.frequencyResultValue != null) {
      if (children.isNotEmpty) children.add(const SizedBox(height: 16));
      children.add(_buildFrequencyResult(res.frequencyResultValue!, isDark: isDark));
    }
    if (res.harmonicsResults && res.harmonicResultValue != null) {
      if (children.isNotEmpty) children.add(const SizedBox(height: 16));
      children.add(_buildHarmonicResult(res.harmonicResultValue!, isDark: isDark));
    }
    if (res.spuriousResults && res.spuriousResultValue != null) {
      if (children.isNotEmpty) children.add(const SizedBox(height: 16));
      children.add(_buildSpuriousResult(res.spuriousResultValue!, isDark: isDark));
    }
    if (res.powerOrLeakageResults && res.powerOrLeakageResultValue != null) {
      if (children.isNotEmpty) children.add(const SizedBox(height: 16));
      children.add(_buildPowerOrLeakageResult(res.powerOrLeakageResultValue!, isDark: isDark));
    }
    if (res.phaseNoiseResults && res.phaseNoiseResultValue != null) {
      if (children.isNotEmpty) children.add(const SizedBox(height: 16));
      children.add(_buildPhaseNoiseResult(res.phaseNoiseResultValue!, isDark: isDark));
    }
    if (res.powerMatchingResults && res.powerMatchingResultValue != null) {
      if (children.isNotEmpty) children.add(const SizedBox(height: 16));
      children.add(_buildPowerMatchingResult(res.powerMatchingResultValue!, isDark: isDark));
    }

    if (children.isEmpty) {
      return Text(
        "Result received: ${res.testName}",
        style: GoogleFonts.robotoMono(
          fontSize: 16,
          color: isDark ? Colors.blue.shade300 : const Color(0xFF0284C7),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }

  Widget _buildFrequencyResult(FrequencyResults res, {bool isDark = false}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _resultRow(
          "Expected Freq",
          "${(res.expectedFrequency / 1e6).toStringAsFixed(6)} MHz",
          isDark: isDark,
        ),
        _resultRow(
          "Measured Freq",
          "${(res.measuredFrequency / 1e6).toStringAsFixed(6)} MHz",
          isDark: isDark,
        ),
        _resultRow(
          "Deviation",
          "${(res.deviation / 1e3).toStringAsFixed(3)} kHz",
          isError: res.deviation > 1000,
          isDark: isDark,
        ),
      ],
    );
  }

  Widget _buildPowerOrLeakageResult(PowerOrLeakageResults res, {bool isDark = false}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _resultRow(
          "Frequency",
          "${(res.frequency / 1e6).toStringAsFixed(2)} MHz",
          isDark: isDark,
        ),
        _resultRow(
          "Measured Power",
          "${res.power.toStringAsFixed(2)} dBm",
          isDark: isDark,
        ),
      ],
    );
  }

  Widget _resultRow(String label, String value, {bool isError = false, bool isDark = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: GoogleFonts.inter(
              color: isDark ? Colors.white70 : const Color(0xFF475569),
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          Text(
            value,
            style: GoogleFonts.robotoMono(
              color: isError
                  ? (isDark ? Colors.red.shade300 : Colors.red.shade700)
                  : (isDark ? Colors.blue.shade300 : const Color(0xFF0284C7)),
              fontWeight: FontWeight.bold,
              fontSize: 16,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHarmonicResult(HarmonicResults res, {bool isDark = false}) {
    return Table(
      children: [
        TableRow(
          children: [
            _tableHeader("Harmonic", isDark: isDark),
            _tableHeader("Frequency", isDark: isDark),
            _tableHeader("Level (dBc)", isDark: isDark),
          ],
        ),
        for (int i = 0; i < res.harmonicNo.length; i++)
          TableRow(
            children: [
              _tableCell("${res.harmonicNo[i]}", isDark: isDark),
              _tableCell(
                "${(double.parse(res.harmonicFrequency[i]) / 1e6).toStringAsFixed(2)} MHz",
                isDark: isDark,
              ),
              _tableCell(res.carrierLevel[i], isDark: isDark),
            ],
          ),
      ],
    );
  }

  Widget _buildSpuriousResult(SpuriousResults res, {bool isDark = false}) {
    return Table(
      children: [
        TableRow(
          children: [
            _tableHeader("Frequency", isDark: isDark),
            _tableHeader("Level (dBm)", isDark: isDark),
            _tableHeader("dBC", isDark: isDark),
          ],
        ),
        for (int i = 0; i < res.frequency.length; i++)
          TableRow(
            children: [
              _tableCell(
                res.frequency[i] == "NIL"
                    ? "NIL"
                    : "${(double.parse(res.frequency[i]) / 1e6).toStringAsFixed(2)} MHz",
                isDark: isDark,
              ),
              _tableCell(res.measuredPowerdBm[i], isDark: isDark),
              _tableCell(res.spuriousLeveldBC[i], isDark: isDark),
            ],
          ),
      ],
    );
  }

  Widget _buildPhaseNoiseResult(PhaseNoiseResults res, {bool isDark = false}) {
    return Column(
      children: [
        for (int i = 0; i < res.frequency.length; i++)
          _resultRow(
            "Offset ${res.frequency[i]}",
            "${res.phaseNoise[i]} dBc/Hz",
            isDark: isDark,
          ),
      ],
    );
  }

  Widget _buildPowerMatchingResult(PowerMatchingResults res, {bool isDark = false}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _resultRow(
          "Internal LO Power",
          "${res.internalLOPowerMeasured.toStringAsFixed(2)} dBm",
          isDark: isDark,
        ),
        _resultRow(
          "External LO Power",
          "${res.externalLOPowerMeasured.toStringAsFixed(2)} dBm",
          isDark: isDark,
        ),
        _resultRow(
          "Selected SG Power",
          "${res.externalSGPowerSet.toStringAsFixed(2)} dBm",
          isDark: isDark,
        ),
      ],
    );
  }

  Widget _buildGainResultTable(GainResults res, {bool isDark = false}) {
    return Table(
      children: [
        TableRow(
          children: [
            _tableHeader("In Power (dBm)", isDark: isDark),
            _tableHeader("Out Power (dBm)", isDark: isDark),
            _tableHeader("Gain (dB)", isDark: isDark),
          ],
        ),
        for (int i = 0; i < res.setPower.length; i++)
          TableRow(
            children: [
              _tableCell(res.setPower[i].toStringAsFixed(2), isDark: isDark),
              _tableCell(res.outputPower[i].toStringAsFixed(2), isDark: isDark),
              _tableCell(
                res.gain[i].toStringAsFixed(2),
                isBold: true,
                color: isDark ? Colors.blue.shade300 : const Color(0xFF0284C7),
              ),
            ],
          ),
        TableRow(
          children: [
            _tableCell("AVERAGE", isBold: true, isDark: isDark),
            _tableCell("", isDark: isDark),
            _tableCell(
              res.averageGain.toStringAsFixed(2),
              isBold: true,
              color: isDark ? Colors.green.shade400 : Colors.green.shade700,
            ),
          ],
        ),
      ],
    );
  }

  Widget _tableHeader(String text, {bool isDark = false}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Text(
      text,
      style: TextStyle(
        color: isDark ? Colors.white54 : const Color(0xFF64748B),
        fontSize: 10,
        fontWeight: FontWeight.bold,
      ),
    ),
  );

  Widget _tableCell(
    String text, {
    bool isBold = false,
    bool isDark = false,
    Color? color,
  }) {
    final cellColor = color ?? (isDark ? Colors.white70 : const Color(0xFF1E293B));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Text(
        text,
        style: GoogleFonts.robotoMono(
          color: cellColor,
          fontSize: 13,
          fontWeight: isBold ? FontWeight.bold : FontWeight.normal,
        ),
      ),
    );
  }

  Widget _buildTextField({
    required String label,
    required TextEditingController controller,
    required IconData icon,
  }) {
    return TextFormField(
      controller: controller,
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: Icon(icon, size: 18),
        border: const OutlineInputBorder(),
        floatingLabelBehavior: FloatingLabelBehavior.always,
      ),
    );
  }

  Widget _buildDropdown(
    String label,
    String value,
    List<String> items,
    Function(String?) onChanged,
  ) {
    return DropdownButtonFormField<String>(
      initialValue: value,
      items: items
          .map((e) => DropdownMenuItem(value: e, child: Text(e)))
          .toList(),
      onChanged: onChanged,
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
        floatingLabelBehavior: FloatingLabelBehavior.always,
      ),
    );
  }

  TableRow _buildTableRow(List<String> cells, {bool isHeader = false}) {
    return TableRow(
      children: cells
          .map(
            (cell) => Padding(
              padding: const EdgeInsets.all(12.0),
              child: Text(
                cell,
                style: GoogleFonts.inter(
                  fontWeight: isHeader ? FontWeight.bold : FontWeight.normal,
                  color: isHeader ? Colors.black : Colors.grey.shade700,
                  fontSize: 12,
                ),
              ),
            ),
          )
          .toList(),
    );
  }

  Widget _buildInfoRow(IconData icon, String label, String value) {
    return Row(
      children: [
        Icon(icon, size: 16, color: Colors.blue.shade700.withValues(alpha: 0.6)),
        const SizedBox(width: 12),
        Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 12,
            color: Colors.grey.shade600,
            fontWeight: FontWeight.w500,
          ),
        ),
        const Spacer(),
        Text(
          value,
          style: GoogleFonts.robotoMono(
            fontSize: 13,
            color: Colors.blue.shade900,
            fontWeight: FontWeight.bold,
          ),
        ),
      ],
    );
  }

  Widget _buildHelpTrigger(ThemeData theme) {
    return InkWell(
      onTap: () => setState(() => _isHelpOpen = !_isHelpOpen),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: _isHelpOpen
              ? theme.colorScheme.primary
              : theme.colorScheme.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: _isHelpOpen
                ? theme.colorScheme.primary
                : theme.colorScheme.primary.withValues(alpha: 0.2),
          ),
        ),
        child: Icon(
          Icons.help_outline,
          color: _isHelpOpen ? Colors.white : theme.colorScheme.primary,
          size: 24,
        ),
      ),
    );
  }

  Widget _buildHelpPanel(ThemeData theme) {
    return Container(
      width: 450,
      decoration: BoxDecoration(
        color: Colors.white,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.1),
            blurRadius: 30,
            offset: const Offset(-10, 0),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 40, 24, 24),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Converter Help',
                  style: GoogleFonts.outfit(
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                    color: theme.colorScheme.primary,
                  ),
                ),
                IconButton(
                  onPressed: () => setState(() => _isHelpOpen = false),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(24),
              children: [
                _buildHelpItem(
                  theme,
                  'Sequential Testing',
                  'Testing is performed port-by-port. Each port (Input, Output, LO Monitor, etc.) has a specific set '
                      'of assigned tests like Gain, Spurious, or Phase Noise.',
                ),
                const SizedBox(height: 24),
                _buildHelpItem(
                  theme,
                  'Port Connection',
                  'Before running a batch, follow the instruction in the top banner. Once the hardware is connected, '
                      'click "CONNECTED" to enable the "RUN BATCH" action.',
                ),
                const SizedBox(height: 24),
                _buildHelpItem(
                  theme,
                  'Reference LO',
                  'Select the external Signal Generator to be used for the Local Oscillator (LO) reference.',
                ),
                const SizedBox(height: 24),
                _buildHelpItem(
                  theme,
                  'Spectrum Automation',
                  'PRISM automatically configures Span, RBW, and VBW on the Spectrum Analyzer based on the '
                      'parameters defined in the Spectrum Settings tab.',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHelpItem(ThemeData theme, String title, String content) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: GoogleFonts.inter(fontWeight: FontWeight.bold, fontSize: 16),
        ),
        const SizedBox(height: 8),
        Text(
          content,
          style: GoogleFonts.inter(
            height: 1.6,
            fontSize: 14,
            color: Colors.grey.shade600,
          ),
        ),
      ],
    );
  }

  Widget _buildConnectionOverlay(ThemeData theme) {
    if (_ports.isEmpty) return const SizedBox.shrink();
    final activePort = _ports[_selectedPortIndex];
    final isInputPort = activePort.name == "Input Port";
    final inputPort = _ports.firstWhere(
      (p) => p.name == "Input Port",
      orElse: () => _ports.first,
    );

    return ContentCard(
      color: theme.colorScheme.primaryContainer.withValues(alpha: 0.4),
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Connection Guide: ${activePort.name}',
                style: GoogleFonts.outfit(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: theme.colorScheme.onPrimaryContainer,
                ),
              ),
              IconButton(
                onPressed: () => setState(() => _showConnectionDiagram = false),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            activePort.instruction,
            style: TextStyle(
              fontSize: 13,
              color: theme.colorScheme.onPrimaryContainer.withValues(alpha: 0.8),
            ),
          ),
          const SizedBox(height: 16),
          AspectRatio(
            aspectRatio: 3 / 1,
            child: InstrumentConnectionDiagram(
              type: isInputPort
                  ? DiagramType.converterSimple
                  : DiagramType.converterComplex,
              tsmOutputName: activePort.name,
              inputPortName: inputPort.name,
              outputPortName: activePort.name,
            ),
          ),
        ],
      ),
    );
  }
}

class PortConfig {
  String name;
  final IconData icon;
  String instruction;
  final List<TestDefinition> tests;
  PortConfig({
    required this.name,
    required this.icon,
    required this.instruction,
    required this.tests,
  });
}

class TestDefinition {
  final String name;
  final String code;
  bool isSelected;
  String status;
  TestDefinition(
    this.name, {
    required this.code,
    this.isSelected = false,
    this.status = "PENDING",
  });
}
