import 'dart:async';

import 'package:flutter/material.dart';
import 'package:nai_huishi/presentation/app_theme.dart';
import 'package:nai_huishi/presentation/navigation/app_destination.dart';
import 'package:nai_huishi/presentation/navigation/studio_page_route.dart';
import 'package:nai_huishi/presentation/pages/generate_page.dart';
import 'package:nai_huishi/presentation/pages/history_page.dart';
import 'package:nai_huishi/presentation/pages/settings_page.dart';
import 'package:nai_huishi/presentation/widgets/llm_chat/chat_drawer.dart';
import 'package:nai_huishi/presentation/widgets/studio_navigation_bar.dart';
import 'package:nai_huishi/presentation/widgets/studio_destination_view.dart';

class HomePage extends StatefulWidget {
  static const initialIndex = 0;

  final AppearanceMode appearanceMode;
  final ValueChanged<AppearanceMode> onAppearanceChanged;
  final bool frostedGlassEnabled;
  final ValueChanged<bool>? onFrostedGlassChanged;

  const HomePage({
    super.key,
    required this.appearanceMode,
    required this.onAppearanceChanged,
    this.frostedGlassEnabled = true,
    this.onFrostedGlassChanged,
  });

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  AppDestination _destination = AppDestination.create;
  bool _hasVisitedAssistant = false;
  bool _hasVisitedTools = false;
  Route<void>? _galleryRoute;

  void _selectDestination(AppDestination destination) {
    if (destination == _destination &&
        (destination != AppDestination.assistant || _hasVisitedAssistant) &&
        (destination != AppDestination.tools || _hasVisitedTools)) {
      return;
    }

    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _destination = destination;
      if (destination == AppDestination.assistant) {
        _hasVisitedAssistant = true;
      } else if (destination == AppDestination.tools) {
        _hasVisitedTools = true;
      }
    });
  }

  void _handleLegacyNavigation(int index) {
    if (index == 0) {
      _selectDestination(AppDestination.create);
      unawaited(_openGallery());
      return;
    }

    final destination = AppDestination.fromLegacyTabIndex(index);
    if (destination == null) return;

    if (destination == AppDestination.create) {
      _returnToCreate();
    } else {
      _selectDestination(destination);
    }
  }

  Future<void> _openGallery() async {
    if (_galleryRoute != null) return;

    FocusManager.instance.primaryFocus?.unfocus();
    final route = studioPageRoute<void>(
      context: context,
      name: '/history-gallery',
      fromLeft: true,
      builder: (_) => HistoryPage(onNavigate: _handleLegacyNavigation),
    );
    _galleryRoute = route;
    try {
      await Navigator.of(context).push<void>(route);
    } finally {
      if (mounted && identical(_galleryRoute, route)) {
        setState(() => _galleryRoute = null);
      }
    }
  }

  void _returnToCreate() {
    // Legacy callers may still be inside a detail page. Returning to the
    // persistent creation destination should close the Gallery route as well.
    Navigator.of(context).popUntil((route) => route.isFirst);
    _selectDestination(AppDestination.create);
  }

  Widget _bottomNavigation(BuildContext context) {
    if (MediaQuery.viewInsetsOf(context).bottom == 0) {
      return StudioNavigationBar(
          selected: _destination, onSelected: _selectDestination);
    }
    if (_destination != AppDestination.assistant) {
      return const SizedBox.shrink();
    }
    // Scaffold uses the taller of the keyboard and the bottom navigation slot.
    // Keep the composer anchored while the keyboard crosses the hidden bar.
    return SizedBox(
      height: StudioNavigationBar.contentHeightOf(context) +
          MediaQuery.viewPaddingOf(context).bottom,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBody: true,
      resizeToAvoidBottomInset: true,
      body: StudioDestinationView(
        key: const ValueKey('home-destinations'),
        index: _destination.index,
        children: [
          GeneratePage(
            onNavigate: _handleLegacyNavigation,
            onOpenAssistant: () => _selectDestination(AppDestination.assistant),
          ),
          _hasVisitedAssistant
              ? ChatDrawer(
                  key: const ValueKey('assistant-destination'),
                  embedded: true,
                  active: _destination == AppDestination.assistant,
                  title: 'AI 助手',
                  onClose: () => _selectDestination(AppDestination.create),
                )
              : const SizedBox.shrink(),
          _hasVisitedTools
              ? SettingsPage(
                  key: const ValueKey('tools-destination'),
                  appearanceMode: widget.appearanceMode,
                  onAppearanceChanged: widget.onAppearanceChanged,
                  frostedGlassEnabled: widget.frostedGlassEnabled,
                  onFrostedGlassChanged: widget.onFrostedGlassChanged,
                  onNavigateToGenerate: _returnToCreate,
                )
              : const SizedBox.shrink(),
        ],
      ),
      // Keyboard metrics change every frame. Subscribe only the bar.
      bottomNavigationBar: Builder(builder: _bottomNavigation),
    );
  }
}
