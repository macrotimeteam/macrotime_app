import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_colors.dart';

class FoodPhotoCamera extends StatefulWidget {
  const FoodPhotoCamera({
    super.key,
    required this.toolbar,
    required this.prompt,
    required this.busy,
    required this.onPhoto,
    required this.onGallery,
    this.onMeasure,
    this.alternative,
  });

  final Widget toolbar;
  final String prompt;
  final bool busy;
  final Future<void> Function(XFile) onPhoto;
  final VoidCallback onGallery;
  final Future<void> Function()? onMeasure;
  final Widget? alternative;

  @override
  State<FoodPhotoCamera> createState() => _FoodPhotoCameraState();
}

class _FoodPhotoCameraState extends State<FoodPhotoCamera>
    with WidgetsBindingObserver {
  CameraController? _camera;
  bool _opening = false;
  bool _capturing = false;
  bool _measuring = false;
  bool _torch = false;
  bool _inForeground = true;
  bool _cameraFailed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_openCamera());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _inForeground = state == AppLifecycleState.resumed;
    if (_inForeground) {
      unawaited(_openCamera());
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      final camera = _camera;
      if (camera == null) return;
      setState(() {
        _camera = null;
        _torch = false;
      });
      unawaited(camera.dispose());
    }
  }

  Future<void> _openCamera() async {
    if (_opening || _measuring || _camera != null || !_inForeground) return;
    _opening = true;
    CameraController? next;
    try {
      final cameras = await availableCameras();
      if (!mounted || !_inForeground) return;
      final back = cameras
          .where((camera) => camera.lensDirection == CameraLensDirection.back);
      if (back.isEmpty && cameras.isEmpty) {
        throw StateError('No camera is available.');
      }
      next = CameraController(
        back.isEmpty ? cameras.first : back.first,
        ResolutionPreset.high,
        enableAudio: false,
      );
      await next.initialize();
      if (!mounted || !_inForeground) return;
      setState(() {
        _camera = next;
        _cameraFailed = false;
      });
    } catch (_) {
      if (mounted) setState(() => _cameraFailed = true);
    } finally {
      _opening = false;
      if (next != null && !identical(next, _camera)) await next.dispose();
    }
  }

  Future<void> _shoot() async {
    final camera = _camera;
    if (camera == null || widget.busy || _capturing) return;
    setState(() => _capturing = true);
    try {
      final photo = await camera.takePicture();
      if (mounted) await widget.onPhoto(photo);
    } on CameraException {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not take the photo. Try again.')),
      );
    } finally {
      if (mounted) setState(() => _capturing = false);
    }
  }

  Future<void> _toggleTorch() async {
    final camera = _camera;
    if (camera == null) return;
    try {
      await camera.setFlashMode(_torch ? FlashMode.off : FlashMode.torch);
      if (mounted) setState(() => _torch = !_torch);
    } on CameraException {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('The flashlight is unavailable.')),
      );
    }
  }

  Future<void> _measure() async {
    final camera = _camera;
    if (camera == null || widget.busy || _capturing || _measuring) return;
    setState(() {
      _measuring = true;
      _camera = null;
      _torch = false;
    });
    try {
      await camera.dispose();
      if (mounted) await widget.onMeasure?.call();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open the measuring camera.')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _measuring = false);
        unawaited(_openCamera());
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final camera = _camera;
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      child: ColoredBox(
        color: AppColors.pine,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (camera != null)
              _preview(camera)
            else
              Center(
                child: _cameraFailed
                    ? const Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                            'Camera unavailable. You can choose a photo from your library.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Colors.white)),
                      )
                    : const CircularProgressIndicator(color: Colors.white),
              ),
            Align(
              alignment: Alignment.topCenter,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    widget.toolbar,
                    IconButton.filledTonal(
                      tooltip: 'Choose a photo',
                      onPressed: widget.busy || _capturing || _measuring
                          ? null
                          : widget.onGallery,
                      icon: const Icon(Icons.photo_library_outlined),
                    ),
                    if (widget.onMeasure != null)
                      IconButton.filledTonal(
                        tooltip: 'Measure portion',
                        onPressed: camera == null || widget.busy || _capturing
                            ? null
                            : _measure,
                        icon: const Icon(Icons.straighten),
                      ),
                    if (camera != null)
                      IconButton.filledTonal(
                        tooltip: 'Toggle flashlight',
                        onPressed:
                            widget.busy || _capturing ? null : _toggleTorch,
                        icon: Icon(_torch
                            ? Icons.flashlight_on
                            : Icons.flashlight_off),
                      ),
                  ],
                ),
              ),
            ),
            Align(
              alignment: Alignment.bottomCenter,
              child: SafeArea(
                top: false,
                minimum: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (widget.busy || _capturing || _measuring)
                      const CircularProgressIndicator(color: Colors.white)
                    else if (camera != null)
                      IconButton(
                        tooltip: widget.prompt,
                        onPressed: _shoot,
                        constraints: const BoxConstraints.tightFor(
                            width: 72, height: 72),
                        color: AppColors.pine,
                        style: IconButton.styleFrom(
                          backgroundColor: AppColors.ivory,
                          shape: const CircleBorder(
                              side:
                                  BorderSide(color: AppColors.gold, width: 3)),
                        ),
                        icon: const Icon(Icons.camera_alt_outlined, size: 28),
                      )
                    else if (_cameraFailed)
                      FilledButton.tonal(
                        onPressed: _openCamera,
                        child: const Text('Retry camera'),
                      ),
                    const SizedBox(height: 8),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: AppColors.pine.withValues(alpha: .86),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 6),
                        child: Text(widget.prompt,
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white)),
                      ),
                    ),
                    if (widget.alternative != null) widget.alternative!,
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _preview(CameraController camera) {
    final ratio = camera.value.aspectRatio;
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    return FittedBox(
      fit: BoxFit.cover,
      child: SizedBox(
        width: landscape ? ratio * 100 : 100,
        height: landscape ? 100 : ratio * 100,
        child: CameraPreview(camera),
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final camera = _camera;
    if (camera != null) unawaited(camera.dispose());
    super.dispose();
  }
}
