import 'package:flutter/material.dart';
import '../../i18n/app_i18n.dart';

enum PracticePreparationStatus {
  loading,
  ready,
  failed,
  unsupported,
  sourceUnavailable,
}

class PracticeSessionPreparationView extends StatelessWidget {
  const PracticeSessionPreparationView({
    super.key,
    required this.status,
    required this.i18n,
    required this.onRetry,
    required this.onBack,
  });
  final PracticePreparationStatus status;
  final AppI18n i18n;
  final VoidCallback onRetry;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final loading = status == PracticePreparationStatus.loading;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: Semantics(
            key: ValueKey('practice-preparation-${status.name}'),
            liveRegion: true,
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (loading) const LinearProgressIndicator(),
                    if (loading) const SizedBox(height: 16),
                    Text(
                      i18n.t(
                        loading
                            ? 'practice.session.prepare.loading'
                            : 'practice.session.prepare.failed',
                      ),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    if (!loading) ...[
                      const SizedBox(height: 12),
                      Text(
                        i18n.t(switch (status) {
                          PracticePreparationStatus.unsupported =>
                            'practice.session.prepare.unsupported',
                          PracticePreparationStatus.sourceUnavailable =>
                            'reading.practice.unavailable',
                          _ => 'practice.session.prepare.retry_hint',
                        }),
                      ),
                    ],
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      children: [
                        if (status == PracticePreparationStatus.failed)
                          FilledButton(
                            key: const ValueKey('practice-preparation-retry'),
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(48, 48),
                            ),
                            onPressed: onRetry,
                            child: Text(i18n.t('practice.recovery.retry')),
                          ),
                        TextButton(
                          key: const ValueKey('practice-preparation-back'),
                          style: TextButton.styleFrom(
                            minimumSize: const Size(48, 48),
                          ),
                          onPressed: onBack,
                          child: Text(
                            i18n.t(
                              'inline.ui.pages.practice_session_page.back_1b5005',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
