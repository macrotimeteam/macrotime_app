import 'package:flutter/material.dart';
import 'package:macro_time/core/widgets/meal_planning_activity.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

class BarcodeScannerScreen extends StatelessWidget {
  const BarcodeScannerScreen({super.key, this.useCamera = true});

  final bool useCamera;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.ivory,
      appBar: AppBar(title: const Text('Scan barcode')),
      body: SafeArea(
        child: BarcodeCamera(
          useCamera: useCamera,
          onBarcode: (code) => Navigator.pop(context, code),
        ),
      ),
    );
  }
}

class BarcodeCamera extends StatelessWidget {
  const BarcodeCamera({
    super.key,
    required this.onBarcode,
    this.useCamera = true,
    this.toolbar,
  });

  final ValueChanged<String> onBarcode;
  final bool useCamera;
  final Widget? toolbar;

  @override
  Widget build(BuildContext context) {
    if (MealPlanningActivity.isPlanning(context)) {
      return Column(
        children: [
          if (toolbar != null) toolbar!,
          const Expanded(
            child: Center(child: Text(MealPlanningActivity.scansPaused)),
          ),
        ],
      );
    }
    return _ActiveBarcodeCamera(
      onBarcode: onBarcode,
      useCamera: useCamera,
      toolbar: toolbar,
    );
  }
}

class _ActiveBarcodeCamera extends StatefulWidget {
  const _ActiveBarcodeCamera({
    required this.onBarcode,
    required this.useCamera,
    this.toolbar,
  });

  final ValueChanged<String> onBarcode;
  final bool useCamera;
  final Widget? toolbar;

  @override
  State<_ActiveBarcodeCamera> createState() => _BarcodeCameraState();
}

class _BarcodeCameraState extends State<_ActiveBarcodeCamera> {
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
    if (!mounted || _reported || MealPlanningActivity.isPlanning(context, listen: false))
      return;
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
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      child: ColoredBox(
        color: AppColors.pine,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final frame = Rect.fromCenter(
              center:
                  Offset(constraints.maxWidth / 2, constraints.maxHeight / 2),
              width: constraints.maxWidth * .82,
              height: constraints.maxHeight * .30,
            );
            return Stack(
              fit: StackFit.expand,
              children: [
                if (widget.useCamera)
                  MobileScanner(
                    controller: _camera,
                    scanWindow: frame.isEmpty ? null : frame,
                    onDetect: _detect,
                    errorBuilder: (_, __, ___) => const _CameraNotice(
                      'Camera unavailable. You can enter the barcode.',
                    ),
                  )
                else
                  const _CameraNotice(
                      'Camera scanning is unavailable on this device.'),
                ValueListenableBuilder<MobileScannerState>(
                  valueListenable: _camera,
                  builder: (_, camera, __) => Stack(
                    children: [
                      if (camera.isRunning)
                        Positioned.fromRect(
                          rect: frame,
                          child: IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                border:
                                    Border.all(color: AppColors.gold, width: 3),
                                borderRadius: BorderRadius.circular(18),
                              ),
                            ),
                          ),
                        ),
                      Positioned(
                        left: 12,
                        right: 12,
                        top: 12,
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          alignment: WrapAlignment.center,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (widget.toolbar != null) widget.toolbar!,
                            IconButton.filledTonal(
                              tooltip: 'Enter barcode',
                              onPressed: _enteringCode ? null : _enterCode,
                              icon: const Icon(Icons.keyboard_outlined),
                            ),
                            if (camera.isRunning &&
                                (camera.torchState == TorchState.off ||
                                    camera.torchState == TorchState.on))
                              IconButton.filledTonal(
                                tooltip: 'Toggle flashlight',
                                onPressed: _camera.toggleTorch,
                                icon: Icon(camera.torchState == TorchState.on
                                    ? Icons.flashlight_on
                                    : Icons.flashlight_off),
                              ),
                          ],
                        ),
                      ),
                      if (camera.isRunning)
                        Align(
                          alignment: Alignment.bottomCenter,
                          child: SafeArea(
                            top: false,
                            minimum: const EdgeInsets.all(16),
                            child: Chip(
                              label:
                                  const Text('Center the barcode in the frame'),
                              backgroundColor: AppColors.ivory,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  @override
  void dispose() {
    _camera.dispose();
    super.dispose();
  }
}

class _CameraNotice extends StatelessWidget {
  const _CameraNotice(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(message,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white)),
      ),
    );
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
