import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:prism_client/widgets/content_card.dart';
import 'package:prism_client/widgets/screen_header.dart';
import '../services/server_service.dart';
import 'package:prism_client/widgets/instrument_connection_diagram.dart';
import 'dart:convert';
import 'dart:js_interop';
import 'package:web/web.dart' as web;

class TSMInternalPathLossScreen extends StatefulWidget {
  final bool isActive;
  const TSMInternalPathLossScreen({super.key, this.isActive = true});

  @override
  State<TSMInternalPathLossScreen> createState() =>
      _TSMInternalPathLossScreenState();
}

class _TSMInternalPathLossScreenState extends State<TSMInternalPathLossScreen> {
  @override
  void didUpdateWidget(TSMInternalPathLossScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isActive && !widget.isActive) {
      final serverService = Provider.of<ServerService>(context, listen: false);
      serverService.closeTSMInternalLoss();
    }
  }

  // State Variables
  String _selectedProfile = "";
  String _selectedChannel = "A";
  String _selectedInput = "";
  String? _selectedOutputPort;

  // Dependency State (from Server)
  bool _isPmReferenced = false;
  bool _isCableMeasured = false;
  InternalLossPMOrCableEntry? _pmEntry;
  InternalLossPMOrCableEntry? _cableEntry;
  List<String> _profiles = [];
  List<InternalLossEntry> _allPaths = [];
  List<String> _uniqueInputPorts = [];
  List<InternalLossEntry> _availableOutputPaths = [];

  bool _isMeasuring = false;
  bool _isLoading = true;
  String _measuringStatus = '';
  bool _showConnections = false;
  bool _isHelpOpen = false;
  int _guideStep = 0; // 0: PM Offset, 1: Cable Loss, 2: Internal Path

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _fetchMetadata();
    });
  }

  void _fetchMetadata() {
    setState(() => _isLoading = true);
    final serverService = Provider.of<ServerService>(context, listen: false);
    final metadata = serverService.status.bootstrapData?.tsmInternalLossData;

    if (metadata != null) {
      debugPrint('TSMInternalPathLossScreen: Using Bootstrapped Metadata');
      setState(() {
        _profiles = metadata.deviceProfiles;
        if (_profiles.isNotEmpty && _selectedProfile.isEmpty) {
          _selectedProfile = _profiles.first;
        }

        _isPmReferenced = metadata.measuredLoss.pm.measured;
        _isCableMeasured = metadata.measuredLoss.cable.measured;
        _pmEntry = metadata.measuredLoss.pm;
        _cableEntry = metadata.measuredLoss.cable;

        _allPaths = metadata.measuredLoss.paths;
        _uniqueInputPorts = _allPaths.map((e) => e.inputPort).toSet().toList()
          ..sort();

        if (_uniqueInputPorts.isNotEmpty && _selectedInput.isEmpty) {
          _selectedInput = _uniqueInputPorts.first;
          _updateAvailableOutputPaths();
        } else if (_selectedInput.isNotEmpty) {
          _updateAvailableOutputPaths();
        }

        _isLoading = false;
      });
    } else {
      debugPrint('TSMInternalPathLossScreen: Bootstrapped Metadata NOT FOUND');
      setState(() => _isLoading = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text("Failed to fetch metadata"),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  void _updateAvailableOutputPaths() {
    _availableOutputPaths = _allPaths
        .where((e) => e.inputPort == _selectedInput)
        .toList();
    if (_availableOutputPaths.isNotEmpty) {
      if (_selectedOutputPort == null ||
          !_availableOutputPaths.any(
            (e) => e.outputPort == _selectedOutputPort,
          )) {
        _selectedOutputPort = _availableOutputPaths.first.outputPort;
      }
    } else {
      _selectedOutputPort = null;
    }
  }

  @override
  void dispose() {
    final serverService = Provider.of<ServerService>(context, listen: false);
    serverService.closeTSMInternalLoss();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    if (_isLoading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    return Scaffold(
      body: Column(
        children: [
          ScreenHeader(
            title: 'TSM Internal Path Loss',
            subtitle: 'Measure internal path loss for TSM',
            icon: Icons.settings_ethernet,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton.filledTonal(
                  onPressed: () async {
                    final confirm = await showDialog<bool>(
                      context: context,
                      builder: (context) => AlertDialog(
                        title: const Text('Confirm Regeneration'),
                        content: const Text(
                          'Are you sure you want to regenerate the table?\n\n'
                          'This will remove all current measurements and you will have to start from the beginning.',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(context, false),
                            child: const Text('Cancel'),
                          ),
                          TextButton(
                            onPressed: () => Navigator.pop(context, true),
                            style: TextButton.styleFrom(
                              foregroundColor: Colors.red,
                            ),
                            child: const Text('Regenerate'),
                          ),
                        ],
                      ),
                    );

                    if (confirm != true) return;
                    if (!context.mounted) return;

                    setState(() => _isLoading = true);
                    final server = context.read<ServerService>();
                    final ack = await server.createNewTSMTable();
                    if (!context.mounted) return;
                    
                    if (ack != null && ack.ok) {
                      await server.fetchBootstrapData();
                      if (!context.mounted) return;
                      _fetchMetadata();
                    } else {
                      setState(() => _isLoading = false);
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            ack?.message ?? "Failed to regenerate table",
                          ),
                          backgroundColor: Colors.red,
                        ),
                      );
                    }
                  },
                  icon: const Icon(Icons.refresh),
                  tooltip: 'Regenerate & Reload Table',
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  onPressed: () =>
                      setState(() => _showConnections = !_showConnections),
                  icon: Icon(_showConnections ? Icons.hub : Icons.hub_outlined),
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
                SingleChildScrollView(
                  padding: const EdgeInsets.all(24.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_showConnections) _buildConnectionsOverlay(theme),
                      _buildTopStatusCards(theme),
                      const SizedBox(height: 24),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(flex: 2, child: _buildConfigCard(theme)),
                          const SizedBox(width: 24),
                          Expanded(
                            flex: 3,
                            child: _buildLatestResultCard(theme),
                          ),
                        ],
                      ),
                      const SizedBox(height: 32),
                      _buildHistorySection(theme),
                    ],
                  ),
                ),
                if (_isMeasuring) _buildMeasuringOverlay(theme),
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

  Widget _buildTopStatusCards(ThemeData theme) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1. Power Meter Card
        _buildStatusCard(
          theme,
          title: 'Step 1: PM Offset',
          value: _isPmReferenced ? 'Measured' : 'Zeroing Required',
          icon: Icons.speed,
          color: _isPmReferenced ? Colors.green : Colors.orange,
          details: _buildFreqLossDetails(_pmEntry, theme),
          action: ElevatedButton.icon(
            onPressed: context.watch<ServerService>().isRemoteOperationActive ? null : () => _startMeasurement('PM'),
            icon: Icon(
              _isPmReferenced ? Icons.check_circle : Icons.refresh,
              size: 16,
            ),
            label: Text(_isPmReferenced ? 'Zeroed' : 'Measure PM'),
            style: ElevatedButton.styleFrom(
              backgroundColor: _isPmReferenced
                  ? Colors.green
                  : theme.colorScheme.primary,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            ),
          ),
        ),
        const SizedBox(width: 16),

        // 2. Cable Loss Card
        _buildStatusCard(
          theme,
          title: 'Step 2: Cable Loss',
          value: _isCableMeasured
              ? 'Measured'
              : (_isPmReferenced ? 'Ready to Measure' : 'Waiting for PM'),
          icon: Icons.cable,
          color: _isCableMeasured
              ? Colors.green
              : (_isPmReferenced ? Colors.blue : Colors.grey),
          details: _buildFreqLossDetails(_cableEntry, theme),
          action: ElevatedButton.icon(
            onPressed: (_isPmReferenced && !context.watch<ServerService>().isRemoteOperationActive)
                ? () => _startMeasurement('Cable Loss')
                : null,
            icon: Icon(
              _isCableMeasured ? Icons.check_circle : Icons.play_arrow,
              size: 16,
            ),
            label: Text(_isCableMeasured ? 'Cable OK' : 'Measure Cable'),
            style: ElevatedButton.styleFrom(
              backgroundColor: _isCableMeasured
                  ? Colors.green
                  : theme.colorScheme.primary,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStatusCard(
    ThemeData theme, {
    required String title,
    required String value,
    required IconData icon,
    required Color color,
    Widget? details,
    Widget? action,
  }) {
    return Expanded(
      child: ContentCard(
        padding: const EdgeInsets.all(20),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Icon(icon, color: color, size: 24),
            ),
            const SizedBox(width: 20),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: Colors.grey.shade600,
                      fontWeight: FontWeight.w100,
                      letterSpacing: 1.1,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    value,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),
                  if (details != null) ...[
                    const SizedBox(height: 8),
                    details,
                  ],
                ],
              ),
            ),
            ?action,
          ],
        ),
      ),
    );
  }

  Widget _buildFreqLossDetails(
      InternalLossPMOrCableEntry? entry, ThemeData theme) {
    if (entry == null || !entry.measured || entry.frequencies.isEmpty) {
      return const SizedBox.shrink();
    }
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: List.generate(entry.frequencies.length, (index) {
        final freq = entry.frequencies[index];
        final loss = entry.losses[index];
        final freqInGHz = (freq > 1e6) ? freq / 1e9 : freq / 1e3;
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: Colors.grey.shade100,
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: Colors.grey.shade300),
          ),
          child: Text(
            '${freqInGHz.toStringAsFixed(2)}GHz: ${loss.toStringAsFixed(2)}dB',
            style: GoogleFonts.robotoMono(
              fontSize: 11,
              color: Colors.grey.shade800,
            ),
          ),
        );
      }),
    );
  }

  Widget _buildConfigCard(ThemeData theme) {
    bool canMeasureTSM = _isPmReferenced && _isCableMeasured;

    return ContentCard(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Step 3: Path Selection',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 24),

          _buildFieldLabel('Device Profile'),
          DropdownButtonFormField<String>(
            initialValue: _selectedProfile.isNotEmpty ? _selectedProfile : null,
            items: _profiles
                .map((e) => DropdownMenuItem(value: e, child: Text(e)))
                .toList(),
            onChanged: (val) => setState(() => _selectedProfile = val!),
            decoration: _inputDecoration('', Icons.settings),
          ),

          const SizedBox(height: 20),
          _buildFieldLabel('Power Meter Channel'),
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<String>(
              segments: const [
                ButtonSegment(
                  value: 'A',
                  label: Text('Channel A'),
                  icon: Icon(Icons.settings_input_composite, size: 16),
                ),
                ButtonSegment(
                  value: 'B',
                  label: Text('Channel B'),
                  icon: Icon(Icons.settings_input_composite, size: 16),
                ),
              ],
              selected: {_selectedChannel},
              onSelectionChanged: (val) =>
                  setState(() => _selectedChannel = val.first),
              style: SegmentedButton.styleFrom(
                visualDensity: VisualDensity.comfortable,
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
            ),
          ),

          const SizedBox(height: 24),
          _buildFieldLabel('Step 3: Select Input Port'),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: _uniqueInputPorts.map((portName) {
              final isSelected = _selectedInput == portName;
              final isCompleted = _allPaths
                  .where((e) => e.inputPort == portName)
                  .every((e) => e.measured);

              return ChoiceChip(
                label: Text(portName),
                selected: isSelected,
                avatar: isCompleted
                    ? Icon(
                        Icons.check_circle,
                        size: 16,
                        color: isSelected ? Colors.white : Colors.green,
                      )
                    : null,
                onSelected: (selected) {
                  if (selected) {
                    setState(() {
                      _selectedInput = portName;
                      _updateAvailableOutputPaths();
                    });
                  }
                },
                selectedColor: theme.colorScheme.primaryContainer,
                labelStyle: TextStyle(
                  color: isSelected
                      ? theme.colorScheme.onPrimaryContainer
                      : (isCompleted ? Colors.green.shade700 : Colors.black87),
                  fontWeight: isSelected || isCompleted
                      ? FontWeight.bold
                      : FontWeight.normal,
                ),
                backgroundColor: Colors.grey.shade50,
                showCheckmark: false,
                side: BorderSide(
                  color: isSelected
                      ? theme.colorScheme.primary
                      : (isCompleted
                            ? Colors.green.withValues(alpha: 0.5)
                            : Colors.grey.shade300),
                  width: isSelected ? 2 : 1,
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
              );
            }).toList(),
          ),

          const SizedBox(height: 32),
          _buildFieldLabel('Step 4: Select Output Port'),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: _availableOutputPaths.map((path) {
              final isSelected = _selectedOutputPort == path.outputPort;
              final isMeasured = path.measured;

              return ChoiceChip(
                label: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(path.outputPort),
                    Text(
                      path.pathMnemonic,
                      style: TextStyle(
                        fontSize: 9,
                        color: isSelected
                            ? theme.colorScheme.onPrimaryContainer.withValues(alpha: 
                                0.7,
                              )
                            : Colors.grey.shade600,
                      ),
                    ),
                  ],
                ),
                selected: isSelected,
                avatar: isMeasured
                    ? Icon(
                        Icons.check_circle,
                        size: 16,
                        color: isSelected ? Colors.white : Colors.green,
                      )
                    : null,
                onSelected: (selected) {
                  if (selected) {
                    setState(() => _selectedOutputPort = path.outputPort);
                  }
                },
                selectedColor: theme.colorScheme.primaryContainer,
                labelStyle: TextStyle(
                  color: isSelected
                      ? theme.colorScheme.onPrimaryContainer
                      : (isMeasured ? Colors.green.shade700 : Colors.black87),
                  fontWeight: isSelected || isMeasured
                      ? FontWeight.bold
                      : FontWeight.normal,
                ),
                backgroundColor: Colors.grey.shade50,
                showCheckmark: false,
                side: BorderSide(
                  color: isSelected
                      ? theme.colorScheme.primary
                      : (isMeasured
                            ? Colors.green.withValues(alpha: 0.5)
                            : Colors.grey.shade300),
                  width: isSelected ? 2 : 1,
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
              );
            }).toList(),
          ),

          const SizedBox(height: 40),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: (canMeasureTSM && !context.watch<ServerService>().isRemoteOperationActive) ? () => _startMeasurement('Path') : null,
              icon: const Icon(Icons.play_arrow),
              label: const Text('Measure Internal Path'),
              style: ElevatedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 20),
                backgroundColor: canMeasureTSM
                    ? theme.colorScheme.primary
                    : Colors.grey.shade300,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
            ),
          ),
          if (!canMeasureTSM)
            Padding(
              padding: const EdgeInsets.only(top: 12.0),
              child: Center(
                child: Text(
                  !_isPmReferenced
                      ? 'Complete PM Offset first'
                      : 'Complete Cable Loss measurement first',
                  style: TextStyle(
                    color: Colors.red.shade400,
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildLatestResultCard(ThemeData theme) {
    final selectedPath = _availableOutputPaths
        .cast<InternalLossEntry?>()
        .firstWhere(
          (e) => e?.outputPort == _selectedOutputPort,
          orElse: () => null,
        );

    return Column(
      children: [
        ContentCard(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Current Path Status',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.blue.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Text(
                      'Calibration Mode',
                      style: TextStyle(
                        color: Colors.blue,
                        fontWeight: FontWeight.bold,
                        fontSize: 11,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                _selectedInput.isNotEmpty
                    ? '$_selectedInput → ${selectedPath?.outputPort ?? "..."}'
                    : "Select a path",
                style: GoogleFonts.robotoMono(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: theme.colorScheme.primary,
                ),
              ),
              const Divider(height: 32),

              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _buildMetric(
                    'Frequencies',
                    '${selectedPath?.frequencies.length ?? 0} Points',
                  ),
                  const Spacer(),
                ],
              ),

              const SizedBox(height: 24),
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                  width: double.infinity,
                  child: DataTable(
                    headingRowHeight: 40,
                    columnSpacing: 20,
                    horizontalMargin: 20,
                    headingRowColor: WidgetStateProperty.all(
                      Colors.grey.shade50,
                    ),
                    columns: const [
                      DataColumn(
                        label: Expanded(
                          child: Text(
                            'Freq (GHz)',
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                      DataColumn(
                        label: Expanded(
                          child: Text('Loss (dB)', textAlign: TextAlign.center),
                        ),
                      ),
                    ],
                    rows: (selectedPath?.frequencies ?? []).asMap().entries.map(
                      (entry) {
                        int idx = entry.key;
                        double freq = entry.value;
                        double loss = selectedPath!.losses[idx];
                        return DataRow(
                          cells: [
                            DataCell(
                              Center(
                                child: Text(
                                  (freq / 1000.0).toStringAsFixed(2),
                                  style: GoogleFonts.robotoMono(),
                                ),
                              ),
                            ),
                            DataCell(
                              Center(
                                child: Text(
                                  loss.toStringAsFixed(2),
                                  style: GoogleFonts.robotoMono(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ).toList(),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        _buildCharacterizationProgress(theme),
      ],
    );
  }

  Widget _buildCharacterizationProgress(ThemeData theme) {
    int total = _allPaths.length;
    int completed = _allPaths.where((e) => e.measured).length;
    double progress = total > 0 ? completed / total : 0;

    return ContentCard(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Global Characterization Progress',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 16),
          LinearProgressIndicator(
            value: progress,
            minHeight: 12,
            backgroundColor: Colors.grey.shade100,
            valueColor: AlwaysStoppedAnimation<Color>(
              theme.colorScheme.primary,
            ),
            borderRadius: BorderRadius.circular(6),
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '$completed of $total paths completed',
                style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
              ),
              Text(
                '${(progress * 100).toStringAsFixed(0)}%',
                style: TextStyle(
                  color: theme.colorScheme.primary,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildHistorySection(ThemeData theme) {
    return ContentCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.all(24.0),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Full Port Mapping History',
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Row(
                  children: [
                    _buildIconButton(Icons.picture_as_pdf, 'PDF', Colors.red),
                    const SizedBox(width: 8),
                    _buildIconButton(Icons.table_chart, 'CSV', Colors.green, onPressed: _exportCSV),
                  ],
                ),
              ],
            ),
          ),
          SizedBox(
            width: double.infinity,
            child: DataTable(
              headingRowColor: WidgetStateProperty.all(Colors.grey.shade50),
              horizontalMargin: 24,
              columns: const [
                DataColumn(label: Text('Input Port')),
                DataColumn(label: Text('Output Port')),
                DataColumn(label: Text('Path')),
                DataColumn(label: Text('Freq (GHz)')),
                DataColumn(label: Text('Loss (dB)')),
              ],
              rows: _allPaths.expand((path) {
                if (path.frequencies.isEmpty) {
                  return [
                    DataRow(
                      cells: [
                        DataCell(Text(path.inputPort)),
                        DataCell(Text(path.outputPort)),
                        DataCell(Text(path.pathMnemonic)),
                        const DataCell(Text('N/A')),
                        const DataCell(Text('N/A')),
                      ],
                    ),
                  ];
                }
                return path.frequencies.asMap().entries.map((entry) {
                  int idx = entry.key;
                  double freq = entry.value;
                  double loss = path.losses[idx];
                  return DataRow(
                    cells: [
                      DataCell(Text(path.inputPort)),
                      DataCell(Text(path.outputPort)),
                      DataCell(Text(path.pathMnemonic)),
                      DataCell(
                        Text(
                          (freq / 1000.0).toStringAsFixed(2),
                          style: GoogleFonts.robotoMono(),
                        ),
                      ),
                      DataCell(
                        Text(
                          loss.toStringAsFixed(2),
                          style: GoogleFonts.robotoMono(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  );
                });
              }).toList(),
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _buildMetric(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 11,
            color: Colors.grey,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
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
                  'TSM Path Help',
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
                  'Measurement Prerequisites',
                  '1. **PM Zeroing**: Connect Source directly to Power Sensor.\n'
                      '2. **Cable Loss**: Connect Source to Power Sensor via the Test Cable.\n'
                      'Both steps must be completed and marked "Green" before measuring Internal Path Loss.',
                ),
                const SizedBox(height: 24),
                _buildHelpItem(
                  theme,
                  'Internal Loss Principle',
                  'Internal path loss is calculated as: `Measured - Ref - CableLoss`. This ensures that '
                      'only the loss of the TSM internal routing is recorded in the characterization database.',
                ),
                const SizedBox(height: 24),
                _buildHelpItem(
                  theme,
                  'Path Selection',
                  'Choose an Input Port (Matrix Input) and then an Output Port. The system will automatically '
                      'switch the internal relays to verify that specific path.',
                ),
                const SizedBox(height: 24),
                _buildHelpItem(
                  theme,
                  'Database Updates',
                  'Successful measurements are automatically committed to the server memory and visible in the '
                      '"Full Port Mapping History" at the bottom of the screen.',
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

  Widget _buildFieldLabel(String label) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8.0, left: 4),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: Colors.grey,
        ),
      ),
    );
  }

  InputDecoration _inputDecoration(String hint, IconData icon) {
    return InputDecoration(
      hintText: hint,
      prefixIcon: Icon(icon, size: 20),
      filled: true,
      fillColor: Colors.grey.shade50,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: Colors.grey.shade200),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: Colors.grey.shade200),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(
          color: Theme.of(context).colorScheme.primary,
          width: 2,
        ),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    );
  }

  Widget _buildIconButton(IconData icon, String label, Color color, {VoidCallback? onPressed}) {
    return ElevatedButton.icon(
      onPressed: onPressed ?? () {},
      icon: Icon(icon, size: 16),
      label: Text(label),
      style: ElevatedButton.styleFrom(
        backgroundColor: color.withValues(alpha: 0.05),
        foregroundColor: color,
        elevation: 0,
        padding: const EdgeInsets.symmetric(horizontal: 12),
      ),
    );
  }

  void _exportCSV() {
    List<String> header = [
      'Input Port',
      'Output Port',
      'Path',
      'Freq (GHz)',
      'Loss (dB)'
    ];

    String csv = '${header.join(',')}\n';

    for (final path in _allPaths) {
      if (path.frequencies.isEmpty) {
        List<String> row = [
          path.inputPort,
          path.outputPort,
          path.pathMnemonic,
          'N/A',
          'N/A'
        ];
        csv += '${row.join(',')}\n';
      } else {
        for (int i = 0; i < path.frequencies.length; i++) {
          final freq = path.frequencies[i] / 1000.0;
          final loss = path.losses[i];
          List<String> row = [
            path.inputPort,
            path.outputPort,
            path.pathMnemonic,
            freq.toStringAsFixed(2),
            loss.toStringAsFixed(2)
          ];
          csv += '${row.join(',')}\n';
        }
      }
    }

    final bytes = utf8.encode(csv);
    final blob = web.Blob(
      [bytes.toJS].toJS,
      web.BlobPropertyBag(type: 'text/csv'),
    );
    final url = web.URL.createObjectURL(blob);
    final anchor = web.document.createElement('a') as web.HTMLAnchorElement
      ..href = url
      ..download = "tsm_internal_loss_history_${DateTime.now().millisecondsSinceEpoch}.csv";

    web.document.body?.appendChild(anchor);
    anchor.click();
    
    // Delay revocation to allow download
    Future.delayed(const Duration(milliseconds: 100), () {
      web.document.body?.removeChild(anchor);
      web.URL.revokeObjectURL(url);
    });
  }

  Widget _buildConnectionsOverlay(ThemeData theme) {
    DiagramType dType;
    String guideText;
    String stepTitle;

    if (_guideStep == 0) {
      dType = DiagramType.pmZero;
      stepTitle = 'Step 1: PM Offset';
      guideText =
          'Connect the Signal Generator output directly to the Power sensor to zero the power meter.';
    } else if (_guideStep == 1) {
      dType = DiagramType.cableMeasurement;
      stepTitle = 'Step 2: Cable Loss';
      guideText =
          'Connect the Signal Generator to the Power sensor via the test cable to measure its loss.';
    } else {
      dType = DiagramType.attnTSM;
      stepTitle = 'Step 3: Internal Path';
      guideText =
          'Connect Signal Generator to TSM Input ($_selectedInput) and TSM Output ($_selectedOutputPort) to Spectrum Analyzer.';
    }

    return ContentCard(
      color: theme.colorScheme.primaryContainer.withValues(alpha: 0.4),
      margin: const EdgeInsets.only(bottom: 24),
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Connection Guide',
                style: GoogleFonts.outfit(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: theme.colorScheme.onPrimaryContainer,
                ),
              ),
              IconButton(
                onPressed: () => setState(() => _showConnections = false),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Center(
            child: SegmentedButton<int>(
              segments: const [
                ButtonSegment(
                  value: 0,
                  label: Text('PM Offset'),
                  icon: Icon(Icons.speed, size: 16),
                ),
                ButtonSegment(
                  value: 1,
                  label: Text('Cable Loss'),
                  icon: Icon(Icons.cable, size: 16),
                ),
                ButtonSegment(
                  value: 2,
                  label: Text('Internal Path'),
                  icon: Icon(Icons.settings_ethernet, size: 16),
                ),
              ],
              selected: {_guideStep},
              onSelectionChanged: (val) =>
                  setState(() => _guideStep = val.first),
              style: SegmentedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                textStyle: const TextStyle(fontSize: 12),
              ),
            ),
          ),
          const SizedBox(height: 24),
          Text(
            stepTitle,
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
          ),
          const SizedBox(height: 8),
          Text(
            guideText,
            style: TextStyle(
              fontSize: 13,
              color: theme.colorScheme.onPrimaryContainer.withValues(alpha: 0.8),
            ),
          ),
          const SizedBox(height: 16),
          AspectRatio(
            aspectRatio: 3 / 1,
            child: InstrumentConnectionDiagram(
              type: dType,
              tsmInputName: _selectedInput,
              tsmOutputName: _selectedOutputPort,
              receiverName: 'Power\nMeter',
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMeasuringOverlay(ThemeData theme) {
    return Container(
      color: Colors.black.withValues(alpha: 0.3),
      child: Center(
        child: ContentCard(
          padding: const EdgeInsets.all(32),
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 24),
              Text(
                _measuringStatus,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 20),
              ElevatedButton(
                onPressed: () {
                  Provider.of<ServerService>(
                    context,
                    listen: false,
                  ).abortTSMInternalLossMeasurement();
                  setState(() => _isMeasuring = false);
                },
                child: const Text('Abort Measurement'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _startMeasurement(String mode) {
    if (_isMeasuring) return;

    final serverService = Provider.of<ServerService>(context, listen: false);

    final request = InternalLossMeasurementRequest(
      deviceProfile: _selectedProfile,
      pmChannel: _selectedChannel,
      mode: mode,
      inputPort: mode == "Path" ? _selectedInput : "",
      outputPort: mode == "Path" ? (_selectedOutputPort ?? "") : "",
    );

    setState(() {
      _isMeasuring = true;
      _measuringStatus = "Initializing $mode...";
    });

    serverService
        .streamTSMInternalLossAction(request)
        .listen(
          (event) {
            if (!mounted) return;
            if (event is MeasurementStatus) {
              setState(() {
                _measuringStatus = event.message;
                if (event.completed) {
                  _isMeasuring = false;
                  if (event.error) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(event.message),
                        backgroundColor: Colors.red,
                      ),
                    );
                  }
                }
              });
            } else if (event is TSMInternalLossMeasured) {
              setState(() {
                _isPmReferenced = event.pm.measured;
                _isCableMeasured = event.cable.measured;
                _allPaths = event.paths;
                _uniqueInputPorts =
                    _allPaths.map((e) => e.inputPort).toSet().toList()..sort();
                _updateAvailableOutputPaths();
                _isMeasuring = false;
              });
            }
          },
          onError: (error) {
            if (!mounted) return;
            setState(() {
              _isMeasuring = false;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text("Error: $error"),
                  backgroundColor: Colors.red,
                ),
              );
            });
          },
          onDone: () {
            if (mounted) {
              setState(() => _isMeasuring = false);
            }
          },
        );
  }
}
