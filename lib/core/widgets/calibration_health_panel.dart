import 'package:autopulse_ai/core/theme/app_colors.dart';
import 'package:flutter/material.dart';

/// Compact health presentation. Experimental replay is visibly distinct from
/// qualified assessment and never changes the stored daily score.
class CalibrationHealthPanel extends StatelessWidget {
  const CalibrationHealthPanel({
    super.key,
    required this.calibration,
    this.latestRun,
    this.runSelector,
    this.isLatestRun = true,
  });
  final Map<String, dynamic> calibration;
  final Map<String, dynamic>? latestRun;
  final Widget? runSelector;
  final bool isLatestRun;
  @override
  Widget build(BuildContext context) {
    final c = calibration;
    if (c['state'] != 'frozen') return _CalibrationBanner(calibration: c);
    final latest = latestRun;
    final preview = latest?['preview'] as Map?;
    final previewScore = preview?['score'] as num?;
    final experimental = latest?['score'] == null && previewScore != null;
    final score =
        (latest?['score'] as num?) ?? (experimental ? previewScore : null);
    return Card(
      key: const ValueKey('daily-health-card'),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (latest != null) ...[
              Text(
                'Baseline consistency',
                key: const ValueKey('latest-run-health'),
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 4),
              if (runSelector case final Widget selector) ...[
                const SizedBox(height: 12),
                selector,
              ] else
                Text(
                  '${isLatestRun ? 'Latest saved run' : 'Saved run'} · ${_atLabel(context, latest['started_at'] as String)}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              const SizedBox(height: 16),
              if (score != null)
                _Score(value: score.toInt())
              else
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Text(
                    switch (latest['status']) {
                      'pending' => 'Assessment pending',
                      'reference' => 'Reference drive',
                      _ => 'Score unavailable',
                    },
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                ),
              const SizedBox(height: 12),
              if (experimental)
                Center(
                  child: Tooltip(
                    message: preview?['reference_replay'] == true
                        ? 'Reference replay; not an independent assessment. Uses relaxed reliability, duration and coverage requirements.'
                        : 'Limited-data comparison with relaxed reliability, duration and coverage requirements; not a qualified daily score.',
                    child: const Chip(
                      avatar: Icon(Icons.science_outlined, size: 18),
                      label: Text('Preview'),
                    ),
                  ),
                ),
            ] else
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: Text('No saved runs yet', textAlign: TextAlign.center),
              ),
          ],
        ),
      ),
    );
  }
}

class _Score extends StatelessWidget {
  const _Score({required this.value});
  final int value;
  @override
  Widget build(BuildContext context) => Center(
    child: SizedBox(
      width: 166,
      height: 166,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: CircularProgressIndicator(
              value: value / 100,
              strokeWidth: 8,
              backgroundColor: AppColors.border,
              color: value < 100 ? AppColors.warning : AppColors.success,
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '$value',
                    style: Theme.of(context).textTheme.displayLarge
                        ?.copyWith(fontWeight: FontWeight.w800),
                  ),
                  const Text('out of 100'),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _CalibrationBanner extends StatelessWidget {
  const _CalibrationBanner({required this.calibration});
  final Map<String, dynamic> calibration;
  @override
  Widget build(BuildContext context) {
    final restoring = calibration['restoring'] == true;
    final progress = ((calibration['progress'] as num?) ?? 0).round().clamp(
      0,
      99,
    );
    final transfer = calibration['restore_progress'] as double?;
    return Card(
      key: const ValueKey('calibration-banner'),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  restoring
                      ? Icons.cloud_download_outlined
                      : Icons.tune_rounded,
                  color: AppColors.primary,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    restoring
                        ? 'Restoring your history'
                        : 'Calibrating your baseline',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            LinearProgressIndicator(
              value: restoring ? transfer : progress / 100,
              minHeight: 8,
              borderRadius: BorderRadius.circular(4),
              semanticsLabel: restoring
                  ? 'History restore'
                  : 'Calibration readiness',
            ),
            const SizedBox(height: 10),
            Text(
              restoring
                  ? 'Your saved runs rebuild this car’s baseline.'
                  : '$progress%',
            ),
            const SizedBox(height: 8),
            Text(
              calibration['message'] as String? ??
                  'Save normal drives on different days.',
            ),
          ],
        ),
      ),
    );
  }
}

String _atLabel(BuildContext context, String timestamp) {
  final at = DateTime.parse(timestamp).toLocal();
  final l = MaterialLocalizations.of(context);
  return '${l.formatMediumDate(at)} · ${l.formatTimeOfDay(TimeOfDay.fromDateTime(at))}';
}
