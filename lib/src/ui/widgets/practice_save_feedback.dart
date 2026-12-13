import 'package:flutter/material.dart';
import '../../i18n/app_i18n.dart';

class PracticeSaveFeedback extends StatelessWidget {
  const PracticeSaveFeedback({
    super.key,
    required this.i18n,
    required this.saving,
    required this.onRetry,
    this.preparingNext = false,
  });
  final AppI18n i18n;
  final bool saving;
  final VoidCallback onRetry;
  final bool preparingNext;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  saving
                      ? const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.error_outline),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      preparingNext
                          ? i18n.t('practice.session.prepare.loading')
                          : saving
                          ? i18n.t('practice.session.save.saving')
                          : i18n.t('practice.session.save.failed'),
                    ),
                  ),
                ],
              ),
              if (!saving) ...[
                const SizedBox(height: 8),
                Text(i18n.t('practice.session.save.retry_hint')),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: onRetry,
                    child: Text(i18n.t('practice.session.save.retry')),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}
