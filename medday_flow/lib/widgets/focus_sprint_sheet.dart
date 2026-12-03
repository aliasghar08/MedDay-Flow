import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:medday_flow/providers/task_provider.dart';
import 'package:medday_flow/services/native_siri_service.dart';
import 'package:medday_flow/utils/catalog.dart';

/// Clean Focus Sprint countdown timer sheet with Pomodoro/custom presets,
/// haptic completion feedback, 1-tap Complete Task, and iOS Live Activity bridge.
class FocusSprintSheet extends StatefulWidget {
  final Task task;
  final TaskProvider taskProvider;

  const FocusSprintSheet({
    super.key,
    required this.task,
    required this.taskProvider,
  });

  static Future<void> show(
    BuildContext context, {
    required Task task,
    required TaskProvider taskProvider,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => FocusSprintSheet(task: task, taskProvider: taskProvider),
    );
  }

  @override
  State<FocusSprintSheet> createState() => _FocusSprintSheetState();
}

class _FocusSprintSheetState extends State<FocusSprintSheet> {
  late int _selectedMinutes;
  late int _remainingSeconds;
  Timer? _timer;
  bool _isRunning = false;

  @override
  void initState() {
    super.initState();
    _selectedMinutes = widget.task.estimatedMinutes ?? 25;
    _remainingSeconds = _selectedMinutes * 60;
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _selectPreset(int minutes) {
    _timer?.cancel();
    setState(() {
      _isRunning = false;
      _selectedMinutes = minutes;
      _remainingSeconds = minutes * 60;
    });
  }

  void _toggleTimer() {
    if (_isRunning) {
      _timer?.cancel();
      setState(() => _isRunning = false);
      return;
    }

    setState(() => _isRunning = true);
    NativeSiriService.startTaskFocusLiveActivity(
      taskId: widget.task.docId ?? widget.task.title,
      taskTitle: widget.task.title,
      durationMinutes: (_remainingSeconds / 60).ceil().clamp(1, 240),
    );

    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_remainingSeconds <= 1) {
        t.cancel();
        HapticFeedback.heavyImpact();
        setState(() {
          _remainingSeconds = 0;
          _isRunning = false;
        });
      } else {
        setState(() {
          _remainingSeconds--;
        });
      }
    });
  }

  String _formatClock(int totalSeconds) {
    final m = (totalSeconds ~/ 60).toString().padLeft(2, '0');
    final s = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Future<void> _completeTask() async {
    _timer?.cancel();
    await HapticFeedback.mediumImpact();
    if (widget.task.docId != null) {
      widget.taskProvider.updateTaskOptimistically(
        widget.task.docId!,
        true,
        DateTime.now(),
      );
    }
    await NativeSiriService.endTaskFocusLiveActivity(
      taskId: widget.task.docId ?? widget.task.title,
    );
    if (!mounted) return;
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final total = (_selectedMinutes * 60).clamp(1, 86400);
    final progress = 1.0 - (_remainingSeconds / total);
    final presets = <int>{
      15,
      25,
      45,
      if (widget.task.estimatedMinutes != null) widget.task.estimatedMinutes!,
    }.toList()
      ..sort();

    return Container(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF161922) : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border.all(
          color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: isDark ? Colors.white24 : Colors.grey.shade300,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 14),
          const Text(
            'Focus Sprint',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: Color(0xFF2563EB),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            widget.task.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: isDark ? Colors.white : const Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: 150,
            height: 150,
            child: Stack(
              alignment: Alignment.center,
              children: [
                SizedBox(
                  width: 150,
                  height: 150,
                  child: CircularProgressIndicator(
                    value: progress.clamp(0.0, 1.0),
                    strokeWidth: 8,
                    backgroundColor:
                        isDark ? Colors.white12 : const Color(0xFFE2E8F0),
                    valueColor: const AlwaysStoppedAnimation<Color>(
                      Color(0xFF2563EB),
                    ),
                  ),
                ),
                Text(
                  _formatClock(_remainingSeconds),
                  style: TextStyle(
                    fontSize: 32,
                    fontWeight: FontWeight.w800,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: isDark ? Colors.white : const Color(0xFF0F172A),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            children: presets.map((m) {
              final selected = _selectedMinutes == m;
              return ChoiceChip(
                label: Text(m == 25 ? '25m Pomodoro' : '${m}m'),
                selected: selected,
                onSelected: (_) => _selectPreset(m),
              );
            }).toList(),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _toggleTimer,
                  icon: Icon(_isRunning ? Icons.pause_rounded : Icons.play_arrow_rounded),
                  label: Text(_isRunning ? 'Pause' : 'Start'),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.icon(
                  onPressed: _completeTask,
                  icon: const Icon(Icons.check_rounded),
                  label: const Text('Complete Task'),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF10B981),
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
