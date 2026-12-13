part of '../toolbox_sound_tools.dart';

// ignore_for_file: dead_code, unused_element, unused_local_variable

extension _FocusBeatsToolStateStageSectionsX on _FocusBeatsToolState {
  Widget _buildMixSlider({
    required String label,
    required double value,
    required ValueChanged<double> onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text('$label ${(value * 100).round()}%'),
        Slider(value: value, min: 0, max: 1, onChanged: onChanged),
      ],
    );
  }

  Widget _buildSelectionSummary(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final i18n = AppI18n(Localizations.localeOf(context).languageCode);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  _linkAnimationAndSound ? '动画与音色已结对' : '动画与音色独立选择',
                  style: Theme.of(
                    context,
                  ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
                ),
              ),
              FilledButton.tonalIcon(
                onPressed: _previewCurrentSound,
                icon: const Icon(Icons.graphic_eq_rounded),
                label: const Text('试音'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            _linkAnimationAndSound
                ? '切换动画时会同步匹配推荐音色，适合更完整的拟真体验。'
                : '视觉和音色可自由组合，适合按个人偏好做混搭。',
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(height: 1.35),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              _FocusInfoPill(
                icon: _animationKind.icon,
                label: _animationLabelI18n(context, _animationKind),
              ),
              _FocusInfoPill(
                icon: _soundKind.icon,
                label: _soundLabelI18n(context, _soundKind),
              ),
              _FocusInfoPill(
                icon: Icons.auto_awesome_motion_rounded,
                label: _linkAnimationAndSound
                    ? i18n.t('toolbox.sound.focus.linkedMode')
                    : i18n.t('toolbox.sound.focus.unlinkedMode'),
                emphasized: _linkAnimationAndSound,
              ),
            ],
          ),
          const SizedBox(height: 12),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _linkAnimationAndSound,
            onChanged: _setLinkAnimationAndSound,
            title: const Text('切换时自动匹配推荐音色'),
            subtitle: Text(
              _linkAnimationAndSound ? '当前会将动画与对应音色保持同步。' : '关闭后可以单独调整动画和音色。',
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRealismMeter(
    BuildContext context, {
    required int score,
    required String label,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(width: 8),
        for (var i = 0; i < 5; i += 1)
          Container(
            width: 9,
            height: 9,
            margin: EdgeInsets.only(right: i == 4 ? 0 : 4),
            decoration: BoxDecoration(
              color: i < score
                  ? colorScheme.primary
                  : colorScheme.outlineVariant.withValues(alpha: 0.65),
              borderRadius: BorderRadius.circular(999),
            ),
          ),
      ],
    );
  }

  Widget _buildAnimationOptionTile(
    BuildContext context,
    _FocusBeatAnimationKind kind,
  ) {
    final selected = _animationKind == kind;
    final colorScheme = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: () => _setAnimationKind(kind),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          color: selected
              ? colorScheme.primaryContainer.withValues(alpha: 0.9)
              : colorScheme.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: selected ? colorScheme.primary : colorScheme.outlineVariant,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: selected
                        ? colorScheme.primary.withValues(alpha: 0.14)
                        : colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    kind.icon,
                    color: selected
                        ? colorScheme.primary
                        : colorScheme.onSurface,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _animationLabelI18n(context, kind),
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                if (selected)
                  Icon(
                    Icons.check_circle_rounded,
                    color: colorScheme.primary,
                    size: 20,
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              _animationDescription(kind),
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(height: 1.35),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: <Widget>[
                _buildRealismMeter(
                  context,
                  score: _animationRealism(kind),
                  label: _realismLabel(_animationRealism(kind)),
                ),
                Text(
                  _animationSyncHint(kind),
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSoundOptionTile(BuildContext context, _FocusBeatSoundKind kind) {
    final selected = _soundKind == kind;
    final colorScheme = Theme.of(context).colorScheme;
    final i18n = AppI18n(Localizations.localeOf(context).languageCode);
    final pairedAnimation = _pairedAnimationForSound(kind);
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: () => _setSoundKind(kind),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          color: selected
              ? colorScheme.secondaryContainer.withValues(alpha: 0.9)
              : colorScheme.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: selected
                ? colorScheme.secondary
                : colorScheme.outlineVariant,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: selected
                        ? colorScheme.secondary.withValues(alpha: 0.14)
                        : colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    kind.icon,
                    color: selected
                        ? colorScheme.secondary
                        : colorScheme.onSurface,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _soundLabelI18n(context, kind),
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                if (selected)
                  Icon(
                    Icons.check_circle_rounded,
                    color: colorScheme.secondary,
                    size: 20,
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              _soundDescription(kind),
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(height: 1.35),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: <Widget>[
                _buildRealismMeter(
                  context,
                  score: _soundRealism(kind),
                  label: _realismLabel(_soundRealism(kind)),
                ),
                Text(
                  i18n.t(
                    'toolbox.sound.focus.recommendedAnimation',
                    params: <String, Object?>{
                      'label': _animationLabelI18n(context, pairedAnimation),
                    },
                  ),
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTempoSection(BuildContext context) {
    final tempoI18n = _i18nOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          tempoI18n.t(
            'toolbox.sound.focus.tempoLabel',
            params: {'bpm': '$_bpm', 'sec': (60 / _bpm).toStringAsFixed(2)},
          ),
        ),
        Slider(
          value: _bpm.toDouble(),
          min: 30,
          max: 220,
          divisions: 190,
          onChanged: (value) => _setBpm(value.round()),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            OutlinedButton(
              onPressed: () => _setBpm(_bpm - 5),
              child: const Text('-5'),
            ),
            OutlinedButton(
              onPressed: () => _setBpm(_bpm - 1),
              child: const Text('-1'),
            ),
            OutlinedButton(
              onPressed: () => _setBpm(_bpm + 1),
              child: const Text('+1'),
            ),
            OutlinedButton(
              onPressed: () => _setBpm(_bpm + 5),
              child: const Text('+5'),
            ),
            for (final quick in <int>[60, 72, 90, 108, 120, 144])
              ChoiceChip(
                label: Text('$quick'),
                selected: _bpm == quick,
                onSelected: (_) => _setBpm(quick),
              ),
          ],
        ),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text('Tempo · $_bpm BPM · ${(60 / _bpm).toStringAsFixed(2)} 秒/拍'),
        Slider(
          value: _bpm.toDouble(),
          min: 30,
          max: 220,
          divisions: 190,
          onChanged: (value) => _setBpm(value.round()),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            OutlinedButton(
              onPressed: () => _setBpm(_bpm - 5),
              child: const Text('-5'),
            ),
            OutlinedButton(
              onPressed: () => _setBpm(_bpm - 1),
              child: const Text('-1'),
            ),
            OutlinedButton(
              onPressed: () => _setBpm(_bpm + 1),
              child: const Text('+1'),
            ),
            OutlinedButton(
              onPressed: () => _setBpm(_bpm + 5),
              child: const Text('+5'),
            ),
            for (final quick in <int>[60, 72, 90, 108, 120, 144])
              ChoiceChip(
                label: Text('$quick'),
                selected: _bpm == quick,
                onSelected: (_) => _setBpm(quick),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildMeterSection(BuildContext context) {
    final meterI18n = _i18nOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          meterI18n.t('toolbox.sound.focus.meterDesc'),
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(height: 1.35),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <int>[2, 3, 4, 5, 6, 7, 8]
              .map(
                (count) => ChoiceChip(
                  label: Text('$count/4'),
                  selected: _beatsPerBar == count,
                  onSelected: (_) => _setBeatsPerBar(count),
                ),
              )
              .toList(growable: false),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <int>[1, 2, 3, 4]
              .map(
                (division) => ChoiceChip(
                  label: Text(
                    meterI18n.t(
                      'toolbox.sound.focus.meterSubDiv',
                      params: {'div': '$division'},
                    ),
                  ),
                  selected: _subdivision == division,
                  onSelected: (_) => _setSubdivision(division),
                ),
              )
              .toList(growable: false),
        ),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          '拍号决定强弱拍结构，子拍决定每拍内部切分；两者会同步影响节奏推进和循环编排。',
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(height: 1.35),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <int>[2, 3, 4, 5, 6, 7, 8]
              .map(
                (count) => ChoiceChip(
                  label: Text('$count/4'),
                  selected: _beatsPerBar == count,
                  onSelected: (_) => _setBeatsPerBar(count),
                ),
              )
              .toList(growable: false),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <int>[1, 2, 3, 4]
              .map(
                (division) => ChoiceChip(
                  label: Text('子拍 ×$division'),
                  selected: _subdivision == division,
                  onSelected: (_) => _setSubdivision(division),
                ),
              )
              .toList(growable: false),
        ),
      ],
    );
  }

  Widget _buildStyleSection(BuildContext context) {
    final styleI18n = _i18nOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                styleI18n.t('toolbox.sound.focus.styleDesc'),
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(height: 1.35),
              ),
            ),
            const SizedBox(width: 12),
            FilledButton.tonalIcon(
              onPressed: _previewCurrentSound,
              icon: const Icon(Icons.graphic_eq_rounded),
              label: Text(styleI18n.t('toolbox.sound.focus.previewButton')),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text(
          styleI18n.t('toolbox.sound.focus.styleTimbreTitle'),
          style: Theme.of(
            context,
          ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            for (final kind in _FocusBeatSoundKind.values)
              ChoiceChip(
                avatar: Icon(kind.icon, size: 18),
                label: Text(_soundName(context, kind)),
                selected: _soundKind == kind,
                onSelected: (_) => _setSoundKind(kind),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildArrangementSection(
    BuildContext context, {
    required String arrangementLabel,
  }) {
    final arrangementI18n = _i18nOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(
            _patternEnabled
                ? arrangementI18n.t('toolbox.sound.focus.arrangementEnabled')
                : arrangementI18n.t('toolbox.sound.focus.arrangementSingleBar'),
            style: Theme.of(
              context,
            ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          subtitle: Text(
            arrangementI18n.t(
              'toolbox.sound.focus.arrangementLabel',
              params: {
                'label': arrangementLabel,
                'total':
                    '${_arrangementBeats.fold<int>(0, (sum, item) => sum + item)}',
              },
            ),
          ),
          trailing: FilledButton.tonalIcon(
            onPressed: _openArrangementEditor,
            icon: const Icon(Icons.edit_note_rounded),
            label: Text(arrangementI18n.t('toolbox.sound.focus.editButton')),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          arrangementI18n.t('toolbox.sound.focus.arrangementDesc'),
          style: Theme.of(context).textTheme.bodySmall?.copyWith(height: 1.35),
        ),
        const SizedBox(height: 12),
        _buildPatternPreview(context),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(
            _patternEnabled ? '循环编排已启用' : '当前为单小节循环',
            style: Theme.of(
              context,
            ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          subtitle: Text(
            '当前编排：$arrangementLabel（共 ${_arrangementBeats.fold<int>(0, (sum, item) => sum + item)} 拍）',
          ),
          trailing: FilledButton.tonalIcon(
            onPressed: _openArrangementEditor,
            icon: const Icon(Icons.edit_note_rounded),
            label: const Text('编辑'),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          '通过拍段组合可以让视觉与音色在一轮循环里形成更明显的段落感。',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(height: 1.35),
        ),
        const SizedBox(height: 12),
        _buildPatternPreview(context),
      ],
    );
  }

  Widget _buildMixSection(BuildContext context) {
    final mixI18n = _i18nOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _buildMixSlider(
          label: mixI18n.t('toolbox.sound.focus.mixMaster'),
          value: _masterVolume,
          onChanged: (value) {
            _setViewState(() => _masterVolume = value);
            _scheduleSavePrefs();
          },
        ),
        _buildMixSlider(
          label: mixI18n.t('toolbox.sound.focus.mixAccent'),
          value: _accentVolume,
          onChanged: (value) {
            _setViewState(() => _accentVolume = value);
            _scheduleSavePrefs();
          },
        ),
        _buildMixSlider(
          label: mixI18n.t('toolbox.sound.focus.mixRegular'),
          value: _regularVolume,
          onChanged: (value) {
            _setViewState(() => _regularVolume = value);
            _scheduleSavePrefs();
          },
        ),
        _buildMixSlider(
          label: mixI18n.t('toolbox.sound.focus.mixSubdivision'),
          value: _subdivisionVolume,
          onChanged: (value) {
            _setViewState(() => _subdivisionVolume = value);
            _scheduleSavePrefs();
          },
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          value: _hapticsEnabled,
          onChanged: (value) {
            _setViewState(() => _hapticsEnabled = value);
            _scheduleSavePrefs();
          },
          title: Text(mixI18n.t('toolbox.sound.focus.mixHapticLabel')),
          subtitle: Text(mixI18n.t('toolbox.sound.focus.mixHapticDesc')),
        ),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _buildMixSlider(
          label: '总音量',
          value: _masterVolume,
          onChanged: (value) {
            _setViewState(() => _masterVolume = value);
            _scheduleSavePrefs();
          },
        ),
        _buildMixSlider(
          label: '重拍',
          value: _accentVolume,
          onChanged: (value) {
            _setViewState(() => _accentVolume = value);
            _scheduleSavePrefs();
          },
        ),
        _buildMixSlider(
          label: '普通拍',
          value: _regularVolume,
          onChanged: (value) {
            _setViewState(() => _regularVolume = value);
            _scheduleSavePrefs();
          },
        ),
        _buildMixSlider(
          label: '子拍',
          value: _subdivisionVolume,
          onChanged: (value) {
            _setViewState(() => _subdivisionVolume = value);
            _scheduleSavePrefs();
          },
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          value: _hapticsEnabled,
          onChanged: (value) {
            _setViewState(() => _hapticsEnabled = value);
            _scheduleSavePrefs();
          },
          title: const Text('触感反馈'),
          subtitle: const Text('重拍与段落切换时提供更明确的触觉提示。'),
        ),
      ],
    );
  }

  Widget _buildHeroSummary(
    BuildContext context, {
    required String beatLabel,
    required String subBeatLabel,
    required String segmentLabel,
    required String cycleLabel,
    required String arrangementLabel,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final palette = _visualPalette(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[palette.panelStrong, palette.panel],
        ),
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: palette.stroke.withValues(alpha: 0.42)),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: colorScheme.shadow.withValues(alpha: 0.08),
            blurRadius: 24,
            offset: const Offset(0, 14),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              _FocusInfoPill(
                icon: Icons.blur_on_rounded,
                label: '专注拍点工作台',
                emphasized: true,
                tone: palette.accent,
              ),
              _FocusInfoPill(
                icon: Icons.motion_photos_on_rounded,
                label: _running ? '当前正在驱动节奏' : '已准备好开始',
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            '把节奏收拢成一条注意力走势',
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w800,
              color: colorScheme.onSurface,
              height: 1.08,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            _running
                ? '视觉、声音与拍点已经同步运行，保持动作或呼吸跟着这一条节奏线推进。'
                : '把 BPM、编排、音色与触感反馈整理进同一块舞台，开播前的信息一眼就够。',
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(height: 1.45),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: <Widget>[
              _FocusHeroMetric(
                label: '节奏',
                value: '$_bpm BPM',
                caption: '${(60 / _bpm).toStringAsFixed(2)} 秒/拍',
              ),
              _FocusHeroMetric(
                label: '拍号',
                value: '$_beatsPerBar/4 × $_subdivision',
                caption: '决定强弱拍与子拍密度',
              ),
              _FocusHeroMetric(
                label: '当前拍',
                value: '$beatLabel · $subBeatLabel',
                caption: _running ? '跟随当下脉冲' : '等待开始',
              ),
              _FocusHeroMetric(
                label: '段落',
                value: segmentLabel,
                caption: '循环中的当前位置',
              ),
              _FocusHeroMetric(
                label: '循环',
                value: cycleLabel,
                caption: arrangementLabel,
              ),
            ],
          ),
        ],
      ),
    );
  }

  bool _isQuickPresetActive(_FocusBeatQuickPreset preset) {
    return _bpm == preset.bpm &&
        _beatsPerBar == preset.beatsPerBar &&
        _subdivision == preset.subdivision &&
        _animationKind == preset.animationKind &&
        _soundKind == preset.soundKind &&
        _patternEnabled == preset.patternEnabled &&
        _arrangementBeats.length == preset.arrangementBeats.length &&
        Iterable<int>.generate(preset.arrangementBeats.length).every(
          (index) => _arrangementBeats[index] == preset.arrangementBeats[index],
        );
  }

  Widget _buildQuickPresetSection(BuildContext context) {
    final i18n = _i18nOf(context);
    final colorScheme = Theme.of(context).colorScheme;
    final palette = _visualPalette(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: palette.stroke.withValues(alpha: 0.26)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.auto_awesome_rounded, color: palette.accent, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      i18n.t('toolbox.sound.focus.quick_presets.title'),
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      i18n.t('toolbox.sound.focus.quick_presets.subtitle'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: <Widget>[
                for (final preset in _FocusBeatsToolState._quickPresets) ...[
                  _buildQuickPresetTile(context, preset),
                  if (preset != _FocusBeatsToolState._quickPresets.last)
                    const SizedBox(width: 10),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuickPresetTile(
    BuildContext context,
    _FocusBeatQuickPreset preset,
  ) {
    final i18n = _i18nOf(context);
    final colorScheme = Theme.of(context).colorScheme;
    final palette = _visualPalette(context);
    final selected = _isQuickPresetActive(preset);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: Key('focus-quick-preset-${preset.id}'),
        borderRadius: BorderRadius.circular(18),
        onTap: () => _applyQuickPreset(preset),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: 176,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            color: selected
                ? palette.accent.withValues(alpha: 0.14)
                : colorScheme.surface,
            border: Border.all(
              color: selected
                  ? palette.accent.withValues(alpha: 0.58)
                  : colorScheme.outlineVariant,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(preset.icon, size: 18, color: palette.accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      i18n.t(preset.titleKey),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                i18n.t(preset.subtitleKey),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  height: 1.28,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                i18n.t(
                  'toolbox.sound.focus.quick_presets.meter',
                  params: <String, Object?>{
                    'bpm': preset.bpm,
                    'beats': preset.beatsPerBar,
                    'subdivision': preset.subdivision,
                  },
                ),
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: selected ? palette.accent : colorScheme.primary,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPrimaryControls(
    BuildContext context, {
    bool immersiveSheet = false,
  }) {
    final controlI18n = _i18nOf(context);
    final controlColorScheme = Theme.of(context).colorScheme;
    final controlPalette = _visualPalette(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      decoration: BoxDecoration(
        color: controlColorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: controlPalette.stroke.withValues(alpha: 0.30),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          LayoutBuilder(
            builder: (context, constraints) {
              final stacked =
                  constraints.maxWidth < 340 ||
                  MediaQuery.textScalerOf(context).scale(14) > 17;
              return Flex(
                direction: stacked ? Axis.vertical : Axis.horizontal,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Flexible(
                    fit: stacked ? FlexFit.loose : FlexFit.tight,
                    child: SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: controlPalette.accent,
                          foregroundColor: const Color(0xFF09111B),
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(18),
                          ),
                        ),
                        onPressed: _running ? _stop : _start,
                        icon: Icon(
                          _running
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                        ),
                        label: Text(
                          _running
                              ? controlI18n.t('toolbox.sound.focus.controlStop')
                              : controlI18n.t(
                                  'toolbox.sound.focus.controlStart',
                                ),
                        ),
                      ),
                    ),
                  ),
                  SizedBox(width: 10, height: stacked ? 10 : 0),
                  Flexible(
                    fit: stacked ? FlexFit.loose : FlexFit.tight,
                    child: SizedBox(
                      width: double.infinity,
                      child: FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 16,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(18),
                          ),
                        ),
                        onPressed: _tapTempo,
                        icon: const Icon(Icons.touch_app_rounded),
                        label: Text(
                          controlI18n.t('toolbox.sound.focus.controlTapTempo'),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              FilledButton.tonalIcon(
                onPressed: _previewCurrentSound,
                icon: const Icon(Icons.graphic_eq_rounded),
                label: Text(
                  controlI18n.t('toolbox.sound.focus.controlPreviewSound'),
                ),
              ),
              if (!widget.fullScreen && widget.onOpenFullScreen != null)
                FilledButton.tonalIcon(
                  onPressed: () {
                    widget.onOpenFullScreen?.call(
                      autoStart: _running,
                      immersive: true,
                    );
                  },
                  icon: const Icon(Icons.open_in_full_rounded),
                  label: Text(
                    controlI18n.t('toolbox.sound.focus.controlFullStage'),
                  ),
                ),
              if (widget.fullScreen && !immersiveSheet)
                FilledButton.tonalIcon(
                  onPressed: _openImmersiveControlsSheet,
                  icon: const Icon(Icons.tune_rounded),
                  label: Text(
                    controlI18n.t('toolbox.sound.focus.controlOpenControls'),
                  ),
                ),
              if (widget.fullScreen && immersiveSheet)
                FilledButton.tonalIcon(
                  onPressed: _exitImmersiveView,
                  icon: const Icon(Icons.close_rounded),
                  label: Text(
                    controlI18n.t('toolbox.sound.focus.controlExitFull'),
                  ),
                )
              else if (!widget.fullScreen)
                OutlinedButton.icon(
                  onPressed: _toggleImmersiveMode,
                  icon: const Icon(Icons.fullscreen_rounded),
                  label: Text(
                    controlI18n.t('toolbox.sound.focus.controlImmersive'),
                  ),
                ),
              _FocusInfoPill(
                icon: Icons.vibration_rounded,
                label: _hapticsEnabled
                    ? controlI18n.t('toolbox.sound.focus.controlHapticsOn')
                    : controlI18n.t('toolbox.sound.focus.controlHapticsOff'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            controlI18n.t('toolbox.sound.focus.controlTapHint'),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: controlColorScheme.onSurfaceVariant,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}
