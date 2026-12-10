import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:widget_recorder_plus/widget_recorder_plus.dart';

import '../cubit/conversation_replay_cubit.dart';
import '../cubit/conversation_replay_state.dart';

enum _RecordingQualityOption { p360, p480, p720, p1080, p4k }

class ReplayPlaybackControls extends StatefulWidget {
  final ConversationReplayState state;
  final ConversationReplayCubit replayCubit;
  final WidgetRecorderController recorderController;

  const ReplayPlaybackControls({
    super.key,
    required this.state,
    required this.replayCubit,
    required this.recorderController,
  });

  @override
  State<ReplayPlaybackControls> createState() => _ReplayPlaybackControlsState();
}

class _ReplayPlaybackControlsState extends State<ReplayPlaybackControls> {
  BuildContext? _exportCtx;
  double _selectedPixelRatio = 0.56; // 360p default — safest

  @override
  void didUpdateWidget(covariant ReplayPlaybackControls oldWidget) {
    super.didUpdateWidget(oldWidget);

    final wasRecorded =
        oldWidget.state.recordingStatus == ReplayRecordingStatus.recorded;

    final isRecorded =
        widget.state.recordingStatus == ReplayRecordingStatus.recorded;

    final wasExporting =
        oldWidget.state.recordingStatus == ReplayRecordingStatus.exporting;

    final isExporting =
        widget.state.recordingStatus == ReplayRecordingStatus.exporting;

    final wasExported =
        oldWidget.state.recordingStatus == ReplayRecordingStatus.exported;

    final isExported =
        widget.state.recordingStatus == ReplayRecordingStatus.exported;

    final wasFailed =
        oldWidget.state.recordingStatus == ReplayRecordingStatus.failed;

    final isFailed =
        widget.state.recordingStatus == ReplayRecordingStatus.failed;

    if (!wasRecorded && isRecorded) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _showPostRecordDialog();
      });
    }

    if (!wasExporting && isExporting) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _showExportingDialog();
      });
    }

    if (!wasExported && isExported) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _closeExporting();

        final path = widget.state.exportedPath;
        if (path != null) {
          _showSuccess(path);
        }
      });
    }

    if (!wasFailed && isFailed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _closeExporting();

        if (!mounted) return;

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              widget.state.recordingError ?? 'Recording/export failed.',
            ),
            backgroundColor: Colors.red,
          ),
        );
      });
    }
  }

  Future<_RecordingQualityOption?> _askRecordingQuality() {
    return showDialog<_RecordingQualityOption>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Recording quality'),
        children: [
          SimpleDialogOption(
            child: const Text('360p — safest'),
            onPressed: () => Navigator.pop(ctx, _RecordingQualityOption.p360),
          ),
          SimpleDialogOption(
            child: const Text('480p'),
            onPressed: () => Navigator.pop(ctx, _RecordingQualityOption.p480),
          ),
          SimpleDialogOption(
            child: const Text('720p'),
            onPressed: () => Navigator.pop(ctx, _RecordingQualityOption.p720),
          ),
          SimpleDialogOption(
            child: const Text('1080p'),
            onPressed: () => Navigator.pop(ctx, _RecordingQualityOption.p1080),
          ),
          SimpleDialogOption(
            child: const Text('4K — will likely crash'),
            onPressed: () => Navigator.pop(ctx, _RecordingQualityOption.p4k),
          ),
        ],
      ),
    );
  }

  void _applyRecordingQuality(_RecordingQualityOption q) {
    // 1:1 — what you pick is what it records AND what it exports.
    // No dispose / recreate — apply to the SAME controller this file already holds.
    switch (q) {
      case _RecordingQualityOption.p360:
        widget.recorderController.applyVideoQuality(VideoQuality.low);
        widget.replayCubit.setSelectedQuality(ReplayExportQuality.low);
        _selectedPixelRatio = 0.56; // ~360x738, ~1.0MB per frame, not 3.3MB
        break;
      case _RecordingQualityOption.p480:
        widget.recorderController.applyVideoQuality(VideoQuality.low);
        widget.replayCubit.setSelectedQuality(ReplayExportQuality.low);
        _selectedPixelRatio = 0.75; // ~480x984
        break;
      case _RecordingQualityOption.p720:
        widget.recorderController.applyVideoQuality(VideoQuality.medium);
        widget.recorderController.fps = 15; // 8 Mbps bitrate, 15 FPS
        widget.replayCubit.setSelectedQuality(ReplayExportQuality.medium);
        _selectedPixelRatio = 1.1043; // exact 720 wide: 720 / 652, no resize
        break;
      case _RecordingQualityOption.p1080:
        widget.recorderController.applyVideoQuality(VideoQuality.high);
        widget.recorderController.fps = 15; // 20 Mbps bitrate, 15 FPS
        widget.replayCubit.setSelectedQuality(ReplayExportQuality.high);
        _selectedPixelRatio = 1.6564; // exact 1080 wide: 1080 / 652, no resize
        break;
      case _RecordingQualityOption.p4k:
        widget.recorderController.applyVideoQuality(VideoQuality.high);
        widget.replayCubit.setSelectedQuality(ReplayExportQuality.ultra);
        _selectedPixelRatio = 2.0; // ~1280x2624, will likely still crash
        break;
    }
  }

  Future<void> _showPlayOptionsDialog() async {
    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dCtx) => AlertDialog(
        title: const Text('Replay'),
        content: const Text(
          'Would you like to record this conversation as well?',
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(dCtx).pop();

              widget.replayCubit.play();
            },
            child: const Text('No, just replay'),
          ),
          FilledButton(
            onPressed: () async {
              Navigator.of(dCtx).pop();

              final picked = await _askRecordingQuality();
              if (picked == null) return;
              _applyRecordingQuality(picked);

              await _startRecordingReplay();
            },
            child: const Text('Yes'),
          ),
        ],
      ),
    );
  }

  Future<void> _startRecordingReplay() async {
    if (!mounted) return;

    try {
      widget.replayCubit.prepareRecordingAudioTracking();

      if (!widget.recorderController.isRecording) {
        await widget.recorderController.start(
          pixelRatio: _selectedPixelRatio,
        );
      }

      if (!widget.recorderController.isRecording) {
        return;
      }

      await widget.replayCubit.startRecordReplay();
    } catch (e) {
      if (widget.recorderController.isRecording) {
        await widget.recorderController.stop();
      }

      widget.replayCubit.onRecordingFailed(e.toString());
    }
  }

  void _showExportingDialog() {
    if (!mounted) return;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dCtx) {
        _exportCtx = dCtx;

        return const AlertDialog(
          title: Text('Saving video...'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              LinearProgressIndicator(),
              SizedBox(height: 16),
              Text(
                'Please wait while your video is saved.',
              ),
            ],
          ),
        );
      },
    );
  }

  void _closeExporting() {
    if (_exportCtx != null) {
      final navigator = Navigator.of(_exportCtx!);

      if (navigator.canPop()) {
        navigator.pop();
      }
    }

    _exportCtx = null;
  }

  Future<void> _showPostRecordDialog() async {
    if (!mounted) return;

    final tempPath = widget.state.recordedTempPath;

    if (tempPath == null || tempPath.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Recording completed, but no video file was produced.'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dCtx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.check_circle, color: Colors.green),
            SizedBox(width: 8),
            Expanded(
              child: Text('Recording Complete'),
            ),
          ],
        ),
        content: const Text(
          'Would you like to download/save the recorded video?',
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(dCtx).pop();
            },
            child: const Text('No'),
          ),
          FilledButton.icon(
            icon: const Icon(Icons.download),
            label: const Text('Yes'),
            onPressed: () {
              Navigator.of(dCtx).pop();
              widget.replayCubit.exportRecordedVideo();
            },
          ),
        ],
      ),
    );
  }

  Future<void> _showSuccess(String path) async {
    if (!mounted) return;

    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dCtx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.check_circle, color: Colors.green),
            SizedBox(width: 8),
            Expanded(
              child: Text('Video Saved'),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Video saved at:'),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.grey.shade100,
                borderRadius: BorderRadius.circular(8),
              ),
              child: SelectableText(
                path,
                style: const TextStyle(
                  fontSize: 12,
                  fontFamily: 'monospace',
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dCtx).pop(),
            child: const Text('Close'),
          ),
          FilledButton.icon(
            icon: const Icon(Icons.play_arrow),
            label: const Text('Open'),
            onPressed: () async {
              Navigator.of(dCtx).pop();
              await OpenFilex.open(path);
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.state;

    final isRec = s.recordingStatus == ReplayRecordingStatus.recording;

    final isExp = s.recordingStatus == ReplayRecordingStatus.exporting;

    return SafeArea(
      top: false,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 6,
        ),
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border(
            top: BorderSide(
              color: Colors.grey.shade300,
            ),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              iconSize: 32,
              icon: const Icon(Icons.play_arrow),
              onPressed:
                  s.playing || isRec || isExp ? null : _showPlayOptionsDialog,
            ),
            const SizedBox(width: 8),
            IconButton(
              iconSize: 32,
              icon: const Icon(Icons.pause),
              onPressed: s.playing ? () => widget.replayCubit.pause() : null,
            ),
            const SizedBox(width: 8),
            IconButton(
              iconSize: 32,
              icon: const Icon(Icons.stop),
              onPressed: () async {
                widget.replayCubit.stop();

                if (widget.recorderController.isRecording) {
                  await widget.recorderController.stop();
                }

                widget.replayCubit.resetRecording();
              },
            ),
            const SizedBox(width: 12),
            FilledButton.icon(
              icon: Icon(
                isRec
                    ? Icons.videocam
                    : isExp
                        ? Icons.hourglass_top
                        : Icons.fiber_manual_record,
                color: isRec ? Colors.red : null,
              ),
              label: Text(
                isRec
                    ? 'Recording...'
                    : isExp
                        ? 'Saving...'
                        : 'Record Replay',
              ),
              onPressed:
                  s.playing || isRec || isExp ? null : _showPlayOptionsDialog,
            ),
          ],
        ),
      ),
    );
  }
}
