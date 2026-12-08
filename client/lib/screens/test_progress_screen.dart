import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:prism_client/services/server_service.dart';
import 'package:prism_client/widgets/test_progress_view.dart';

class TestProgressScreen extends StatefulWidget {
  final List<TestDescription> tests;
  final bool isMonitor;

  const TestProgressScreen({
    super.key,
    required this.tests,
    this.isMonitor = false,
  });

  @override
  State<TestProgressScreen> createState() => _TestProgressScreenState();
}

class _TestProgressScreenState extends State<TestProgressScreen> {
  late Stream<TestProgressResponse> _progressStream;
  final TextEditingController _inputController = TextEditingController();
  final FocusNode _confirmationFocusNode = FocusNode();

  bool _isCompleted = false;
  bool _isAborting = false;
  bool _aborted = false;

  Timer? _countdownTimer;
  int _totalTimeout = 0;
  int _remainingSeconds = 0;

  @override
  void initState() {
    super.initState();
    final serverService = Provider.of<ServerService>(context, listen: false);
    _progressStream = serverService.connectTestProgress(widget.tests);
  }

  @override
  void dispose() {
    final serverService = Provider.of<ServerService>(context, listen: false);
    serverService.closeTestProgress();
    _inputController.dispose();
    _confirmationFocusNode.dispose();
    _countdownTimer?.cancel();
    super.dispose();
  }

  void _startTimeoutCountdown(int seconds) {
    _countdownTimer?.cancel();
    if (seconds <= 0) return;

    _totalTimeout = seconds;
    _remainingSeconds = seconds;
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_remainingSeconds > 0) {
        setState(() {
          _remainingSeconds--;
        });
      } else {
        timer.cancel();
      }
    });
  }

  void _handleInput(String input) {
    _countdownTimer?.cancel();
    final serverService = Provider.of<ServerService>(context, listen: false);
    serverService.sendClientInput([input]);
    _inputController.clear();
    FocusScope.of(context).unfocus();
  }

  void _onDone() {
    if (!_isCompleted) {
      setState(() {
        _isCompleted = true;
        _isAborting = false;
      });
    }
  }

  void _handleAbort() {
    void performAbort(BuildContext dc) {
      Navigator.pop(dc);
      setState(() {
        _isAborting = true;
        _aborted = true;
      });
      Provider.of<ServerService>(context, listen: false).sendAbort();
    }

    showDialog(
      context: context,
      builder: (dialogContext) => Focus(
        autofocus: true,
        onKeyEvent: (node, event) {
          if (event is KeyDownEvent) {
            if (event.logicalKey == LogicalKeyboardKey.enter ||
                event.logicalKey == LogicalKeyboardKey.numpadEnter) {
              performAbort(dialogContext);
              return KeyEventResult.handled;
            } else if (event.logicalKey == LogicalKeyboardKey.escape) {
              Navigator.pop(dialogContext);
              return KeyEventResult.handled;
            }
          }
          return KeyEventResult.ignored;
        },
        child: AlertDialog(
          title: const Text('Abort Test Execution?'),
          content: const Text(
            'Are you sure you want to stop all currently running tests? This action cannot be undone.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('CANCEL'),
            ),
            ElevatedButton(
              onPressed: () => performAbort(dialogContext),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red.shade600,
                foregroundColor: Colors.white,
              ),
              child: const Text('ABORT'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return PopScope(
      canPop: _isCompleted || widget.isMonitor,
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        appBar: AppBar(
          automaticallyImplyLeading: false,
          backgroundColor: Colors.white,
          elevation: 0,
          title: Row(
            children: [
              Text(
                'Test Execution Progress',
                style: GoogleFonts.outfit(
                  color: Colors.black,
                  fontWeight: FontWeight.bold,
                ),
              ),
              if (widget.isMonitor) ...[
                const SizedBox(width: 12),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.amber.shade100,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: Colors.amber.shade300),
                  ),
                  child: Text(
                    'MONITOR MODE (READ-ONLY)',
                    style: TextStyle(
                      color: Colors.amber.shade900,
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.5,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        body: StreamBuilder<TestProgressResponse>(
          stream: _progressStream,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Center(child: Text('Connection Error: ${snapshot.error}'));
            }

            if (snapshot.connectionState == ConnectionState.done) {
              WidgetsBinding.instance.addPostFrameCallback((_) => _onDone());
            }

            if (!snapshot.hasData) {
              return const Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    CircularProgressIndicator(),
                    SizedBox(height: 24),
                    Text('Starting test sequence...'),
                  ],
                ),
              );
            }

            final response = snapshot.data!;

            // Handle auto-fill and countdown for UI interactions
            if (response.ui.userInput || response.ui.userConfirmation) {
              if (response.ui.userConfirmation) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted && !_confirmationFocusNode.hasFocus) {
                    _confirmationFocusNode.requestFocus();
                  }
                });
              }
              if (_countdownTimer == null || !_countdownTimer!.isActive) {
                if (response.ui.userInput &&
                    response.ui.defaultValue.isNotEmpty &&
                    _inputController.text.isEmpty) {
                  _inputController.text = response.ui.defaultValue;
                }
                if (response.ui.timeoutSecs > 0) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (_countdownTimer == null || !_countdownTimer!.isActive) {
                      _startTimeoutCountdown(response.ui.timeoutSecs);
                    }
                  });
                }
              }
            } else {
              _countdownTimer?.cancel();
              _countdownTimer = null;
            }

            return Column(
              children: [
                Expanded(child: TestProgressView(response: response)),
                // Persistent Interaction Bar
                _buildInteractionBar(response, theme),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildInteractionBar(TestProgressResponse resp, ThemeData theme) {
    bool hasInteraction = (resp.ui.userInput || resp.ui.userConfirmation) && !widget.isMonitor;
    bool hasError = resp.progress.errorMessage.isNotEmpty;

    Color barColor = Colors.white;
    if (hasError) {
      barColor = Colors.red.shade50;
    } else if (hasInteraction) {
      barColor = Colors.amber.shade50;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 20),
      decoration: BoxDecoration(
        color: barColor,
        border: Border(top: BorderSide(color: Colors.grey.shade200)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 10,
            offset: const Offset(0, -5),
          ),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (hasError) ...[
                  const Row(
                    children: [
                      Icon(Icons.error_outline, color: Colors.red, size: 20),
                      SizedBox(width: 8),
                      Text(
                        'TEST ERROR',
                        style: TextStyle(
                          color: Colors.red,
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    resp.progress.errorMessage,
                    style: const TextStyle(color: Colors.red, fontSize: 14),
                  ),
                ] else if (hasInteraction) ...[
                  Row(
                    children: [
                      Icon(
                        resp.ui.userConfirmation
                            ? Icons.help_outline
                            : Icons.edit_note,
                        color: Colors.amber.shade900,
                        size: 20,
                      ),
                      SizedBox(width: 8),
                      Text(
                        resp.ui.userConfirmation
                            ? 'CONFIRMATION REQUIRED'
                            : 'INPUT REQUIRED',
                        style: TextStyle(
                          color: Colors.amber.shade900,
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (resp.ui.userInput) ...[
                    Text(
                      resp.ui.prompt,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: 500,
                      child: TextFormField(
                        key: ValueKey(resp.ui.prompt),
                        controller: _inputController,
                        autofocus: true,
                        decoration: InputDecoration(
                          hintText: 'Enter value here...',
                          filled: true,
                          fillColor: Colors.white,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        onFieldSubmitted: (v) => _handleInput(v),
                      ),
                    ),
                  ] else
                    Focus(
                      key: ValueKey(resp.ui.prompt),
                      focusNode: _confirmationFocusNode,
                      autofocus: true,
                      onKeyEvent: (node, event) {
                        if (event is KeyDownEvent &&
                            (event.logicalKey == LogicalKeyboardKey.enter ||
                                event.logicalKey ==
                                    LogicalKeyboardKey.numpadEnter)) {
                          _handleInput('CONFIRM');
                          return KeyEventResult.handled;
                        }
                        return KeyEventResult.ignored;
                      },
                      child: Text(
                        resp.ui.prompt,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                ] else if (_isCompleted) ...[
                  Row(
                    children: [
                      Icon(
                        _aborted
                            ? Icons.cancel_outlined
                            : Icons.check_circle_outline,
                        color: _aborted ? Colors.orange : Colors.green,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _aborted ? 'TESTS ABORTED' : 'TESTS COMPLETED',
                        style: TextStyle(
                          color: _aborted ? Colors.orange : Colors.green,
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _aborted
                        ? 'The test sequence was stopped by the user.'
                        : 'All steps in the sequence have finished execution.',
                    style: const TextStyle(fontSize: 14),
                  ),
                ] else ...[
                  const Row(
                    children: [
                      SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      SizedBox(width: 12),
                      Text(
                        'EXECUTING...',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                          color: Colors.blueGrey,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'System is running tests. Please wait for the next update or prompt.',
                    style: TextStyle(fontSize: 13, color: Colors.grey),
                  ),
                ],
              ],
            ),
          ),

          if (hasInteraction && _totalTimeout > 0) ...[
            const SizedBox(width: 24),
            _buildCountdownTimer(),
          ],

          const SizedBox(width: 24),
          Row(
            children: [
              if (hasInteraction) ...[
                ElevatedButton(
                  onPressed: () => _handleInput(
                    resp.ui.userConfirmation
                        ? 'CONFIRM'
                        : (_inputController.text.isEmpty
                              ? resp.ui.defaultValue
                              : _inputController.text),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: theme.colorScheme.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 16,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: Text(resp.ui.userConfirmation ? 'CONFIRM' : 'SUBMIT'),
                ),
              ],
              if (widget.isMonitor) ...[
                ElevatedButton.icon(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.exit_to_app, size: 18),
                  label: const Text('DISCONNECT'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.blueGrey.shade700,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 16,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ] else if (!_isCompleted) ...[
                const SizedBox(width: 12),
                ElevatedButton.icon(
                  onPressed: _isAborting ? null : _handleAbort,
                  icon: const Icon(Icons.stop_circle_outlined, size: 18),
                  label: Text(_isAborting ? 'ABORT SENT' : 'ABORT'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.red.shade600,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 16,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ] else ...[
                ElevatedButton.icon(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                  label: const Text('DISMISS'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.grey.shade800,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 16,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCountdownTimer() {
    return SizedBox(
      width: 48,
      height: 48,
      child: Stack(
        fit: StackFit.expand,
        children: [
          CircularProgressIndicator(
            value: _totalTimeout > 0 ? _remainingSeconds / _totalTimeout : 0,
            strokeWidth: 4,
            backgroundColor: Colors.grey.shade200,
            color: _remainingSeconds < 10 ? Colors.red : Colors.amber,
          ),
          Center(
            child: Text(
              '$_remainingSeconds',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
            ),
          ),
        ],
      ),
    );
  }
}
