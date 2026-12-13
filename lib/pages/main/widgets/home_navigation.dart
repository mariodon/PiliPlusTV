import 'package:flutter/services.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

Future<void> confirmTvExit(BuildContext context) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) {
      final colors = ColorScheme.of(context);
      final style = ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.focused) ? colors.primary : null,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.focused) ? colors.onPrimary : null,
        ),
      );
      return AlertDialog(
        title: const Text('确定退出吗？'),
        actions: [
          TextButton(
            autofocus: true,
            style: style,
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            style: style,
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('退出'),
          ),
        ],
      );
    },
  );
  if (confirmed == true && context.mounted) {
    await SystemNavigator.pop();
  }
}

/// Remote shortcuts belong to the home route, not the hardware keyboard.
class HomeNavigation extends StatelessWidget {
  const HomeNavigation({
    super.key,
    required this.child,
    this.fallbackFocusNode,
  });

  final Widget child;

  /// TV's persistent settings button; null preserves native phone focus policy.
  final FocusNode? fallbackFocusNode;

  @override
  Widget build(BuildContext context) {
    final navigation = Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
      },
      child: child,
    );
    return fallbackFocusNode == null
        ? navigation
        : _HomeFocusRecovery(
            fallback: fallbackFocusNode!,
            child: navigation,
          );
  }
}

/// Cached PageView/TabBarView pages keep state, but only the visible page may
/// receive remote focus or activate controls.
class HomeNavigationPage extends StatefulWidget {
  const HomeNavigationPage({
    super.key,
    required this.active,
    required this.child,
  });

  final bool active;
  final Widget child;

  @override
  State<HomeNavigationPage> createState() => _HomeNavigationPageState();
}

class _HomeNavigationPageState extends State<HomeNavigationPage> {
  final _scope = FocusScopeNode(
    directionalTraversalEdgeBehavior: TraversalEdgeBehavior.parentScope,
  );

  @override
  void dispose() {
    _scope.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FocusScope(
    node: _scope,
    canRequestFocus: widget.active,
    descendantsAreFocusable: widget.active,
    child: widget.child,
  );
}

class _HomeFocusRecovery extends StatefulWidget {
  const _HomeFocusRecovery({required this.fallback, required this.child});

  final FocusNode fallback;
  final Widget child;

  @override
  State<_HomeFocusRecovery> createState() => _HomeFocusRecoveryState();
}

class _HomeFocusRecoveryState extends State<_HomeFocusRecovery> {
  final _scope = FocusScopeNode(
    debugLabel: 'home-navigation',
    directionalTraversalEdgeBehavior: TraversalEdgeBehavior.parentScope,
  );
  bool? _wasCurrent;
  bool _queued = false;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_scheduleRecovery);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final current = ModalRoute.of(context)?.isCurrent == true;
    final wasCurrent = _wasCurrent;
    _wasCurrent = current;
    if (wasCurrent == false && current) _scheduleRecovery();
  }

  void _scheduleRecovery() {
    if (!mounted || _queued || _wasCurrent != true) return;
    _queued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _queued = false;
      if (!mounted ||
          ModalRoute.of(context)?.isCurrent != true ||
          SmartDialog.checkExist()) {
        return;
      }
      final focus = FocusManager.instance.primaryFocus;
      // Native restoration wins whenever its original control still exists.
      // A refreshed/disposed list item can leave only the route scope focused.
      if (focus != null &&
          focus is! FocusScopeNode &&
          focus.context != null &&
          focus.canRequestFocus &&
          focus.ancestors.contains(_scope)) {
        return;
      }
      final fallback = widget.fallback;
      if (fallback.context != null && fallback.canRequestFocus) {
        fallback.requestFocus();
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_scheduleRecovery);
    _scope.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FocusScope(
    node: _scope,
    child: widget.child,
  );
}

/// Kept outside the scrolling/hiding home header so settings stays reachable.
class HomeSettingsButton extends StatelessWidget {
  const HomeSettingsButton({super.key, this.focusNode});

  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context);
    return OutlinedButton.icon(
      focusNode: focusNode,
      autofocus: true,
      onPressed: () => Get.toNamed('/setting'),
      style: ButtonStyle(
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 8),
        ),
        side: WidgetStateProperty.resolveWith((states) {
          return BorderSide(
            color: states.contains(WidgetState.focused)
                ? colors.primary
                : colors.outline,
            width: states.contains(WidgetState.focused) ? 3 : 1,
          );
        }),
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          return states.contains(WidgetState.focused)
              ? colors.primaryContainer
              : null;
        }),
      ),
      icon: const Icon(Icons.settings_outlined, size: 20),
      label: const Text('设置'),
    );
  }
}
