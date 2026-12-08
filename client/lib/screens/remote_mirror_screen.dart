import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:prism_client/services/server_service.dart';
import 'package:prism_client/widgets/test_progress_view.dart';
import 'package:provider/provider.dart';

class RemoteMirrorScreen extends StatelessWidget {
  const RemoteMirrorScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Consumer<ServerService>(
      builder: (context, serverService, _) {
        final remote = serverService.status.remote;
        final theme = Theme.of(context);

        return Container(
          color: const Color(0xFFF8FAFC),
          child: Column(
            children: [
              _buildHeader(remote, theme),
              Expanded(child: _buildBody(context, serverService, remote, theme)),
            ],
          ),
        );
      },
    );
  }

  Widget _buildHeader(RemoteUIState remote, ThemeData theme) {
    final badgeColor = _stateColor(remote.state);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Colors.grey.shade200)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: theme.colorScheme.primary.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              Icons.visibility_outlined,
              color: theme.colorScheme.primary,
              size: 22,
            ),
          ),
          const SizedBox(width: 14),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    'CORE Remote Operations Mirror',
                    style: GoogleFonts.outfit(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: const Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.grey.shade100,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: Colors.grey.shade300),
                    ),
                    child: const Text(
                      'READ-ONLY',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF475569),
                        letterSpacing: 0.6,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                remote.connected
                    ? 'Controller IP: ${remote.clientIP.isNotEmpty ? remote.clientIP : "Unknown"}${remote.sessionID.isNotEmpty ? "  •  Session: ${remote.sessionID}" : ""}'
                    : 'Controller disconnected${remote.sessionID.isNotEmpty ? "  •  Session: ${remote.sessionID}" : ""}',
                style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
              ),
            ],
          ),
          const Spacer(),
          if (remote.elapsedMS > 0) ...[
            Text(
              'Elapsed: ${(remote.elapsedMS / 1000).toStringAsFixed(1)}s',
              style: GoogleFonts.robotoMono(
                fontSize: 12,
                color: Colors.grey.shade700,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 16),
          ],
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: badgeColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: badgeColor.withValues(alpha: 0.4)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: badgeColor,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  remote.state,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: badgeColor,
                    letterSpacing: 0.5,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    ServerService serverService,
    RemoteUIState remote,
    ThemeData theme,
  ) {
    if (remote.isActive) {
      if (remote.progress != null) {
        return Column(
          children: [
            _buildStagedSummaryStrip(remote),
            Expanded(child: TestProgressView(response: remote.progress!)),
          ],
        );
      }
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildActiveActionCard(remote, theme),
            const SizedBox(height: 20),
            Expanded(child: _buildStagedParamsCard(remote.stagedParams, theme)),
          ],
        ),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (remote.state == 'FAILED' && remote.lastError.isNotEmpty) ...[
            _buildErrorBanner(remote.lastError),
            const SizedBox(height: 20),
          ],
          if (remote.lastResult != null) ...[
            _buildResultSummaryCard(
              context,
              serverService,
              remote.lastResult!,
              theme,
            ),
            const SizedBox(height: 20),
          ],
          _buildStagedParamsCard(remote.stagedParams, theme),
        ],
      ),
    );
  }

  Widget _buildStagedSummaryStrip(RemoteUIState remote) {
    final p = remote.stagedParams;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
      color: Colors.blue.shade50,
      child: Wrap(
        spacing: 20,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            'Action: ${remote.activeAction}',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: Colors.blue.shade900,
              fontSize: 13,
            ),
          ),
          if (p.configuration.isNotEmpty)
            Text(
              'Config: ${p.configuration}',
              style: const TextStyle(fontSize: 13),
            ),
          if (p.testType.isNotEmpty)
            Text('Test: ${p.testType}', style: const TextStyle(fontSize: 13)),
          if (p.testCategory.isNotEmpty)
            Text(
              'Category: ${p.testCategory}',
              style: const TextStyle(fontSize: 13),
            ),
          if (p.remark.isNotEmpty)
            Text('Remark: ${p.remark}', style: const TextStyle(fontSize: 13)),
        ],
      ),
    );
  }

  Widget _buildActiveActionCard(RemoteUIState remote, ThemeData theme) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: theme.colorScheme.primary.withValues(alpha: 0.2),
        ),
      ),
      child: Row(
        children: [
          const SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(strokeWidth: 2.5),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Executing ${remote.activeAction} (${remote.state})',
                  style: GoogleFonts.outfit(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Waiting for next telemetry/progress update from CORE execution engine...',
                  style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorBanner(String error) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.red.shade50,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.red.shade200),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline, color: Colors.red.shade700),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Last Remote Operation Failed',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Colors.red.shade900,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  error,
                  style: TextStyle(color: Colors.red.shade800, fontSize: 13),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildResultSummaryCard(
    BuildContext context,
    ServerService serverService,
    Map<String, dynamic> result,
    ThemeData theme,
  ) {
    final status = (result['status'] ?? 'OK').toString();
    final summaryText = (result['summary'] ?? '').toString();
    final actionName = (result['active_action'] ?? '').toString();
    final config = (result['configuration'] ?? '').toString();
    final testType = (result['test_type'] ?? '').toString();
    final testCategory = (result['test_category'] ?? '').toString();
    final date = (result['date'] ?? '').toString();
    final time = (result['time'] ?? '').toString();
    final tables = (result['tables'] as List<dynamic>?) ?? const [];

    Color statusColor = Colors.green;
    if (status == 'ERROR' || status == 'FAILED') {
      statusColor = Colors.red;
    } else if (status == 'WARNING') {
      statusColor = Colors.amber.shade800;
    }

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.fact_check_outlined, color: statusColor),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      config.isNotEmpty && testType.isNotEmpty
                          ? '$config • $testType${testCategory.isNotEmpty ? " ($testCategory)" : ""}'
                          : 'Last Remote Action Result${actionName.isNotEmpty ? ": $actionName" : ""}',
                      style: GoogleFonts.outfit(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (summaryText.isNotEmpty)
                      Text(
                        summaryText,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: statusColor,
                        ),
                      ),
                  ],
                ),
              ),
              if (date.isNotEmpty && time.isNotEmpty)
                OutlinedButton.icon(
                  onPressed: () => _openReportDialog(
                    context,
                    serverService,
                    date,
                    time,
                    config,
                  ),
                  icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
                  label: const Text('View PDF Report'),
                ),
            ],
          ),
          if (tables.isNotEmpty) ...[
            const Divider(height: 24),
            ...tables.map((rawTable) {
              final t = Map<String, dynamic>.from(rawTable as Map);
              final name = (t['name'] ?? '').toString();
              final header = ((t['header'] as List<dynamic>?) ?? const [])
                  .map((e) => e.toString())
                  .toList();
              final rows = (t['rows'] as List<dynamic>?) ?? const [];
              return Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (name.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          name,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                          ),
                        ),
                      ),
                    Table(
                      border: TableBorder.all(
                        color: Colors.grey.shade200,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      children: [
                        if (header.isNotEmpty)
                          TableRow(
                            decoration: BoxDecoration(
                              color: Colors.grey.shade100,
                            ),
                            children: header
                                .map(
                                  (h) => Padding(
                                    padding: const EdgeInsets.all(8),
                                    child: Text(
                                      h,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ),
                                )
                                .toList(),
                          ),
                        ...rows.map((rawRow) {
                          final cells = (rawRow as List<dynamic>);
                          return TableRow(
                            children: cells.map((rawCell) {
                              final c = Map<String, dynamic>.from(
                                rawCell as Map,
                              );
                              final val = (c['value'] ?? '').toString();
                              final isErr = c['error'] == true;
                              final isWarn = c['warning'] == true;
                              final isOk = c['success'] == true;
                              return Padding(
                                padding: const EdgeInsets.all(8),
                                child: Text(
                                  val,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: (isErr || isWarn || isOk)
                                        ? FontWeight.bold
                                        : FontWeight.normal,
                                    color: isErr
                                        ? Colors.red.shade700
                                        : (isWarn
                                            ? Colors.amber.shade900
                                            : (isOk
                                                ? Colors.green.shade700
                                                : Colors.black87)),
                                  ),
                                ),
                              );
                            }).toList(),
                          );
                        }),
                      ],
                    ),
                  ],
                ),
              );
            }),
          ],
        ],
      ),
    );
  }

  Widget _buildStagedParamsCard(RemoteStagedParams p, ThemeData theme) {
    final entries = <MapEntry<String, String>>[
      MapEntry('configuration', p.configuration),
      MapEntry('test_type', p.testType),
      MapEntry('test_category', p.testCategory),
      MapEntry('remark', p.remark),
      MapEntry('power', '${p.power} dBm'),
      MapEntry('doppler', p.doppler ? 'true' : 'false'),
      MapEntry('fast_uplink', p.fastUplink ? 'true' : 'false'),
      MapEntry('tsm', p.tsm),
      MapEntry('tsm_path', p.tsmPath),
      MapEntry('attn_no', '${p.attnNo}'),
      MapEntry('attn_value', '${p.attnValue} dB'),
      MapEntry('sa', p.sa),
      MapEntry('vsa', p.vsa),
      MapEntry('profile', p.profile),
    ];

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.tune, size: 18, color: theme.colorScheme.primary),
              const SizedBox(width: 8),
              Text(
                'STAGED REMOTE PARAMETERS',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w900,
                  color: theme.colorScheme.primary,
                  letterSpacing: 1.2,
                ),
              ),
            ],
          ),
          const Divider(height: 24),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: entries.map((e) {
              final displayVal = e.value.isEmpty ? '—' : e.value;
              return Container(
                width: 240,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: Colors.grey.shade50,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.grey.shade200),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      e.key,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: Colors.grey.shade600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      displayVal,
                      style: GoogleFonts.robotoMono(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: e.value.isEmpty
                            ? Colors.grey.shade400
                            : const Color(0xFF0F172A),
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Future<void> _openReportDialog(
    BuildContext context,
    ServerService serverService,
    String date,
    String time,
    String config,
  ) async {
    Uint8List? pdfBytes;
    String? errMsg;
    final ack = await serverService.fetchReportPDF(date, time);
    if (ack != null && ack.ok && ack.message.isNotEmpty) {
      try {
        pdfBytes = base64Decode(ack.message);
      } catch (e) {
        errMsg = 'Failed to decode PDF: $e';
      }
    } else {
      errMsg = ack?.message ?? 'Unable to load report PDF';
    }
    if (!context.mounted) return;
    showDialog(
      context: context,
      builder: (dc) => Dialog(
        insetPadding: const EdgeInsets.all(24),
        child: SizedBox(
          width: 900,
          height: 700,
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: Colors.grey.shade100,
                  border: Border(
                    bottom: BorderSide(color: Colors.grey.shade300),
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.picture_as_pdf, color: Colors.red),
                    const SizedBox(width: 10),
                    Text(
                      'Remote Test Report ($config • $date $time)',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const Spacer(),
                    IconButton(
                      onPressed: () => Navigator.of(dc).pop(),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: pdfBytes != null
                    ? PdfViewer.data(
                        pdfBytes,
                        sourceName: 'remote_report_${date}_$time.pdf',
                        params: const PdfViewerParams(maxScale: 10.0),
                      )
                    : Center(child: Text(errMsg ?? 'PDF unavailable')),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Color _stateColor(String state) {
    switch (state) {
      case 'RUNNING':
        return Colors.blue.shade700;
      case 'PROCESSING':
        return Colors.orange.shade700;
      case 'COMPLETED':
        return Colors.green.shade700;
      case 'FAILED':
        return Colors.red.shade700;
      default:
        return Colors.blueGrey.shade600;
    }
  }
}
