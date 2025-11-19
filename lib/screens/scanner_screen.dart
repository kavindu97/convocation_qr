import 'dart:async';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:url_launcher/url_launcher.dart';

import '../apiConfig/api_endpoints.dart';
import 'dart:convert';
import 'package:http/http.dart' as http;

class ScannerScreen extends StatefulWidget {
  const ScannerScreen({super.key});

  @override
  State<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends State<ScannerScreen> {
  final MobileScannerController controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates, // prevents rapid re-triggers
    facing: CameraFacing.back,
    formats: [BarcodeFormat.qrCode], // only QR; remove to allow all
  );

  String? lastCode;
  bool pausedAfterHit = true; // stop stream after a successful scan

  bool _isHandling = false; // add to your State
  bool _sheetOpen = false;

  Future<void> _handleBarcode(BarcodeCapture capture) async {
    // Ignore if we’re already handling or the result page/sheet is visible
    if (_isHandling || _sheetOpen) return;

    final codes = capture.barcodes;
    if (codes.isEmpty) return;

    final value = codes.first.rawValue;
    if (value == null || value.isEmpty) return;

    _isHandling = true;
    try {
      // if (pausedAfterHit && controller.value.isRunning) {
      //   controller.stop().catchError((error, stack) {
      //     debugPrintStack(stackTrace: stack);
      //   });
      // }

      if (mounted) {
        setState(() => lastCode = value);
      }

      _validateQrCode(value);
    } catch (e, stack) {
      debugPrint('⚠️ Exception in _handleBarcode: $e');
      debugPrintStack(stackTrace: stack);
    } finally {
      _isHandling = false;
    }

    // If you want auto-resume when not pausing after a hit:
    if (!pausedAfterHit && mounted && !controller.value.isRunning) {
      controller.start().catchError((_) {});
    }
  }

  Future<void> _openResultPage({
    required String title,
    required String message,
    required Color color,
    IconData icon = Icons.info_outline,
    Map<String, dynamic>? person,
    bool? parent1Cleared,
    bool? parent2Cleared,
    bool? studentCleared,
    bool replace = false,
  }) async {
    if (!mounted) return;

    // Was a result page already open?
    final wasSheetOpen = _sheetOpen;

    setState(() => _sheetOpen = true);

    // 🔑 Only pop if we already had a result page open.
    // This prevents accidentally popping the scanner itself.
    if (replace && wasSheetOpen) {
      if (Navigator.of(context).canPop()) {
        Navigator.of(context).pop(); // pop the previous ResultPage
      }
    }

    // Now push the new ResultPage
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ResultPage(
          title: title,
          message: message,
          color: color,
          icon: icon,
          person: person,
          parent1Cleared: parent1Cleared,
          parent2Cleared: parent2Cleared,
          studentCleared: studentCleared,
          onActorTap: (actor) => _postClearanceUpdate(
            actor: actor,
            qrCode: lastCode ?? '',
            person: person,
          ),
        ),
      ),
    );

    // When returning from the page (Scan again OR back), allow scanning again
    if (mounted) {
      setState(() => _sheetOpen = false);
      _resume(); // restarts camera + clears lastCode
    }
  }

  int _flip(int v) => v == 1 ? 0 : 1;

  /// POST to your single endpoint to mark a clearance action
  /// actor: 'PARENT_1' | 'PARENT_2' | 'STUDENT'
  Future<void> _postClearanceUpdate({
    required String actor,
    required String qrCode,
    Map<String, dynamic>? person,
  }) async {
    final url = Uri.parse(ApiEndpoints.updateStatus());

    // Current values from the validate response
    final currentP1 = _asInt(person?['parent1']); // 0/1
    final currentP2 = _asInt(person?['parent2']); // 0/1
    final currentStudentStatus =
    _asInt(person?['student_id'] ?? person?['student']);
    final studentId = person?['student_status'];

    // Start with current values
    int newP1 = currentP1;
    int newP2 = currentP2;
    int newSStatus = currentStudentStatus;

    // Toggle only the pressed actor
    switch (actor) {
      case 'PARENT_1':
        newP1 = _flip(currentP1);
        break;
      case 'PARENT_2':
        newP2 = _flip(currentP2);
        break;
      case 'STUDENT':
        newSStatus = _flip(currentStudentStatus);
        break;
      default:
        break;
    }

    final payload = <String, dynamic>{
      'qr': qrCode,
      'parent1': newP1,
      'parent2': newP2,
      'student_status': newSStatus,
      'student_id': studentId,
    };

    if (mounted) {
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (_) => const Center(child: CircularProgressIndicator()),
      );
    }

    try {
      final res = await http.put(
        url,
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
        body: json.encode(payload),
      );

      if (mounted) {
        Navigator.of(context, rootNavigator: true).maybePop(); // close loader
      }

      Map<String, dynamic>? body;
      try {
        body = json.decode(res.body) as Map<String, dynamic>?;
      } catch (_) {
        body = null;
      }

      final payloadCode = body?['code'] as int?;
      final isHttpOk = res.statusCode == 200;
      final hasOkCode = payloadCode == 200;
      final data = body?['data'];
      final looksLikeData = (data is List && data.isNotEmpty);

      if (isHttpOk && (hasOkCode || looksLikeData)) {
        final updatedPerson = {
          ...?person,
          'parent1': newP1,
          'parent2': newP2,
          'student_status': newSStatus,
          'student_id': studentId,
        };

        if (!mounted) return;

        // ✅ Use _openResultPage so that pop() always goes back to scanner
        await _openResultPage(
          title: (newP1 == 1 && newP2 == 1) ? 'Cleared' : 'Not Cleared',
          message: (newP1 == 1 && newP2 == 1)
              ? 'Validation successful.'
              : 'Requirements not fulfilled.',
          color: (newP1 == 1 && newP2 == 1) ? Colors.green : Colors.orange,
          icon: (newP1 == 1 && newP2 == 1)
              ? Icons.check_circle_outline
              : Icons.warning_amber_rounded,
          person: updatedPerson,
          parent1Cleared: newP1 == 1,
          parent2Cleared: newP2 == 1,
          studentCleared: newSStatus == 1,
          replace: true, // 🔑 replace existing ResultPage if there is one
        );

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Updated successfully')),
          );
        }

        return;
      } else {
        final msg = () {
          try {
            final m = json.decode(res.body);
            return m['message'] ?? m['msg'] ?? 'Server error';
          } catch (_) {
            return 'Server error';
          }
        }();

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed: ${res.statusCode} - $msg')),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        Navigator.of(context, rootNavigator: true).maybePop();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Network error: $e')),
        );
      }
    }
  }

  // If you decide to use this again, it already uses _openResultPage with replace:true.
  Future<void> _refreshAndReplace(int studentId, String qr) async {
    try {
      final validateUrl =
      Uri.parse(ApiEndpoints.getByStudentNumber(studentId));
      final again = await http.get(
        validateUrl,
        headers: {'Accept': 'application/json'},
      );

      Map<String, dynamic>? againBody;
      try {
        againBody = json.decode(again.body) as Map<String, dynamic>?;
      } catch (_) {}

      final data = againBody?['data'];
      Map<String, dynamic>? person2;

      if (data is List && data.isNotEmpty && data.first is Map) {
        person2 = Map<String, dynamic>.from(data.first as Map);
      } else if (againBody?['person'] is Map) {
        person2 =
        Map<String, dynamic>.from(againBody!['person'] as Map);
      }

      if (!mounted || person2 == null) return;

      final p1 = _asInt(person2['parent1']);
      final p2 = _asInt(person2['parent2']);
      final sid = _asInt(person2['student'] ?? person2['student_id']);

      final cleared = (p1 == 1 && p2 == 1);

      await _openResultPage(
        title: cleared ? 'Cleared' : 'Not Cleared',
        message:
        cleared ? 'Validation successful.' : 'Requirements not fulfilled.',
        color: cleared ? Colors.green : Colors.orange,
        icon:
        cleared ? Icons.check_circle_outline : Icons.warning_amber_rounded,
        person: person2,
        parent1Cleared: p1 == 1,
        parent2Cleared: p2 == 1,
        studentCleared: sid == 1,
        replace: true,
      );
    } catch (_) {
      // ignore network errors on background refresh
    }
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Future<void> _toggleFlash() async {
    await controller.toggleTorch();
    setState(() {});
  }

  Future<void> _switchCamera() async {
    await controller.switchCamera();
    setState(() {});
  }

  Future<void> _resume() async {
    if (!controller.value.isRunning) {
      await controller.start();
    }
    setState(() => lastCode = null);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('QR Scanner'),
        actions: [
          IconButton(
            tooltip: 'Switch camera',
            onPressed: _switchCamera,
            icon: const Icon(Icons.cameraswitch_rounded),
          ),
          IconButton(
            tooltip: 'Flash',
            onPressed: _toggleFlash,
            icon: ValueListenableBuilder<MobileScannerState>(
              valueListenable: controller,
              builder: (context, state, _) {
                switch (state.torchState) {
                  case TorchState.off:
                    return const Icon(Icons.flash_off);
                  case TorchState.on:
                    return const Icon(Icons.flash_on);
                  case TorchState.auto:
                    return const Icon(Icons.flash_auto);
                  case TorchState.unavailable:
                    return const Icon(Icons.flash_off);
                }
              },
            ),
          ),
        ],
      ),
      body: Stack(
        children: [
          // Camera preview + scanning
          MobileScanner(
            controller: controller,
            onDetect: _handleBarcode,
            errorBuilder: (context, error) => Center(
              child: Text('Camera error: $error'),
            ),
          ),

          // Simple square overlay
          IgnorePointer(
            child: Center(
              child: Container(
                width: MediaQuery.of(context).size.width * 0.7,
                height: MediaQuery.of(context).size.width * 0.7,
                decoration: BoxDecoration(
                  border: Border.all(width: 2, color: Colors.white),
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
            ),
          ),

          // Result panel
          if (lastCode != null)
            Align(
              alignment: Alignment.bottomCenter,
              child: Card(
                margin: const EdgeInsets.all(16),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      const Icon(Icons.qr_code_2),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          lastCode!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      TextButton.icon(
                        onPressed: _resume,
                        icon: const Icon(Icons.refresh),
                        label: const Text('Scan again'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          if (controller.value.isRunning) {
            await controller.stop();
          } else {
            await controller.start();
          }
          setState(() {});
        },
        icon: Icon(
            controller.value.isRunning ? Icons.pause : Icons.play_arrow),
        label: Text(
            controller.value.isRunning ? 'Pause' : 'Resume'),
      ),
    );
  }

  int _asInt(dynamic v) {
    if (v == null) return 0;
    if (v is int) return v;
    if (v is String) return int.tryParse(v) ?? 0;
    if (v is bool) return v ? 1 : 0;
    return 0;
  }

  // Core validator
  Future<void> _validateQrCode(String qrCode) async {
    final url = Uri.parse(ApiEndpoints.validateQrCode(qrCode));

    // Optional: quick loading overlay
    if (mounted) {
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (_) => const Center(child: CircularProgressIndicator()),
      );
    }

    try {
      final res = await http.get(
        url,
        headers: {'Accept': 'application/json'},
      );

      // Close loader
      if (mounted) {
        Navigator.of(context, rootNavigator: true).pop();
      }

      Map<String, dynamic>? body;
      try {
        body = json.decode(res.body) as Map<String, dynamic>?;
      } catch (_) {
        body = null;
      }

      final payloadCode = body?['code'] as int?;
      final isNotValid = res.statusCode == 404 || payloadCode == 404;

      if (isNotValid) {
        await _openResultPage(
          title: 'QR Not Valid',
          message: (body?['msg'] as String?) ??
              (body?['message'] as String?) ??
              'QR code not valid',
          color: Colors.red,
          icon: Icons.error_outline,
        );
        return;
      }

      if (res.statusCode == 200 && payloadCode == 200) {
        final data = body?['data'];
        Map<String, dynamic>? person;
        if (data is List && data.isNotEmpty && data.first is Map) {
          person = Map<String, dynamic>.from(data.first as Map);
        }

        final p1 = _asInt(person?['parent1']);
        final p2 = _asInt(person?['parent2']);
        final sid = _asInt(person?['student_id']);

        final cleared = p1 == 1 && p2 == 1;

        if (cleared) {
          await _openResultPage(
            title: 'Cleared',
            message: 'Validation successful.',
            color: Colors.green,
            icon: Icons.check_circle_outline,
            person: person,
            parent1Cleared: p1 == 1,
            parent2Cleared: p2 == 1,
            studentCleared: sid == 1,
          );
        } else {
          await _openResultPage(
            title: 'Not Cleared',
            message: 'Requirements not fulfilled.',
            color: Colors.orange,
            icon: Icons.warning_amber_rounded,
            person: person,
            parent1Cleared: p1 == 1,
            parent2Cleared: p2 == 1,
            studentCleared: sid == 1,
          );
        }
      }
    } catch (e) {
      if (mounted) {
        Navigator.of(context, rootNavigator: true).maybePop();
      }
      await _openResultPage(
        title: 'Network Error',
        message: 'Failed to reach server.\n$e',
        color: Colors.red,
        icon: Icons.wifi_off_rounded,
      );
    }
  }
}

class ResultPage extends StatelessWidget {
  final String title;
  final String message;
  final Color color;
  final IconData icon;
  final Map<String, dynamic>? person;
  final bool? parent1Cleared;
  final bool? parent2Cleared;
  final bool? studentCleared;
  final void Function(String actor) onActorTap;

  const ResultPage({
    super.key,
    required this.title,
    required this.message,
    required this.color,
    this.icon = Icons.info_outline,
    this.person,
    this.parent1Cleared,
    this.parent2Cleared,
    this.studentCleared,
    required this.onActorTap,
  });

  int _asInt(dynamic v) {
    if (v == null) return 0;
    if (v is int) return v;
    if (v is String) return int.tryParse(v) ?? 0;
    if (v is bool) return v ? 1 : 0;
    return 0;
  }

  Widget _statusRow(String label, bool cleared) {
    final color = cleared ? Colors.green : Colors.red;
    final icon = cleared
        ? Icons.check_circle_outline
        : Icons.error_outline;
    final text =
    cleared ? 'Cleared $label' : 'Not Cleared $label';

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 8),
          Text(
            text,
            style: TextStyle(
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Scrollable page to avoid RenderFlex overflow
    return Scaffold(
      appBar: AppBar(
        title: const Text('Scan Result'),
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              child: ConstrainedBox(
                constraints:
                BoxConstraints(minHeight: constraints.maxHeight),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Header
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(icon, color: color),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            title,
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w600,
                              color: color,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      message,
                      style: const TextStyle(fontSize: 14),
                    ),

                    if (person != null) ...[
                      const SizedBox(height: 12),
                      const Divider(),
                      const SizedBox(height: 8),
                      Text('Name: ${person!['name'] ?? 'N/A'}'),
                      Text('Program: ${person!['program'] ?? 'N/A'}'),
                      Text(
                          'Student Status: ${person!['student_status'] ?? 'N/A'}'),
                      const SizedBox(height: 8),
                      const Text(
                        'Clearance',
                        style:
                        TextStyle(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 6),
                      _statusRow(
                        'Parent 1',
                        (parent1Cleared ??
                            (_asInt(person!['parent1']) == 1)),
                      ),
                      _statusRow(
                        'Parent 2',
                        (parent2Cleared ??
                            (_asInt(person!['parent2']) == 1)),
                      ),
                      _statusRow(
                        'Student',
                        (studentCleared ??
                            (_asInt(person!['student']) == 1 ||
                                _asInt(person!['student_id']) == 1)),
                      ),
                    ],

                    const SizedBox(height: 16),

                    // Action buttons
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        SizedBox(
                          width: 160,
                          height: 44,
                          child: ElevatedButton.icon(
                            onPressed: () => onActorTap('PARENT_1'),
                            icon: const Icon(Icons.person),
                            label: const Text('Parent 1'),
                          ),
                        ),
                        SizedBox(
                          width: 160,
                          height: 44,
                          child: ElevatedButton.icon(
                            onPressed: () => onActorTap('PARENT_2'),
                            icon:
                            const Icon(Icons.person_outline),
                            label: const Text('Parent 2'),
                          ),
                        ),
                        SizedBox(
                          width: 160,
                          height: 44,
                          child: OutlinedButton.icon(
                            onPressed: () => onActorTap('STUDENT'),
                            icon: const Icon(Icons.school),
                            label: const Text('Student'),
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 24),
                  ],
                ),
              ),
            );
          },
        ),
      ),

      // Big “Scan again” button pinned to bottom
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: SizedBox(
            width: double.infinity,
            height: 48,
            child: ElevatedButton.icon(
              onPressed: () {
                // 🚀 Always go to a fresh ScannerScreen
                Navigator.of(context).pushAndRemoveUntil(
                  MaterialPageRoute(builder: (_) => const ScannerScreen()),
                      (route) => false, // remove all previous routes
                );
              },
              icon: const Icon(Icons.refresh),
              label: const Text('Scan again'),
            ),
          ),
        ),
      ),

    );
  }
}
