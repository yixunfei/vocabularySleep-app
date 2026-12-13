part of 'toolbox_mind_tools_schulte.dart';

extension _SchultePanels on _SchulteGridTrainingCardState {
  Widget _panel({
    required String title,
    required String subtitle,
    required Widget child,
  }) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              title,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            child,
          ],
        ),
      ),
    );
  }

  Widget _chips<T>({
    required String title,
    required List<T> values,
    required T selected,
    required Key Function(T value) keyBuilder,
    required String Function(T value) labelBuilder,
    required ValueChanged<T> onSelected,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(title, style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: values
              .map(
                (value) => ChoiceChip(
                  key: keyBuilder(value),
                  selected: value == selected,
                  label: Text(labelBuilder(value)),
                  onSelected: (_) => onSelected(value),
                ),
              )
              .toList(growable: false),
        ),
      ],
    );
  }

  Widget _buildBoard() {
    final theme = Theme.of(context);
    if (_board.sequence.isEmpty) {
      return Container(
        height: 340,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          color: theme.colorScheme.surfaceContainerLow,
          border: Border.all(color: theme.colorScheme.outlineVariant),
        ),
        alignment: Alignment.center,
        padding: const EdgeInsets.all(24),
        child: Text(
          _i18n.t(
            'toolbox.mindTools.schulte.enter_custom_content_to_generate_the_training.76df1021',
          ),
          textAlign: TextAlign.center,
        ),
      );
    }

    final cellBySlot = <int, SchulteBoardCell>{
      for (final cell in _board.cells) cell.slotIndex: cell,
    };
    final counts = <String, int>{};
    for (final token in _board.sequence) {
      counts[token] = (counts[token] ?? 0) + 1;
    }
    final highlighted = _highlightedSlots();

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        color: theme.colorScheme.surfaceContainerLowest,
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      padding: const EdgeInsets.all(14),
      child: AspectRatio(
        aspectRatio: 1,
        child: GridView.builder(
          physics: const NeverScrollableScrollPhysics(),
          itemCount: _board.slotTokens.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: _board.size,
            crossAxisSpacing: _board.size >= 8 ? 6 : 10,
            mainAxisSpacing: _board.size >= 8 ? 6 : 10,
          ),
          itemBuilder: (context, index) {
            final cell = cellBySlot[index];
            if (cell == null) {
              return DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  color: theme.colorScheme.surfaceContainerHighest.withValues(
                    alpha: 0.35,
                  ),
                ),
              );
            }

            final cleared = _clearedSlots.contains(cell.slotIndex);
            final active = highlighted.contains(cell.slotIndex);
            final key = counts[cell.token] == 1
                ? Key('schulte-cell-${cell.token}')
                : Key('schulte-cell-${cell.token}-${cell.slotIndex}');

            return InkWell(
              key: key,
              onTap: _isRunFinished ? null : () => _tapCell(cell),
              borderRadius: BorderRadius.circular(18),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                curve: Curves.easeOutCubic,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  color: cleared
                      ? theme.colorScheme.surfaceContainerHigh.withValues(
                          alpha: 0.65,
                        )
                      : active
                      ? theme.colorScheme.secondaryContainer
                      : theme.colorScheme.surface,
                  border: Border.all(
                    color: cleared
                        ? theme.colorScheme.outlineVariant
                        : active
                        ? theme.colorScheme.secondary
                        : theme.colorScheme.outlineVariant,
                    width: active ? 1.8 : 1,
                  ),
                ),
                child: Center(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 140),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    child: cleared
                        ? SizedBox(
                            key: ValueKey<String>(
                              'schulte-cleared-${cell.slotIndex}',
                            ),
                            width: 20,
                            height: 20,
                          )
                        : FittedBox(
                            key: ValueKey<String>(
                              'schulte-token-${cell.slotIndex}',
                            ),
                            fit: BoxFit.scaleDown,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                              ),
                              child: Text(
                                cell.token,
                                maxLines: 1,
                                overflow: TextOverflow.fade,
                                softWrap: false,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ),
                          ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildModePanel() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _chips<SchultePlayMode>(
          title: _i18n.t('toolbox.mindTools.schulte.training_mode.6da89598'),
          values: SchultePlayMode.values,
          selected: _mode,
          keyBuilder: (value) => Key('schulte-mode-${value.id}'),
          labelBuilder: _modeLabel,
          onSelected: (value) => _updateConfig(() => _mode = value),
        ),
        const SizedBox(height: 16),
        _chips<int>(
          title: _i18n.t('toolbox.mindTools.schulte.board_size.56dba7e2'),
          values: schulteBoardSizes,
          selected: _boardSize,
          keyBuilder: (value) => Key('schulte-size-$value'),
          labelBuilder: (value) => '$value x $value',
          onSelected: (value) => _updateConfig(() => _boardSize = value),
        ),
        const SizedBox(height: 16),
        _chips<SchulteBoardShape>(
          title: _i18n.t('toolbox.mindTools.schulte.board_shape.adcb185e'),
          values: SchulteBoardShape.values,
          selected: _shape,
          keyBuilder: (value) => Key('schulte-shape-${value.id}'),
          labelBuilder: _shapeLabel,
          onSelected: (value) => _updateConfig(() => _shape = value),
        ),
        if (_mode == SchultePlayMode.countdown) ...<Widget>[
          const SizedBox(height: 16),
          _chips<int>(
            title: _i18n.t(
              'toolbox.mindTools.schulte.countdown_duration.3888701c',
            ),
            values: schulteCountdownOptions,
            selected: _countdownSeconds,
            keyBuilder: (value) => Key('schulte-countdown-$value'),
            labelBuilder: (value) => _i18n.t(
              'toolbox.mindTools.schulte.value_s.4ef44407',
              params: <String, Object?>{'value': value},
            ),
            onSelected: (value) =>
                _updateConfig(() => _countdownSeconds = value),
          ),
        ],
        if (_mode == SchultePlayMode.jump) ...<Widget>[
          const SizedBox(height: 16),
          _chips<int>(
            title: _i18n.t('toolbox.mindTools.schulte.jump_duration.01f34276'),
            values: schulteJumpOptions,
            selected: _jumpSeconds,
            keyBuilder: (value) => Key('schulte-jump-$value'),
            labelBuilder: (value) => _i18n.t(
              'toolbox.mindTools.schulte.value_s.4ef44407',
              params: <String, Object?>{'value': value},
            ),
            onSelected: (value) => _updateConfig(() => _jumpSeconds = value),
          ),
        ],
      ],
    );
  }

  Widget _buildContentPanel(_SchulteContentStats stats) {
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _chips<SchulteSourceMode>(
          title: _i18n.t('toolbox.mindTools.schulte.content_source.5b6fa8e4'),
          values: SchulteSourceMode.values,
          selected: _sourceMode,
          keyBuilder: (value) => Key('schulte-source-${value.id}'),
          labelBuilder: _sourceLabel,
          onSelected: (value) => _updateConfig(() {
            _sourceMode = value;
            if (value == SchulteSourceMode.custom) {
              _contentPanelExpanded = true;
            }
          }),
        ),
        const SizedBox(height: 16),
        if (_sourceMode == SchulteSourceMode.custom) ...<Widget>[
          _chips<SchulteContentSplitMode>(
            title: _i18n.t('toolbox.mindTools.schulte.split_mode.444f1087'),
            values: SchulteContentSplitMode.values,
            selected: _splitMode,
            keyBuilder: (value) => Key('schulte-split-${value.id}'),
            labelBuilder: _splitModeLabel,
            onSelected: (value) => _updateConfig(() => _splitMode = value),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('schulte-content-input'),
            controller: _contentController,
            minLines: 5,
            maxLines: 8,
            decoration: InputDecoration(
              border: const OutlineInputBorder(),
              hintText: _i18n.t(
                'toolbox.mindTools.schulte.enter_sentences_character_sequences_or_short_word.de054a95',
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            _i18n.t(
              'toolbox.mindTools.schulte.content_is_consumed_in_order_with_the.aebd9ad2',
            ),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: <Widget>[
              FilterChip(
                key: const Key('schulte-strip-whitespace'),
                selected: _stripWhitespace,
                label: Text(
                  _i18n.t('toolbox.mindTools.schulte.trim_whitespace.3d4c18e7'),
                ),
                onSelected: (value) =>
                    _updateConfig(() => _stripWhitespace = value),
              ),
              FilterChip(
                key: const Key('schulte-ignore-punctuation'),
                selected: _ignorePunctuation,
                label: Text(
                  _i18n.t(
                    'toolbox.mindTools.schulte.ignore_punctuation.542c2ba0',
                  ),
                ),
                onSelected: (value) =>
                    _updateConfig(() => _ignorePunctuation = value),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              color: theme.colorScheme.surfaceContainerHighest,
            ),
            child: Text(
              _i18n.t(
                'toolbox.mindTools.schulte.entries_value_unique_value_duplicate_groups_value.e7285b91',
                params: <String, Object?>{
                  'total': stats.total,
                  'unique': stats.unique,
                  'duplicateKinds': stats.duplicateKinds,
                },
              ),
              key: const Key('schulte-content-stats'),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            _i18n.t(
              'toolbox.mindTools.schulte.this_screen_uses_value_of_value_items.a043d07f',
              params: <String, Object?>{
                'visible': stats.visible,
                'total': stats.total,
                'boardSize': stats.boardSize,
              },
            ),
            style: theme.textTheme.bodySmall,
          ),
          if (stats.hidden > 0) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              _i18n.t(
                'toolbox.mindTools.schulte.value_additional_items_are_hidden_on_this.01f27648',
                params: <String, Object?>{'hidden': stats.hidden},
              ),
              style: theme.textTheme.bodySmall,
            ),
          ],
        ] else
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              color: theme.colorScheme.surfaceContainerHighest,
            ),
            child: Text(
              _i18n.t(
                'toolbox.mindTools.schulte.switch_to_custom_content_to_train_with.9b8d8608',
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildAssistPanel(String hint) {
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        SwitchListTile(
          key: const Key('schulte-highlight-next-switch'),
          contentPadding: EdgeInsets.zero,
          value: _highlightNextTarget,
          title: Text(
            _i18n.t('toolbox.mindTools.schulte.highlight_next_target.071673e0'),
          ),
          subtitle: Text(
            _i18n.t(
              'toolbox.mindTools.schulte.when_duplicate_content_exists_all_valid_cells.02ec9af7',
            ),
          ),
          onChanged: (value) => _toggle(() => _highlightNextTarget = value),
        ),
        if (_sourceMode == SchulteSourceMode.custom) ...<Widget>[
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _showMemoryHint,
            title: Text(
              _i18n.t('toolbox.mindTools.schulte.show_memory_hint.a9c9504d'),
            ),
            subtitle: Text(
              _i18n.t(
                'toolbox.mindTools.schulte.generate_a_compact_prompt_from_the_visible.459aaecb',
              ),
            ),
            onChanged: (value) => _toggle(() => _showMemoryHint = value),
          ),
          if (_showMemoryHint) ...<Widget>[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                color: theme.colorScheme.surfaceContainerHighest,
              ),
              child: Text(
                hint.isEmpty
                    ? _i18n.t(
                        'toolbox.mindTools.schulte.add_custom_content_to_generate_a_memory.c25e6bdd',
                      )
                    : hint,
                key: const Key('schulte-memory-hint'),
              ),
            ),
            const SizedBox(height: 8),
          ],
        ],
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          key: const Key('schulte-penalty-switch'),
          value: _wrongTapPenaltyEnabled,
          title: Text(
            _i18n.t('toolbox.mindTools.schulte.wrong_tap_penalty.1e560f81'),
          ),
          subtitle: Text(
            _i18n.t(
              'toolbox.mindTools.schulte.timed_modes_add_a_1_second_penalty.e300d1a8',
            ),
          ),
          onChanged: (value) => _toggle(() => _wrongTapPenaltyEnabled = value),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _hapticsEnabled,
          title: Text(_i18n.t('toolbox.mindTools.schulte.haptics.7f19ba14')),
          subtitle: Text(
            _i18n.t(
              'toolbox.mindTools.schulte.provide_light_haptic_feedback_for_correct_and.50bbb766',
            ),
          ),
          onChanged: (value) => _toggle(() => _hapticsEnabled = value),
        ),
        const SizedBox(height: 8),
        Text(
          _i18n.t('toolbox.mindTools.schulte.current_best_record.8be6e28a'),
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 6),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            color: theme.colorScheme.surfaceContainerHighest,
          ),
          child: Text(
            _bestDescription(),
            key: const Key('schulte-best-record-text'),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: <Widget>[
            OutlinedButton.icon(
              key: const Key('schulte-clear-current-record'),
              onPressed: _hasCurrentRecord ? _clearCurrentRecord : null,
              icon: const Icon(Icons.cleaning_services_outlined),
              label: Text(
                _i18n.t('toolbox.mindTools.schulte.clear_current.a1706539'),
              ),
            ),
            OutlinedButton.icon(
              key: const Key('schulte-clear-all-records'),
              onPressed: _hasAnyRecord ? _clearAllRecords : null,
              icon: const Icon(Icons.delete_sweep_outlined),
              label: Text(
                _i18n.t('toolbox.mindTools.schulte.clear_all.c44d8cf4'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildOverview() {
    final theme = Theme.of(context);

    Widget metric(String label, String value) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            textAlign: TextAlign.center,
            style: theme.textTheme.labelMedium,
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              maxLines: 1,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        color: theme.colorScheme.surfaceContainerLow,
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: metric(
              _i18n.t('toolbox.mindTools.schulte.next.52d78e26'),
              _nextTarget ?? '--',
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: metric(
              _i18n.t('toolbox.mindTools.schulte.progress.ea452572'),
              '$_nextIndex / ${_board.sequence.length}',
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: ValueListenableBuilder<int>(
              valueListenable: _displayTime,
              builder: (context, time, _) => metric(
                _mode == SchultePlayMode.timer
                    ? _i18n.t('toolbox.mindTools.schulte.elapsed.590f9127')
                    : _i18n.t('toolbox.mindTools.schulte.remaining.e4f802a9'),
                _formatDuration(time),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTrainingPanel() {
    final theme = Theme.of(context);
    final note =
        _sourceMode == SchulteSourceMode.custom && _board.sequence.isEmpty
        ? _i18n.t(
            'toolbox.mindTools.schulte.enter_content_first_to_generate_the_grid.05703290',
          )
        : _i18n.t(
            'toolbox.mindTools.schulte.timing_begins_on_the_first_correct_tap.e948402c',
          );

    return _panel(
      title: _statusTitle(),
      subtitle: _statusBody(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: <Widget>[
              FilledButton.icon(
                onPressed: _board.sequence.isEmpty ? null : _restartRound,
                icon: Icon(
                  _runState == _RunState.idle
                      ? Icons.autorenew_rounded
                      : Icons.refresh_rounded,
                ),
                label: Text(
                  _runState == _RunState.idle
                      ? _i18n.t(
                          'toolbox.mindTools.schulte.refresh_board.ea7e5e89',
                        )
                      : _i18n.t('toolbox.mindTools.schulte.restart.ad54dd61'),
                ),
              ),
              OutlinedButton.icon(
                onPressed: _board.sequence.isEmpty ? null : _reshuffleBoard,
                icon: const Icon(Icons.shuffle_rounded),
                label: Text(
                  _i18n.t('toolbox.mindTools.schulte.reshuffle.e4cf2fc5'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            note,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              ToolboxMetricCard(
                label: _i18n.t('toolbox.mindTools.schulte.best.cc3085e0'),
                value: _bestValue(),
              ),
              if (_mode == SchultePlayMode.jump)
                ToolboxMetricCard(
                  label: _i18n.t('toolbox.mindTools.schulte.score.e88e14ea'),
                  value: '$_jumpScore',
                )
              else
                ToolboxMetricCard(
                  label: _i18n.t('toolbox.mindTools.schulte.mistakes.24aa307d'),
                  value: '$_mistakes',
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _FoldPanel extends StatelessWidget {
  const _FoldPanel({
    required this.toggleKey,
    required this.title,
    required this.subtitle,
    required this.summary,
    required this.expanded,
    required this.onToggle,
    required this.child,
  });

  final Key toggleKey;
  final String title;
  final String subtitle;
  final String summary;
  final bool expanded;
  final VoidCallback onToggle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: <Widget>[
          InkWell(
            key: toggleKey,
            onTap: onToggle,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          title,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          subtitle,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            color: theme.colorScheme.surfaceContainerLow,
                            border: Border.all(
                              color: theme.colorScheme.outlineVariant,
                            ),
                          ),
                          child: Text(
                            summary,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  AnimatedRotation(
                    turns: expanded ? 0.5 : 0,
                    duration: const Duration(milliseconds: 180),
                    child: Icon(
                      Icons.keyboard_arrow_down_rounded,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeInOut,
            child: expanded
                ? Column(
                    children: <Widget>[
                      Divider(
                        height: 1,
                        color: theme.colorScheme.outlineVariant,
                      ),
                      Padding(padding: const EdgeInsets.all(16), child: child),
                    ],
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}
