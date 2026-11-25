import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

class BarcodeScannerScreen extends StatelessWidget {
  const BarcodeScannerScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.ivory,
      appBar: AppBar(title: const Text('Scan barcode')),
      body: SafeArea(
        child: BarcodeCamera(onBarcode: (code) => Navigator.pop(context, code)),
      ),
    );
  }
}

class BarcodeCamera extends StatefulWidget {
  const BarcodeCamera({
    super.key,
    required this.onBarcode,
    this.useCamera = true,
  });

  final ValueChanged<String> onBarcode;
  final bool useCamera;

  @override
  State<BarcodeCamera> createState() => _BarcodeCameraState();
}

class _BarcodeCameraState extends State<BarcodeCamera> {
  final _camera = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
    formats: [
      BarcodeFormat.ean13,
      BarcodeFormat.ean8,
      BarcodeFormat.upcA,
      BarcodeFormat.upcE
    ],
  );
  bool _reported = false;
  bool _enteringCode = false;

  void _report(String code) {
    if (_reported) return;
    _reported = true;
    widget.onBarcode(code);
  }

  void _detect(BarcodeCapture capture) {
    if (_reported || _enteringCode) return;
    for (final barcode in capture.barcodes) {
      final code = barcode.rawValue;
      if (code != null && RegExp(r'^\d{8,14}$').hasMatch(code)) {
        _report(code);
        return;
      }
    }
  }

  Future<void> _enterCode() async {
    setState(() => _enteringCode = true);
    final code = await showDialog<String>(
      context: context,
      builder: (_) => const _BarcodeDialog(),
    );
    if (!mounted) return;
    setState(() => _enteringCode = false);
    if (code != null) _report(code);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: ColoredBox(
                color: AppColors.pine,
                child: widget.useCamera
                    ? LayoutBuilder(
                        builder: (context, constraints) {
                          final width = constraints.maxWidth * .82;
                          final height = constraints.maxHeight * .38;
                          final frame = Rect.fromCenter(
                            center: Offset(constraints.maxWidth / 2,
                                constraints.maxHeight / 2),
                            width: width,
                            height: height,
                          );
                          return Stack(
                            fit: StackFit.expand,
                            children: [
                              MobileScanner(
                                controller: _camera,
                                scanWindow:
                                    constraints.maxHeight > 0 ? frame : null,
                                onDetect: _detect,
                                errorBuilder: (_, __, ___) => const Center(
                                  child: Padding(
                                    padding: EdgeInsets.all(24),
                                    child: Text(
                                        'Camera unavailable. You can enter the barcode below.',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(color: Colors.white)),
                                  ),
                                ),
                              ),
                              ValueListenableBuilder<MobileScannerState>(
                                valueListenable: _camera,
                                builder: (_, camera, __) {
                                  if (!camera.isRunning)
                                    return const SizedBox.shrink();
                                  return Stack(
                                    children: [
                                      Positioned.fromRect(
                                        rect: frame,
                                        child: IgnorePointer(
                                          child: DecoratedBox(
                                            decoration: BoxDecoration(
                                              border: Border.all(
                                                  color: AppColors.gold,
                                                  width: 3),
                                              borderRadius:
                                                  BorderRadius.circular(18),
                                            ),
                                          ),
                                        ),
                                      ),
                                      if (camera.torchState == TorchState.off ||
                                          camera.torchState == TorchState.on)
                                        Positioned(
                                          top: 12,
                                          right: 12,
                                          child: IconButton.filledTonal(
                                            tooltip: 'Toggle flashlight',
                                            onPressed: _camera.toggleTorch,
                                            icon: Icon(camera.torchState ==
                                                    TorchState.on
                                                ? Icons.flashlight_on
                                                : Icons.flashlight_off),
                                          ),
                                        ),
                                    ],
                                  );
                                },
                              ),
                            ],
                          );
                        },
                      )
                    : const Center(
                        child: Text(
                            'Camera scanning is unavailable on this device.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Colors.white)),
                      ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          if (widget.useCamera)
            const Text('Place the product barcode inside the frame.',
                textAlign: TextAlign.center),
          Center(
            child: TextButton.icon(
              onPressed: _enteringCode ? null : _enterCode,
              icon: const Icon(Icons.keyboard_outlined),
              label: const Text('Enter barcode'),
            ),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _camera.dispose();
    super.dispose();
  }
}

class _BarcodeDialog extends StatefulWidget {
  const _BarcodeDialog();

  @override
  State<_BarcodeDialog> createState() => _BarcodeDialogState();
}

class _BarcodeDialogState extends State<_BarcodeDialog> {
  String _code = '';

  @override
  Widget build(BuildContext context) {
    final valid = RegExp(r'^\d{8,14}$').hasMatch(_code);
    return AlertDialog(
      title: const Text('Enter barcode'),
      content: TextField(
        autofocus: true,
        decoration: const InputDecoration(labelText: 'Barcode digits'),
        keyboardType: TextInputType.number,
        maxLength: 14,
        onChanged: (value) => setState(() => _code = value.trim()),
        onSubmitted: (_) {
          if (valid) Navigator.pop(context, _code);
        },
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel')),
        FilledButton(
            onPressed: valid ? () => Navigator.pop(context, _code) : null,
            child: const Text('Look up')),
      ],
    );
  }
}
