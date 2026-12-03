import 'dart:convert';
import 'package:medday_flow/services/native_preferences_service.dart';
import 'package:medday_flow/utils/catalog.dart';

class TaskTemplate {
  final String id;
  final String title;
  final int? estimatedMinutes;
  final String? categoryTag;
  final bool isSequential;
  final List<String> steps;

  const TaskTemplate({
    required this.id,
    required this.title,
    this.estimatedMinutes,
    this.categoryTag,
    this.isSequential = false,
    this.steps = const [],
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'title': title,
        if (estimatedMinutes != null) 'estimatedMinutes': estimatedMinutes,
        if (categoryTag != null) 'categoryTag': categoryTag,
        'isSequential': isSequential,
        'steps': steps,
      };

  factory TaskTemplate.fromMap(Map<String, dynamic> map) {
    return TaskTemplate(
      id: (map['id'] as String?) ??
          'tpl_${DateTime.now().microsecondsSinceEpoch}',
      title: (map['title'] as String?) ?? '',
      estimatedMinutes: (map['estimatedMinutes'] as num?)?.toInt(),
      categoryTag: map['categoryTag'] as String?,
      isSequential: map['isSequential'] == true,
      steps: (map['steps'] is List)
          ? (map['steps'] as List).map((e) => e.toString()).toList()
          : const [],
    );
  }

  List<TaskSubtask> buildSubtasks() {
    final now = DateTime.now().microsecondsSinceEpoch;
    return [
      for (int i = 0; i < steps.length; i++)
        TaskSubtask(id: 'sub_${now}_$i', title: steps[i]),
    ];
  }
}

class TaskTemplateStore {
  static const String _prefsKeyUserTemplates = 'user_task_templates_json';

  static const List<TaskTemplate> builtInTemplates = [
    TaskTemplate(
      id: 'builtin_weekly_review',
      title: 'Weekly Review',
      estimatedMinutes: 45,
      categoryTag: 'work',
      isSequential: true,
      steps: [
        'Clear inbox & capture loose notes',
        'Review completed tasks & wins',
        'Triage overdue & rollover tasks',
        'Pick top 3 priorities for next week',
      ],
    ),
    TaskTemplate(
      id: 'builtin_deep_work',
      title: 'Deep Work Setup',
      estimatedMinutes: 60,
      categoryTag: 'work',
      isSequential: true,
      steps: [
        'Silence notifications & enable Focus mode',
        'Define single concrete deliverable',
        'Run 45m uninterrupted focus sprint',
      ],
    ),
    TaskTemplate(
      id: 'builtin_travel_packing',
      title: 'Travel Packing',
      estimatedMinutes: 30,
      categoryTag: 'personal',
      isSequential: false,
      steps: [
        'Passport, ID & boarding pass',
        'Medications & daily essentials',
        'Chargers & power adapter',
        'Clothing & toiletries',
      ],
    ),
  ];

  static Future<List<TaskTemplate>> loadAllTemplates() async {
    final prefs = await NativePreferencesService.getInstance();
    final raw = prefs.getString(_prefsKeyUserTemplates);
    final List<TaskTemplate> custom = [];
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map) {
              custom.add(
                TaskTemplate.fromMap(Map<String, dynamic>.from(item)),
              );
            }
          }
        }
      } catch (_) {}
    }
    return [...builtInTemplates, ...custom];
  }

  static Future<void> saveUserTemplate(TaskTemplate template) async {
    final prefs = await NativePreferencesService.getInstance();
    final raw = prefs.getString(_prefsKeyUserTemplates);
    final List<Map<String, dynamic>> list = [];
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map) {
              list.add(Map<String, dynamic>.from(item));
            }
          }
        }
      } catch (_) {}
    }
    list.add(template.toMap());
    await prefs.setString(_prefsKeyUserTemplates, jsonEncode(list));
  }
}
