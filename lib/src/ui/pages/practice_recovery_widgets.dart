part of 'practice_recovery_page.dart';

class _PracticeRecoveryTile extends StatelessWidget {
  const _PracticeRecoveryTile({
    required this.row,
    required this.i18n,
    required this.enabled,
    required this.onResume,
    required this.onEnd,
  });
  final Map<String, Object?> row;
  final AppI18n i18n;
  final bool enabled;
  final VoidCallback onResume, onEnd;

  @override
  Widget build(BuildContext context) {
    final id = row['session_id'] as String;
    final status = row['status'];
    final supported =
        row['recoverability'] == 'complete' ||
        row['recoverability'] == 'pinned_content';
    final open = status == 'active' || status == 'paused';
    final completed = status == 'completed';
    final statusKey = switch (status) {
      'active' => 'practice.recovery.active',
      'paused' => 'practice.recovery.paused',
      'completed' => 'practice.recovery.completed',
      _ => 'practice.recovery.abandoned',
    };
    return Card(
      key: ValueKey('practice-recovery-row-$id'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              row['title'] as String,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(
              i18n.t(
                'practice.recovery.progress',
                params: {'answered': row['cursor'], 'total': row['total']},
              ),
            ),
            Text(
              i18n.t(supported ? statusKey : 'practice.recovery.unavailable'),
            ),
            if (supported && (open || completed))
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  FilledButton(
                    key: ValueKey('practice-recovery-resume-$id'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: enabled ? onResume : null,
                    child: Text(
                      i18n.t(
                        completed
                            ? 'practice.recovery.results'
                            : 'practice.recovery.continue',
                      ),
                    ),
                  ),
                  if (open)
                    TextButton(
                      key: ValueKey('practice-recovery-end-$id'),
                      style: TextButton.styleFrom(
                        minimumSize: const Size(48, 48),
                      ),
                      onPressed: enabled ? onEnd : null,
                      child: Text(i18n.t('practice.recovery.end')),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _PracticeRecoveryError extends StatelessWidget {
  const _PracticeRecoveryError({
    required this.i18n,
    required this.messageKey,
    required this.onRetry,
  });
  final AppI18n i18n;
  final String messageKey;
  final VoidCallback? onRetry;
  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              i18n.t(messageKey),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
            TextButton(
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: onRetry,
              child: Text(i18n.t('practice.recovery.retry')),
            ),
          ],
        ),
      ),
    ),
  );
}
