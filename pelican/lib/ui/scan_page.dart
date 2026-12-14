import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../core/protocol.dart';
import 'theme.dart';

/// 扫对方的二维码，解析成 [PairTicket] 返回。
class ScanPage extends StatefulWidget {
  const ScanPage({super.key});

  @override
  State<ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<ScanPage> {
  final _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
    formats: const [BarcodeFormat.qrCode],
  );
  bool _handled = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_handled) return;
    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue;
      if (raw == null) continue;
      final ticket = PairTicket.tryParse(raw);
      if (ticket == null) {
        // 扫到了别人的二维码（比如付款码），提示一下但不停下来。
        if (mounted) setState(() => _error = '这不是Ferry的配对码');
        continue;
      }
      _handled = true;
      Navigator.of(context).pop(ticket);
      return;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        title: const Text('扫对方的配对码'),
        actions: [
          IconButton(
            onPressed: _controller.toggleTorch,
            icon: const Icon(Icons.flashlight_on_outlined),
          ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: _onDetect,
            errorBuilder: (context, error) => _CameraError(error: error),
          ),
          // 取景框。用四角留白而不是整块遮罩，比较不挡视线。
          IgnorePointer(
            child: Center(
              child: Container(
                width: 240,
                height: 240,
                decoration: BoxDecoration(
                  border: Border.all(color: Colors.white.withValues(alpha: 0.9), width: 2),
                  borderRadius: BorderRadius.circular(AppTheme.rLarge),
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppTheme.s24,
                  AppTheme.s24,
                  AppTheme.s24,
                  AppTheme.s32,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_error != null) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppTheme.s12,
                          vertical: AppTheme.s8,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.warning.withValues(alpha: 0.9),
                          borderRadius: BorderRadius.circular(AppTheme.rSmall),
                        ),
                        child: Text(
                          _error!,
                          style: const TextStyle(color: Colors.white, fontSize: AppTheme.tLabel),
                        ),
                      ),
                      const SizedBox(height: AppTheme.s12),
                    ],
                    const Text(
                      '把对方的二维码放进框里',
                      style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: AppTheme.s8),
                    Text(
                      '对方在「接收」页可以看到这个码',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.7),
                        fontSize: AppTheme.tLabel,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CameraError extends StatelessWidget {
  const _CameraError({required this.error});

  final MobileScannerException error;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppTheme.s24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.no_photography_outlined, color: Colors.white54, size: 48),
            const SizedBox(height: AppTheme.s16),
            Text(
              '打不开相机',
              style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: AppTheme.s8),
            Text(
              error.errorCode == MobileScannerErrorCode.permissionDenied
                  ? '请在系统设置里允许「Ferry」使用相机'
                  : '${error.errorCode}',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: AppTheme.tLabel),
            ),
          ],
        ),
      ),
    );
  }
}
