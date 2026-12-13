part of 'toolbox_human_tests.dart';

bool _supportsHumanTestOrientationLock() =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

// Send all changes together on the FIFO platform channel,
// so a late response to a previous rotation cannot re-enter immersive mode.
Future<void> _setHumanChrome({
  required bool fullscreen,
  bool landscape = false,
}) async {
  if (!_supportsHumanTestOrientationLock()) return;
  try {
    await Future.wait([
      if (landscape || !fullscreen)
        SystemChrome.setPreferredOrientations(
          landscape
              ? const [
                  DeviceOrientation.landscapeLeft,
                  DeviceOrientation.landscapeRight,
                ]
              : DeviceOrientation.values,
        ),
      // Android edge-to-edge changes layout but may leave immersive bars hidden.
      // Explicitly restore their visibility before switching the layout back.
      if (!fullscreen && defaultTargetPlatform == TargetPlatform.android)
        SystemChrome.setEnabledSystemUIMode(
          SystemUiMode.manual,
          overlays: SystemUiOverlay.values,
        ),
      SystemChrome.setEnabledSystemUIMode(
        fullscreen ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
      ),
    ]);
  } on PlatformException catch (error) {
    debugPrint('Fullscreen request unavailable: $error');
  }
}

Future<void> _enterHumanTestFullscreen() => _setHumanChrome(fullscreen: true);

Future<void> _enterHumanTestLandscapeFullscreen() =>
    _setHumanChrome(fullscreen: true, landscape: true);

Future<void> _exitHumanTestFullscreen() => _setHumanChrome(fullscreen: false);

class _HumanStageScope extends InheritedWidget {
  const _HumanStageScope({required this.focused, required super.child});

  final bool focused;

  static bool focusedOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_HumanStageScope>()?.focused ??
      false;

  @override
  bool updateShouldNotify(_HumanStageScope oldWidget) =>
      focused != oldWidget.focused;
}

class _HumanTestScaffold extends StatefulWidget {
  const _HumanTestScaffold({
    required this.title,
    required this.subtitle,
    required this.accent,
    required this.icon,
    required this.status,
    required this.child,
    this.dedicatedFullscreen = false,
    this.openFullscreen,
    this.fullscreenKey,
  });

  final String title;
  final String subtitle;
  final Color accent;
  final IconData icon;
  final String status;
  final Widget child;
  final bool dedicatedFullscreen;
  final VoidCallback? openFullscreen;
  final Key? fullscreenKey;

  @override
  State<_HumanTestScaffold> createState() => _HumanTestScaffoldState();
}

class _HumanTestScaffoldState extends State<_HumanTestScaffold> {
  final _scroll = ScrollController();
  final _sections = <_HumanSettingsSectionState>{};

  double? _settingsAnchor;

  double? _settingsTop() {
    final section = _sections.firstOrNull;
    if (section == null || !section.mounted) return null;
    final box = section.context.findRenderObject();
    if (box == null || !box.attached) return null;
    return RenderAbstractViewport.maybeOf(
      box,
    )?.getOffsetToReveal(box, 0).offset;
  }

  // A new mode can insert controls above the settings. Preserve the position
  // within the form, including any distance the user has already scrolled.
  bool _retainSettingsPosition(ScrollMetricsNotification event) {
    final previous = _settingsAnchor;
    if (!_showOptions ||
        previous == null ||
        event.depth != 0 ||
        !_scroll.hasClients) {
      return false;
    }
    final current = _settingsTop();
    _settingsAnchor = current;
    if (current == null || (current - previous).abs() < .5) return false;
    final position = _scroll.position;
    if (position.pixels < previous - position.viewportDimension / 2) {
      return false;
    }
    _scroll.jumpTo(
      (position.pixels + current - previous)
          .clamp(0.0, position.maxScrollExtent)
          .toDouble(),
    );
    return false;
  }

  void _onSectionClosed(_HumanSettingsSectionState section) {
    if (!_fullscreen && _showOptions && _sections.firstOrNull == section) {
      setState(() => _showOptions = false);
    }
  }

  void _returnToStage() {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _showOptions = false);
    _scrollAfterLayout(0);
  }

  void _openOptions() {
    if (_showOptions) {
      _returnToStage();
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    _settingsAnchor = null;
    setState(() => _showOptions = true);
    // In focused mode some pages only mount their controls on this frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _showOptions) _sections.firstOrNull?._reveal();
    });
  }

  bool _fullscreen = false;
  bool _showOptions = false;
  bool _showHelp = false;
  double _returnOffset = 0;

  void _toggleFullscreen() {
    FocusManager.instance.primaryFocus?.unfocus();
    if (!_fullscreen && _scroll.hasClients) _returnOffset = _scroll.offset;
    setState(() {
      _fullscreen = !_fullscreen;
      _showOptions = false;
    });
    unawaited(
      _fullscreen ? _enterHumanTestFullscreen() : _exitHumanTestFullscreen(),
    );
    _scrollAfterLayout(_fullscreen ? 0 : _returnOffset);
  }

  void _scrollAfterLayout(double offset) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.jumpTo(
        offset.clamp(0, _scroll.position.maxScrollExtent).toDouble(),
      );
    });
  }

  @override
  void dispose() {
    if (_fullscreen) unawaited(_exitHumanTestFullscreen());
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final i18n = AppI18n(Localizations.localeOf(context).languageCode);
    final focused = _fullscreen && !_showOptions;
    final enterLabel = i18n.t('toolbox.sound.soothing.btn_fullscreen_enter');
    final exitLabel = i18n.t(
      'inline.plan294.zen_sand.exit_full_screen_8a439134',
    );
    final tight = MediaQuery.sizeOf(context).width < 360;
    return PopScope<void>(
      canPop: !_fullscreen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _fullscreen) _toggleFullscreen();
      },
      child: Scaffold(
        appBar: AppBar(
          toolbarHeight: _fullscreen ? 48 : 56,
          titleSpacing: 4,
          automaticallyImplyLeading: !_fullscreen,
          leading: _fullscreen ? Icon(widget.icon, color: widget.accent) : null,
          title: Text(
            widget.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          actions: [
            if (!widget.dedicatedFullscreen || widget.openFullscreen != null)
              IconButton(
                key: _fullscreen
                    ? const ValueKey('human_focus_options')
                    : const ValueKey('human_page_options'),
                isSelected: _showOptions,
                tooltip: i18n.t('settings'),
                icon: const Icon(Icons.tune_rounded),
                selectedIcon: const Icon(Icons.check_rounded),
                onPressed: _openOptions,
              ),
            if (!widget.dedicatedFullscreen || widget.openFullscreen != null)
              IconButton(
                key: widget.fullscreenKey ?? const ValueKey('human_fullscreen'),
                tooltip: _fullscreen ? exitLabel : enterLabel,
                onPressed: widget.openFullscreen ?? _toggleFullscreen,
                icon: Icon(
                  _fullscreen
                      ? Icons.fullscreen_exit_rounded
                      : Icons.fullscreen_rounded,
                ),
              ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: NotificationListener<ScrollMetricsNotification>(
            onNotification: _retainSettingsPosition,
            child: ListView(
              controller: _scroll,
              padding: EdgeInsets.fromLTRB(
                focused ? 6 : (tight ? 10 : 14),
                focused ? 4 : 8,
                focused ? 6 : (tight ? 10 : 14),
                20,
              ),
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 600),
                    child: _HumanStageScope(
                      focused: focused,
                      child: Theme(
                        data: _humanChallengeTheme(theme),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (!focused) _intro(theme),
                            // Keep every timer, input controller and round on the
                            // same element while the chrome and options change.
                            KeyedSubtree(
                              key: const ValueKey('human_session'),
                              child: widget.child,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _intro(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: Color.alphaBlend(
          widget.accent.withValues(alpha: .09),
          theme.colorScheme.surface,
        ),
        borderRadius: BorderRadius.circular(18),
        child: Semantics(
          expanded: _showHelp,
          child: InkWell(
            onTap: () => setState(() => _showHelp = !_showHelp),
            borderRadius: BorderRadius.circular(18),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              child: Row(
                children: [
                  Icon(widget.icon, color: widget.accent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.status,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (_showHelp) ...[
                          const SizedBox(height: 8),
                          Text(
                            widget.subtitle,
                            style: theme.textTheme.bodyMedium,
                          ),
                        ],
                      ],
                    ),
                  ),
                  Icon(
                    _showHelp
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
