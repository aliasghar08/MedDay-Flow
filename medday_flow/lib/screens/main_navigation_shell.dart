import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:medday_flow/screens/home.dart';
import 'package:medday_flow/screens/medication_list_page.dart';
import 'package:medday_flow/screens/settings.dart';
import 'package:medday_flow/screens/unified_insights_view.dart';
import 'package:medday_flow/services/neural_localization_service.dart';
import 'package:medday_flow/widgets/ad_banner_widget.dart';
import 'package:medday_flow/widgets/app_elevation.dart';
import 'package:medday_flow/widgets/premium_animations.dart';

/// Persistent 4-Tab Navigation Shell for MedDay Flow.
/// Houses Home, Medications, Insights, and Settings with instant IndexedStack
/// state preservation, smooth transitions, tactile feedback, and unified ad banners.
class MainNavigationShell extends StatefulWidget {
  final int initialIndex;
  final List<Widget>? testTabViews;

  const MainNavigationShell({
    super.key,
    this.initialIndex = 0,
    this.testTabViews,
  });

  /// Allows child widgets (such as MyHome mode switcher) to switch tabs programmatically.
  static void switchTab(BuildContext context, int index) {
    final state = context.findAncestorStateOfType<_MainNavigationShellState>();
    if (state != null) {
      state._onTabSelected(index);
    }
  }

  @override
  State<MainNavigationShell> createState() => _MainNavigationShellState();
}

class _MainNavigationShellState extends State<MainNavigationShell>
    with SingleTickerProviderStateMixin {
  late int _currentIndex;
  final Set<int> _mountedIndices = {};
  late final AnimationController _tabFadeController;
  late final Animation<double> _tabFadeAnimation;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
    _mountedIndices.add(_currentIndex);

    _tabFadeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    );

    _tabFadeAnimation = CurvedAnimation(
      parent: _tabFadeController,
      curve: Curves.easeOutCubic,
    );

    _tabFadeController.forward();
  }

  @override
  void dispose() {
    _tabFadeController.dispose();
    super.dispose();
  }

  void _onTabSelected(int index) {
    if (index == _currentIndex) return;

    HapticFeedback.selectionClick();
    _tabFadeController.reset();
    setState(() {
      _currentIndex = index;
      _mountedIndices.add(index);
    });
    _tabFadeController.forward();
  }

  Widget _buildTab(int index) {
    if (widget.testTabViews != null) {
      if (!_mountedIndices.contains(index)) {
        return const SizedBox.shrink();
      }
      return widget.testTabViews![index];
    }

    if (!_mountedIndices.contains(index)) {
      return const SizedBox.shrink();
    }

    switch (index) {
      case 0:
        return const MyHome(isInsideNavShell: true);
      case 1:
        return const MedicationListPage(isInsideNavShell: true);
      case 2:
        return const UnifiedInsightsView();
      case 3:
        return const SettingsPage(isInsideNavShell: true);
      default:
        return const SizedBox.shrink();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Scaffold(
      body: FadeTransition(
        opacity: _tabFadeAnimation,
        child: IndexedStack(
          index: _currentIndex,
          children: List.generate(widget.testTabViews?.length ?? 4, _buildTab),
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildCustomBottomNavBar(theme, isDark),
            const AdBannerWidget(),
          ],
        ),
      ),
    );
  }

  Widget _buildCustomBottomNavBar(ThemeData theme, bool isDark) {
    final navBgColor = AppElevation.surfaceColor(context, ElevationTier.floating);
    final topBorderColor = isDark
        ? Colors.white.withValues(alpha: 0.09)
        : const Color(0xFFE5E7EB);

    return Container(
      decoration: BoxDecoration(
        color: navBgColor,
        border: Border(
          top: BorderSide(color: topBorderColor, width: 1.0),
        ),
        boxShadow: AppElevation.shadows(
          context,
          ElevationTier.floating,
          isBottomDock: true,
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          _buildNavItem(
            index: 0,
            label: context.tr('Home'),
            outlinedIcon: Icons.home_outlined,
            filledIcon: Icons.home_rounded,
            theme: theme,
            isDark: isDark,
          ),
          _buildNavItem(
            index: 1,
            label: context.tr('Medications'),
            outlinedIcon: Icons.medication_outlined,
            filledIcon: Icons.medication_rounded,
            theme: theme,
            isDark: isDark,
          ),
          _buildNavItem(
            index: 2,
            label: context.tr('Insights'),
            outlinedIcon: Icons.insights_outlined,
            filledIcon: Icons.insights_rounded,
            theme: theme,
            isDark: isDark,
          ),
          _buildNavItem(
            index: 3,
            label: context.tr('Settings'),
            outlinedIcon: Icons.settings_outlined,
            filledIcon: Icons.settings_rounded,
            theme: theme,
            isDark: isDark,
          ),
        ],
      ),
    );
  }

  Widget _buildNavItem({
    required int index,
    required String label,
    required IconData outlinedIcon,
    required IconData filledIcon,
    required ThemeData theme,
    required bool isDark,
  }) {
    final isSelected = _currentIndex == index;
    final activeColor = theme.colorScheme.primary;
    final inactiveColor = isDark
        ? Colors.grey.shade400
        : const Color(0xFF64748B);

    const tooltips = [
      'Home & Daily Tasks',
      'Medication Schedule & Intakes',
      'Clinical Adherence & Insights',
      'Settings & Profile',
    ];

    return Expanded(
      child: Tooltip(
        message: index >= 0 && index < tooltips.length ? tooltips[index] : label,
        child: TactilePressScale(
          onTap: () => _onTabSelected(index),
          targetScale: 0.94,
          duration: const Duration(milliseconds: 90),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Pill indicator
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? activeColor.withValues(alpha: isDark ? 0.22 : 0.12)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Icon(
                    isSelected ? filledIcon : outlinedIcon,
                    size: 22,
                    color: isSelected ? activeColor : inactiveColor,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                    color: isSelected ? activeColor : inactiveColor,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
