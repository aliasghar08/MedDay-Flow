import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:medday_flow/widgets/ad_banner_widget.dart';
import 'package:medday_flow/widgets/native_ad_card_widget.dart';
import 'package:medday_flow/widgets/charts/custom_charts.dart';
import 'package:medday_flow/widgets/premium_animations.dart';
import 'package:flutter/material.dart';

class DailyTasksStats extends StatefulWidget {
  const DailyTasksStats({super.key});

  @override
  State<DailyTasksStats> createState() => _DailyTasksStatsState();
}

class _DailyTasksStatsState extends State<DailyTasksStats> {
  User? user;
  bool isLoading = true;
  List<Map<String, dynamic>> rawTasks = [];

  int totalTasks = 0;
  int completedTasks = 0;
  double completionRate = 0;
  int currentStreak = 0;
  int longestStreak = 0;
  int overdueTasks = 0;

  Map<String, int> completedLast7Days = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      user = FirebaseAuth.instance.currentUser;
      if (user != null) {
        await fetchTaskStats(user!);
      } else {
        if (mounted) setState(() => isLoading = false);
      }
    });
  }

  Future<void> fetchTaskStats(User user) async {
    setState(() => isLoading = true);
    try {
      final query = FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .collection('tasks')
          .where('taskType', isEqualTo: 'DailyTask')
          .limit(200);

      QuerySnapshot<Map<String, dynamic>> snapshot;
      try {
        snapshot = await query.get(const GetOptions(source: Source.cache));
        if (snapshot.docs.isEmpty) {
          snapshot = await query.get();
        }
      } catch (_) {
        snapshot = await query.get();
      }

      final filteredTasks =
          snapshot.docs.where((doc) {
            final data = doc.data();
            return data.containsKey('taskType') &&
                data['taskType'] == 'DailyTask';
          }).toList();

      final tasks =
          filteredTasks.map((doc) {
            final data = doc.data();
            data['id'] = doc.id;
            return data;
          }).toList();

      debugPrint("✅ Fetched ${tasks.length} daily tasks");

      setState(() {
        rawTasks = tasks;
        processStats();
      });
    } catch (e) {
      debugPrint("🔥 Error fetching daily task stats: $e");
    } finally {
      if (mounted) setState(() => isLoading = false);
    }
  }

  void processStats() {
    if (rawTasks.isEmpty) {
      debugPrint("📭 No tasks to process");
      return;
    }

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    // Filter only DailyTasks
    final dailyTasks =
        rawTasks.where((task) => task['taskType'] == 'DailyTask').toList();

    totalTasks = dailyTasks.length;

    final attemptedTasks = dailyTasks.where((task) {
      return task['completedAt'] != null;
    }).toList();

    completedTasks = attemptedTasks.length;
    completionRate = totalTasks > 0 ? completedTasks / totalTasks : 0;

    // Count overdue DailyTasks (task date < today and no completionStamps)
    overdueTasks =
        dailyTasks.where((task) {
          final taskDate = task['date'];
          if (taskDate is! Timestamp) return false;

          final date = taskDate.toDate();
          final taskDay = DateTime(date.year, date.month, date.day);

          final isIncomplete =
              !(task.containsKey('completionStamps') &&
                  (task['completionStamps'] as List).isNotEmpty);

          return taskDay.isBefore(today) && isIncomplete;
        }).length;

    calculateStreaks(today);
    calculate7DayBarChartData(today);
  }

  void calculateStreaks(DateTime today) {
    final completedDates = <DateTime>{};

    for (final task in rawTasks) {
      if (task['completionStamps'] != null &&
          task['completionStamps'] is List) {
        final stamps = task['completionStamps'] as List;
        for (var stamp in stamps) {
          if (stamp is Timestamp) {
            final completedDate = stamp.toDate();
            completedDates.add(
              DateTime(
                completedDate.year,
                completedDate.month,
                completedDate.day,
              ),
            );
          }
        }
      }
    }

    int streak = 0;
    DateTime currentDay = today;
    while (completedDates.contains(currentDay)) {
      streak++;
      currentDay = currentDay.subtract(const Duration(days: 1));
    }
    currentStreak = streak;

    final sortedDates = completedDates.toList()..sort();
    int maxStreak = 0;

    if (sortedDates.isNotEmpty) {
      int currentStreakCount = 1;
      maxStreak = 1;

      for (int i = 1; i < sortedDates.length; i++) {
        final difference = sortedDates[i].difference(sortedDates[i - 1]).inDays;
        if (difference == 1) {
          currentStreakCount++;
          if (currentStreakCount > maxStreak) maxStreak = currentStreakCount;
        } else if (difference > 1) {
          currentStreakCount = 1;
        }
      }
    }

    longestStreak = maxStreak;
  }

  void calculate7DayBarChartData(DateTime today) {
    completedLast7Days.clear();

    for (int i = 6; i >= 0; i--) {
      final day = today.subtract(Duration(days: i));
      final key = formatDateKey(day);
      completedLast7Days[key] = 0;
    }

    for (var task in rawTasks) {
      if (task['completionStamps'] != null &&
          task['completionStamps'] is List) {
        final stamps = task['completionStamps'] as List;
        for (var stamp in stamps) {
          if (stamp is Timestamp) {
            final completedDate = stamp.toDate();
            final taskDay = DateTime(
              completedDate.year,
              completedDate.month,
              completedDate.day,
            );
            final key = formatDateKey(taskDay);

            if (completedLast7Days.containsKey(key)) {
              completedLast7Days[key] = completedLast7Days[key]! + 1;
            }
          }
        }
      }
    }
  }

  List<CustomPieSliceData> generatePieChartData(int completed, int total) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    if (total == 0) {
      return [
        CustomPieSliceData(
          value: 100,
          color: colorScheme.secondary,
          title: 'No data',
          radius: 50,
          titleStyle: theme.textTheme.bodyMedium?.copyWith(
            color: colorScheme.onSecondary,
          ),
        ),
      ];
    }

    final int incomplete = total - completed;
    final double completedPercent = (completed / total) * 100;
    final double incompletePercent = (incomplete / total) * 100;

    return [
      CustomPieSliceData(
        value: completedPercent > 0 ? completedPercent : 0.001,
        color: Colors.green,
        title: '${completedPercent.toStringAsFixed(1)}%',
        radius: 50,
        titleStyle: theme.textTheme.bodyMedium?.copyWith(
          color: Colors.white,
          fontWeight: FontWeight.bold,
        ),
      ),
      CustomPieSliceData(
        value: incompletePercent > 0 ? incompletePercent : 0.001,
        color: Colors.red,
        title: '${incompletePercent.toStringAsFixed(1)}%',
        radius: 50,
        titleStyle: theme.textTheme.bodyMedium?.copyWith(
          color: Colors.white,
          fontWeight: FontWeight.bold,
        ),
      ),
    ];
  }

  String formatDateKey(DateTime date) {
    return "${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}";
  }

  String _getWeekdayAbbreviation(int weekday) {
    const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return weekdays[weekday - 1];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final textStyle = theme.textTheme;

    return Scaffold(
      appBar: AppBar(title: const Text("Daily Tasks Performance"), centerTitle: true),
      body:
          isLoading
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                shrinkWrap: true,
                physics: const ClampingScrollPhysics(),
                padding: const EdgeInsets.all(16),
                children: [
                  StaggeredColumn(
                    children: [
                      buildStatCard("📋 Daily Tasks", totalTasks.toString()),
                      buildStatCard("✅ Completed", completedTasks.toString()),
                      buildStatCard(
                        "📊 Completion Rate",
                        totalTasks > 0
                            ? "${(completionRate * 100).toStringAsFixed(1)}%"
                            : "0%",
                      ),
                      buildStatCard("🔥 Current Streak", "$currentStreak days"),
                      buildStatCard("🏆 Longest Streak", "$longestStreak days"),
                      buildStatCard("⚠️ Overdue Tasks", overdueTasks.toString()),
                    ],
                  ),
                  const SizedBox(height: 20),
                  Text(
                    "📈 Daily Task Completion",
                    style: textStyle.titleMedium,
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 200,
                    child: CustomPieChart(
                      sections: generatePieChartData(
                        completedTasks,
                        totalTasks,
                      ),
                      centerSpaceRadius: 40,
                      sectionsSpace: 3,
                    ),
                  ),
                  const NativeAdCardWidget(variant: NativeCardVariant.auto),
                  const SizedBox(height: 12),
                  Text(
                    "Completed Daily Tasks (Last 7 Days)",
                    style: textStyle.titleMedium,
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 250,
                    child: CustomBarChart(
                      barGroups: List.generate(7, (index) {
                        final date = DateTime.now().subtract(
                          Duration(days: 6 - index),
                        );
                        final key = formatDateKey(date);
                        final count = completedLast7Days[key] ?? 0;
                        final weekday = _getWeekdayAbbreviation(date.weekday);
                        return CustomBarGroupData(
                          x: index,
                          label: weekday,
                          barRods: [
                            CustomBarRodData(
                              toY: count.toDouble(),
                              width: 20,
                              color: Colors.blueAccent,
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ],
                        );
                      }),
                    ),
                  ),
                  const SizedBox(height: 23),
                ],
              ),
      bottomNavigationBar: const AdBannerWidget(),
    );
  }

  Widget buildStatCard(String label, String value) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Card(
      elevation: isDark ? 0 : 1,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: isDark ? Colors.white.withValues(alpha: 0.08) : const Color(0xFFE2E8F0),
          width: 1.0,
        ),
      ),
      margin: const EdgeInsets.symmetric(vertical: 6),
      child: ListTile(
        leading: const Icon(Icons.analytics_rounded),
        title: Text(label, style: theme.textTheme.bodyLarge),
        trailing: Text(value, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
      ),
    );
  }
}
