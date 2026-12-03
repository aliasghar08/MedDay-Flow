import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:medday_flow/providers/task_provider.dart';
import 'package:medday_flow/services/native_speech_service.dart';
import 'package:medday_flow/services/on_device_ml_service.dart';
import 'package:medday_flow/utils/task_nlp_parser.dart';

/// Multi-line Brain Dump & Voice Dictation bottom sheet.
class BrainDumpSheet extends StatefulWidget {
  final TaskProvider taskProvider;

  const BrainDumpSheet({super.key, required this.taskProvider});

  static Future<void> show(
    BuildContext context, {
    required TaskProvider taskProvider,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => BrainDumpSheet(taskProvider: taskProvider),
    );
  }

  @override
  State<BrainDumpSheet> createState() => _BrainDumpSheetState();
}

class _BrainDumpSheetState extends State<BrainDumpSheet> {
  final TextEditingController _controller = TextEditingController();
  List<TaskNlpParseResult> _parsedItems = [];
  Timer? _aiDebounce;
  int _nlpRequestSeq = 0;
  bool _isListening = false;
  bool _isSaving = false;

  @override
  void dispose() {
    _aiDebounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _reparse(String text) {
    final items = TaskNlpParser.parseMultiLine(text);
    setState(() {
      _parsedItems = items;
    });
    _aiDebounce?.cancel();
    final reqSeq = ++_nlpRequestSeq;
    if (items.isEmpty) return;
    _aiDebounce = Timer(const Duration(milliseconds: 220), () async {
      final needsAiIndices = <int>[];
      final titlesToPredict = <String>[];
      for (int i = 0; i < items.length; i++) {
        final item = items[i];
        if (item.categoryTag == null ||
            item.priority == null ||
            item.estimatedMinutes == null) {
          needsAiIndices.add(i);
          titlesToPredict.add(item.cleanTitle);
        }
      }
      if (titlesToPredict.isEmpty) return;

      final predictions =
          await OnDeviceMlService.predictTaskNlpBatch(titlesToPredict);
      if (!mounted || reqSeq != _nlpRequestSeq) return;

      final enriched = List<TaskNlpParseResult>.from(items);
      for (int k = 0; k < needsAiIndices.length && k < predictions.length; k++) {
        final idx = needsAiIndices[k];
        final item = items[idx];
        final ai = predictions[k];
        enriched[idx] = TaskNlpParseResult(
          cleanTitle: item.cleanTitle,
          date: item.date,
          dateLabel: item.dateLabel,
          scheduledTimeMinutes: item.scheduledTimeMinutes,
          timeLabel: item.timeLabel,
          priority: item.priority ?? ai.priority,
          estimatedMinutes: item.estimatedMinutes ?? ai.estimatedMinutes,
          durationLabel: item.durationLabel ?? '✨ ~${ai.estimatedMinutes}m',
          categoryTag: item.categoryTag ?? '✨ ${ai.categoryTag}',
          recurrenceType: item.recurrenceType,
          recurrenceWeekdays: item.recurrenceWeekdays,
          weeklyTargetCount: item.weeklyTargetCount,
          recurrenceLabel: item.recurrenceLabel,
        );
      }
      setState(() => _parsedItems = enriched);
    });
  }

  Future<void> _toggleDictation() async {
    if (_isListening) {
      final text = await NativeSpeechService.stopListening();
      if (!mounted) return;
      setState(() => _isListening = false);
      if (text != null && text.isNotEmpty) {
        final combined = _controller.text.trim().isEmpty
            ? text
            : '${_controller.text.trim()}\n$text';
        _controller.text = combined;
        _reparse(combined);
      }
      return;
    }

    setState(() => _isListening = true);
    final transcript = await NativeSpeechService.startListening();
    if (!mounted) return;
    setState(() => _isListening = false);

    if (transcript != null && transcript.isNotEmpty) {
      final combined = _controller.text.trim().isEmpty
          ? transcript
          : '${_controller.text.trim()}\n$transcript';
      _controller.text = combined;
      _reparse(combined);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Speech recognition unavailable or no speech detected.'),
        ),
      );
    }
  }

  Future<void> _commitAll() async {
    if (_parsedItems.isEmpty || _isSaving) return;
    setState(() => _isSaving = true);
    try {
      await HapticFeedback.mediumImpact();
      final created = await widget.taskProvider.addTasksBatch(_parsedItems);
      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Added ${created.length} tasks from Brain Dump.')),
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  void _removeAttribute(int index, String attr) {
    final item = _parsedItems[index];
    setState(() {
      _parsedItems[index] = TaskNlpParseResult(
        cleanTitle: item.cleanTitle,
        date: attr == 'date' ? null : item.date,
        dateLabel: attr == 'date' ? null : item.dateLabel,
        scheduledTimeMinutes:
            attr == 'time' ? null : item.scheduledTimeMinutes,
        timeLabel: attr == 'time' ? null : item.timeLabel,
        priority: attr == 'priority' ? null : item.priority,
        estimatedMinutes:
            attr == 'duration' ? null : item.estimatedMinutes,
        durationLabel: attr == 'duration' ? null : item.durationLabel,
        categoryTag: attr == 'tag' ? null : item.categoryTag,
        recurrenceType: attr == 'recurrence' ? null : item.recurrenceType,
        recurrenceWeekdays:
            attr == 'recurrence' ? const [] : item.recurrenceWeekdays,
        weeklyTargetCount:
            attr == 'recurrence' ? null : item.weeklyTargetCount,
        recurrenceLabel: attr == 'recurrence' ? null : item.recurrenceLabel,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Container(
      padding: EdgeInsets.fromLTRB(18, 12, 18, 18 + bottomInset),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF161922) : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border.all(
          color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
        ),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.85,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: isDark ? Colors.white24 : Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                const Icon(Icons.psychology_alt_rounded, color: Color(0xFF2563EB)),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Multi-Line Brain Dump',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                  ),
                ),
                IconButton.filledTonal(
                  onPressed: _toggleDictation,
                  icon: Icon(
                    _isListening ? Icons.stop_rounded : Icons.mic_rounded,
                    color: _isListening ? Colors.red : const Color(0xFF2563EB),
                  ),
                  tooltip: _isListening ? 'Stop Dictation' : 'Hold / Tap to Dictate',
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _controller,
              maxLines: 4,
              minLines: 3,
              onChanged: _reparse,
              decoration: const InputDecoration(
                hintText:
                    'Paste bullets or type:\nCall bank tomorrow 10am !high\nBuy groceries #personal 30m',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            if (_parsedItems.isNotEmpty) ...[
              Text(
                'Preview (${_parsedItems.length} tasks)',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.grey.shade300 : const Color(0xFF334155),
                ),
              ),
              const SizedBox(height: 6),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: _parsedItems.length,
                  itemBuilder: (ctx, i) {
                    final item = _parsedItems[i];
                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: isDark
                            ? const Color(0xFF1E222D)
                            : const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: isDark
                              ? Colors.white12
                              : const Color(0xFFE2E8F0),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  item.cleanTitle,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.close_rounded, size: 16),
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 24,
                                  minHeight: 24,
                                ),
                                onPressed: () => setState(
                                  () => _parsedItems.removeAt(i),
                                ),
                              ),
                            ],
                          ),
                          if (item.hasAnyMetadata) ...[
                            const SizedBox(height: 4),
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              children: [
                                if (item.dateLabel != null)
                                  _chip(item.dateLabel!, () => _removeAttribute(i, 'date')),
                                if (item.timeLabel != null)
                                  _chip(item.timeLabel!, () => _removeAttribute(i, 'time')),
                                if (item.priority != null)
                                  _chip(item.priority!.toUpperCase(), () => _removeAttribute(i, 'priority')),
                                if (item.durationLabel != null)
                                  _chip(item.durationLabel!, () => _removeAttribute(i, 'duration')),
                                if (item.categoryTag != null)
                                  _chip('#${item.categoryTag}', () => _removeAttribute(i, 'tag')),
                              ],
                            ),
                          ],
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _parsedItems.isEmpty || _isSaving ? null : _commitAll,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: Text(
                  _isSaving
                      ? 'Saving...'
                      : 'Add All (${_parsedItems.length}) Tasks',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _chip(String label, VoidCallback onRemove) {
    return InputChip(
      label: Text(label, style: const TextStyle(fontSize: 10)),
      deleteIcon: const Icon(Icons.close_rounded, size: 12),
      onDeleted: onRemove,
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: EdgeInsets.zero,
    );
  }
}
