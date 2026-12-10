import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:widget_recorder_plus/widget_recorder_plus.dart';
import '../../../../injection_container.dart' as di;
import '../../../message_management/domain/usecases/get_messages.dart';
import '../../../person_management/presentation/cubit/person_cubit.dart';
import '../../../group_management/domain/entities/project.dart';
import '../../../group_management/presentation/cubit/group_cubit.dart';
import '../../../group_management/domain/usecases/get_projects.dart';
import '../../../notification_management/domain/usecases/get_recorded_notification_events.dart';
import '../../../notification_management/domain/usecases/save_recorded_notification_events.dart';
import '../cubit/conversation_replay_cubit.dart';
import '../cubit/conversation_replay_state.dart';
import '../widgets/replay_conversation_view.dart';
import '../widgets/replay_home_view.dart';
import '../../../notification_management/presentation/cubit/simulated_notification_cubit.dart';
import '../../../notification_management/domain/usecases/get_notifications.dart';
import '../widgets/replay_start_selection.dart';
import '../../../../core/services/sound_service.dart';
import '../../data/services/replay_export_service.dart';
import '../../../message_management/domain/entities/message.dart';
import '../widgets/replay_playback_controls.dart';

enum RecordingQuality { p360, p480, p720, p1080, p4k }

extension RecordingQualityLabel on RecordingQuality {
  String get label {
    switch (this) {
      case RecordingQuality.p360:
        return '360p — safest';
      case RecordingQuality.p480:
        return '480p';
      case RecordingQuality.p720:
        return '720p';
      case RecordingQuality.p1080:
        return '1080p';
      case RecordingQuality.p4k:
        return '4K — will likely crash';
    }
  }
}

class ConversationPlaybackPage extends StatefulWidget {
  final String ownerId;
  final SimulatedNotificationCubit notificationCubit;
  const ConversationPlaybackPage(
      {super.key, required this.ownerId, required this.notificationCubit});
  @override
  State<ConversationPlaybackPage> createState() =>
      _ConversationPlaybackPageState();
}

class _ConversationPlaybackPageState extends State<ConversationPlaybackPage> {
  late final ConversationReplayCubit _replayCubit;
  late WidgetRecorderController _recorderController;
  RecordingQuality _currentQ = RecordingQuality.p360;
  final List<String> _chunkPaths = [];
  bool _isChunking = false;
  Timer? _chunkTimer;

  @override
  void initState() {
    super.initState();
    _replayCubit = ConversationReplayCubit(
      notificationCubit: widget.notificationCubit,
      getMessages: di.sl<GetMessages>(),
      getProjects: di.sl<GetProjects>(),
      getNotifications: di.sl<GetNotifications>(),
      getRecordedNotificationEvents: di.sl<GetRecordedNotificationEvents>(),
      saveRecordedNotificationEvents: di.sl<SaveRecordedNotificationEvents>(),
      exportService: di.sl<ReplayExportService>(),
      soundService: di.sl<SoundService>(),
    );
    _replayCubit.showHome();
    _createController(_currentQ);
  }

  void _createController(RecordingQuality q) {
    _currentQ = q;
    _recorderController = WidgetRecorderController(
      recordAudio: false,
      onComplete: (p) async {
        if (_isChunking) {
          // Not final — just one 8s chunk. Save it and start next chunk.
          _chunkPaths.add(p);
          _isChunking = false;
          // Give encoder time to release the finished file before next chunk.
          await Future.delayed(const Duration(milliseconds: 250));
          // Restart with same width as first chunk, not 1.0
          final q = _replayCubit.state.selectedQuality;
          final restartRatio = q == ReplayExportQuality.high
              ? 1.6564 // 1080p exact
              : q == ReplayExportQuality.low
                  ? 0.56 // 360p
                  : 1.1043; // 720p exact
          _recorderController.start(pixelRatio: restartRatio);
        } else {
          _chunkPaths.add(p);
          if (_chunkPaths.length > 1) {
            try {
              final stitched = await di
                  .sl<ReplayExportService>()
                  .stitchChunks(List.of(_chunkPaths));
              _replayCubit.onRecordingCompleted(stitched);
            } catch (e) {
              _replayCubit.onRecordingFailed(e.toString());
            }
          } else {
            _replayCubit.onRecordingCompleted(p);
          }
        }
      },
      onError: (e) {
        _replayCubit.onRecordingFailed(e);
      },
    );
    // 1:1 — what you pick is what it records AND what it exports.
    switch (q) {
      case RecordingQuality.p360:
        _recorderController.applyVideoQuality(VideoQuality.low);
        _replayCubit.setSelectedQuality(ReplayExportQuality.low);
        break;
      case RecordingQuality.p480:
        _recorderController.applyVideoQuality(VideoQuality.low);
        _replayCubit.setSelectedQuality(ReplayExportQuality.low);
        break;
      case RecordingQuality.p720:
        // Chunked 720p: capture at 15 FPS (Low) to stop OOM,
        // still export at Medium bitrate.
        _recorderController.applyVideoQuality(VideoQuality.low);
        _replayCubit.setSelectedQuality(ReplayExportQuality.medium);
        break;
      case RecordingQuality.p1080:
        _recorderController.applyVideoQuality(VideoQuality.high);
        _replayCubit.setSelectedQuality(ReplayExportQuality.high);
        break;
      case RecordingQuality.p4k:
        _recorderController.applyVideoQuality(VideoQuality.high);
        _replayCubit.setSelectedQuality(ReplayExportQuality.ultra);
        break;
    }
  }

  @override
  void dispose() {
    _chunkTimer?.cancel();
    if (_recorderController.isRecording) _recorderController.stop();
    _recorderController.dispose();
    _replayCubit.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
        length: 4,
        child: MultiBlocProvider(
          providers: [
            BlocProvider<GroupCubit>(
                create: (_) => di.sl<GroupCubit>()..loadProjects()),
            BlocProvider<PersonCubit>(
                create: (_) => di.sl<PersonCubit>()..loadPersons()),
            BlocProvider<SimulatedNotificationCubit>.value(
                value: widget.notificationCubit),
            BlocProvider<ConversationReplayCubit>.value(value: _replayCubit),
          ],
          child: BlocConsumer<ConversationReplayCubit, ConversationReplayState>(
            listenWhen: (p, c) =>
                p.recordingStatus != c.recordingStatus ||
                p.finished != c.finished,
            listener: (ctx, state) async {
              if (state.recordingStatus == ReplayRecordingStatus.recording &&
                  _chunkTimer == null) {
                // New recording — clear old chunks, start 18s chunk timer.
                _chunkPaths.clear();
                _chunkTimer = Timer.periodic(
                  const Duration(seconds: 8),
                  (_) async {
                    if (_recorderController.isRecording && !_isChunking) {
                      _isChunking = true;
                      await _recorderController.stop();
                    }
                  },
                );
              }
              if (state.finished && _recorderController.isRecording) {
                _chunkTimer?.cancel();
                _chunkTimer = null;
                await _recorderController.stop();
              }
            },
            builder: (context, replayState) {
              final content = replayState.screen == ReplayScreen.conversation
                  ? _buildConversation(context, replayState)
                  : _buildHome(context, replayState);
              return Scaffold(
                body: Column(children: [
                  Expanded(
                      child: WidgetRecorder(
                          controller: _recorderController, child: content)),
                  if (replayState.screen ==
                      ReplayScreen.conversation) // FIX 2: hide buttons on home
                    ReplayPlaybackControls(
                        state: replayState,
                        replayCubit: _replayCubit,
                        recorderController: _recorderController),
                ]),
              );
            },
          ),
        ));
  }

  Widget _buildHome(BuildContext context, ConversationReplayState replayState) {
    final personState = context.watch<PersonCubit>().state;
    final projectState = context.watch<GroupCubit>().state;
    if (personState is! PersonLoaded || projectState is! ProjectLoaded) {
      return const Center(child: CircularProgressIndicator());
    }
    return ReplayHomeView(
      projects: projectState.projects,
      ownerId: widget.ownerId,
      highlightedProjectId: replayState.highlightedChatProjectId,
      isChatTapPressed:
          replayState.visualInteraction == ReplayVisualInteraction.chatTap,
      onChatTap: (project) => _openReplayConversation(context, project),
    );
  }

  Widget _buildConversation(
      BuildContext context, ConversationReplayState replayState) {
    final projectId = replayState.currentProjectId;
    if (projectId == null) {
      return const Center(child: Text('Conversation not selected.'));
    }
    final projectState = context.watch<GroupCubit>().state;
    final personState = context.watch<PersonCubit>().state;
    if (projectState is! ProjectLoaded || personState is! PersonLoaded) {
      return const Center(child: CircularProgressIndicator());
    }
    Project? project;
    for (final item in projectState.projects) {
      if (item.id == projectId) {
        project = item;
        break;
      }
    }
    if (project == null) return const Center(child: Text('Project not found.'));
    return ReplayConversationView(
      project: project,
      persons: personState.persons,
      replayCubit: _replayCubit,
      state: replayState,
      recorderController: _recorderController,
      onBack: () {
        context.read<SimulatedNotificationCubit>().clear();
        _replayCubit.showHome();
      },
    );
  }

  Future<void> _openReplayConversation(
      BuildContext context, Project project) async {
    final personState = context.read<PersonCubit>().state;
    if (personState is! PersonLoaded) return;
    final projectsResult = await di.sl<GetProjects>()();
    if (!mounted) return;
    projectsResult.fold(
        (f) => ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(f.message))),
        (allProjects) async {
      final List<Message> allMessages = [];
      for (final p in allProjects.where((p) => p.ownerId == widget.ownerId)) {
        final res = await di.sl<GetMessages>()(p.id).first;
        res.fold((_) {}, (msgs) => allMessages.addAll(msgs));
      }
      allMessages.sort((a, b) => a.createdAt.compareTo(b.createdAt));
      final clickedMessages =
          allMessages.where((m) => m.projectId == project.id).toList();
      if (clickedMessages.isEmpty) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('This conversation has no messages to replay.')));
        return;
      }
      await _replayCubit.load(
          // FIX 3: added await - was racing and resetting to home
          allMessages,
          widget.ownerId,
          personState.persons,
          project.id);
      final selection =
          await showReplayStartSelection(context, allMessages, project.id);
      if (!mounted || selection == null) return;
      if (selection.choice == ReplayStartChoice.time) {
        final t = selection.startTime;
        if (t != null) _replayCubit.setReplayStartTime(t);
      } else {
        final mid = selection.messageId;
        if (mid != null) _replayCubit.setReplayStartMessage(mid);
      }
      _replayCubit.openConversation(
          project.id); // FIX 4: open directly, no highlight timer
    });
  }
}
