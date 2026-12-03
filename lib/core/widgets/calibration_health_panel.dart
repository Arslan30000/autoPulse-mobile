import 'package:autopulse_ai/services/diagnostics/diagnostic_scorer.dart';
import 'package:autopulse_ai/models/driving_context.dart';
import 'package:autopulse_ai/core/theme/app_colors.dart';
import 'package:flutter/material.dart';

/// The headline on Vehicle Health has one state at a time: collection or a
/// dated assessment. Missing evidence deliberately has no numerical score.
class CalibrationHealthPanel extends StatefulWidget {
  const CalibrationHealthPanel({
    super.key,
    required this.calibration,
    required this.days,
    required this.now,
    this.onRebuild,
    this.latestRun,
    this.onOpenLatestRun,
  });

  final Map<String, dynamic> calibration;
  final List<Map<String, dynamic>> days;
  final DateTime now;
  final VoidCallback? onRebuild;
  final Map<String, dynamic>? latestRun;
  final VoidCallback? onOpenLatestRun;

  @override
  State<CalibrationHealthPanel> createState() => _CalibrationHealthPanelState();
}

class _CalibrationHealthPanelState extends State<CalibrationHealthPanel> {
  String? _selectedDate;

  @override
  Widget build(BuildContext context) {
    if (widget.calibration['state'] != 'frozen') {
      return _CalibrationBanner(calibration: widget.calibration);
    }
    final scorePid = widget.calibration['score_pid'] as int?;
    final scoreConditions =
        (widget.calibration['score_contexts'] as List? ?? [])
            .cast<String>()
            .map(
              (key) => DrivingState.values.byName(key.split(':').first).label,
            )
            .toSet()
            .join(', ');
    final signal = scorePid == null
        ? 'airflow'
        : signalParameter(scorePid).label.toLowerCase();
    final modeled = (widget.calibration['modeled_pids'] as List? ?? [])
        .cast<int>()
        .map((pid) => signalParameter(pid).label)
        .join(', ');
    final noReliableComparison =
        scoreConditions.isEmpty &&
        (widget.calibration['limited_contexts'] as List? ?? []).isNotEmpty;
    final today = _dateKey(widget.now.toLocal());
    final dates = {
      today,
      ...widget.days.map((day) => day['date'] as String),
    }.where((day) => day.compareTo(today) <= 0).toList()..sort();
    final latestRecorded = dates.lastWhere(
      (date) => widget.days.any(
        (day) => day['date'] == date && ((day['drive_count'] as int?) ?? 0) > 0,
      ),
      orElse: () => today,
    );
    final selected = dates.contains(_selectedDate)
        ? _selectedDate!
        : latestRecorded;
    final index = dates.indexOf(selected);
    final day = widget.days.where((day) => day['date'] == selected).firstOrNull;
    final score = (day?['score'] as num?)?.toInt();
    final assessed = (day?['assessed_seconds'] as num?) ?? 0;
    final coverage = (day?['coverage'] as num?) ?? 0;
    final affected = (day?['event_seconds'] as num?) ?? 0;
    final drives = (day?['drive_count'] as int?) ?? 0;
    final hasData = drives > 0;
    final color = score == null
        ? AppColors.textSecondary
        : affected > 0
        ? AppColors.warning
        : Color.lerp(AppColors.success, AppColors.textPrimary, .25)!;
    final text = Theme.of(context).textTheme;

    return Card(
      key: const ValueKey('daily-health-card'),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.latestRun case final Map<String, dynamic> latest) ...[
              _LatestRunAssessment(run: latest, onOpen: widget.onOpenLatestRun),
              const SizedBox(height: 16),
              const Divider(),
              const SizedBox(height: 16),
            ],
            Text('Daily vehicle health', style: text.titleLarge),
            const SizedBox(height: 4),
            Text(
              scorePid == null
                  ? 'Baseline consistency'
                  : 'Baseline consistency · $signal',
              style: text.bodyMedium?.copyWith(color: AppColors.textSecondary),
            ),
            if (modeled.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text('Learned comparisons: $modeled'),
              if (scoreConditions.isNotEmpty)
                Text('Score conditions: $scoreConditions'),
              const Text(
                'Driving context uses RPM, speed, engine load and throttle.',
              ),
              if ((widget.calibration['limited_contexts'] as List? ?? [])
                  .isNotEmpty)
                const Text(
                  'Limited monitoring: some learned comparisons are too uncertain to score. Those intervals remain unassessed.',
                ),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                IconButton(
                  tooltip: 'Previous recorded day',
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  onPressed: index > 0
                      ? () => setState(() => _selectedDate = dates[index - 1])
                      : null,
                  icon: const Icon(Icons.chevron_left_rounded),
                ),
                Expanded(
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      '${selected == today ? 'Today · ' : ''}${_dateLabel(context, selected)}',
                      textAlign: TextAlign.center,
                      style: text.titleSmall,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Next recorded day',
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  onPressed: index < dates.length - 1
                      ? () => setState(() => _selectedDate = dates[index + 1])
                      : null,
                  icon: const Icon(Icons.chevron_right_rounded),
                ),
              ],
            ),
            const SizedBox(height: 20),
            if (score != null) ...[
              Center(
                child: Semantics(
                  label: 'Baseline consistency: $score out of 100',
                  child: ExcludeSemantics(
                    child: SizedBox.square(
                      dimension: 180,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          SizedBox.expand(
                            child: CircularProgressIndicator(
                              value: score / 100,
                              strokeWidth: 10,
                              strokeCap: StrokeCap.round,
                              color: color,
                              backgroundColor: AppColors.border,
                            ),
                          ),
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              FittedBox(
                                child: Text(
                                  '$score',
                                  style: text.displayLarge?.copyWith(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              Text('out of 100', style: text.bodyMedium),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Text(
                affected > 0
                    ? 'Sustained changes detected'
                    : 'Consistent with your baseline',
                textAlign: TextAlign.center,
                style: text.titleMedium?.copyWith(color: color),
              ),
              const SizedBox(height: 6),
              Text(
                affected > 0
                    ? '${_duration(affected)} of assessed $signal readings differed persistently. Review the findings below.'
                    : 'No sustained $signal deviations in the assessed parts of these drives.',
                textAlign: TextAlign.center,
                style: text.bodyMedium?.copyWith(
                  color: AppColors.textSecondary,
                ),
              ),
            ] else ...[
              const Icon(
                Icons.insights_rounded,
                size: 40,
                color: AppColors.textSecondary,
              ),
              const SizedBox(height: 12),
              Text(
                noReliableComparison
                    ? 'Reference needs review'
                    : hasData
                    ? 'Not enough data for a score'
                    : 'Your next drive starts here',
                textAlign: TextAlign.center,
                style: text.titleMedium,
              ),
              const SizedBox(height: 8),
              Text(
                noReliableComparison
                    ? 'The learned comparisons are too uncertain for a daily score. Saved measurements remain available for inspection; no fault is inferred.'
                    : hasData
                    ? 'A daily score needs at least 5 assessed minutes and 80% coverage. Missing readings and unfamiliar conditions stay unscored.'
                    : 'Save a drive to see this day’s score. Your reference is ready and stays fixed as you drive.',
                textAlign: TextAlign.center,
                style: text.bodyMedium?.copyWith(
                  color: AppColors.textSecondary,
                ),
              ),
            ],
            const SizedBox(height: 24),
            const Divider(),
            const SizedBox(height: 16),
            Wrap(
              spacing: 24,
              runSpacing: 14,
              alignment: WrapAlignment.spaceBetween,
              children: [
                _Metric(label: 'Assessed', value: _duration(assessed)),
                _Metric(
                  label: 'Coverage',
                  value: '${(coverage * 100).round()}%',
                ),
                _Metric(label: 'Saved drives', value: '$drives'),
              ],
            ),
            const SizedBox(height: 20),
            Text(
              'Updated after saved drives · Reference v${widget.calibration['reference_version'] ?? 0}',
              style: text.bodySmall?.copyWith(color: AppColors.textSecondary),
            ),
            if (widget.calibration['historical_unverified'] == true) ...[
              const SizedBox(height: 8),
              Text(
                'Built using uploaded history. Historical ECU-scan evidence is unavailable; this reference does not certify a healthy car.',
                style: text.bodySmall?.copyWith(color: AppColors.warning),
              ),
            ],
            const SizedBox(height: 6),
            Text(
              'This score tracks $signal consistency against your car’s baseline. It does not measure engine wear or rule out faults.',
              style: text.bodySmall?.copyWith(color: AppColors.textSecondary),
            ),
            if (widget.onRebuild != null &&
                !(widget.calibration['context_model']?.toString().startsWith(
                      'baseline-snapshot-v2',
                    ) ??
                    false)) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: widget.onRebuild,
                icon: const Icon(Icons.update_rounded),
                label: const Text('Rebuild with updated model'),
              ),
              Text(
                'Keeps your saved drives and previous reference. Uses available sensors without requiring MAF.',
                style: text.bodySmall?.copyWith(color: AppColors.textSecondary),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _LatestRunAssessment extends StatelessWidget {
  const _LatestRunAssessment({required this.run, this.onOpen});
  final Map<String, dynamic> run;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final at = DateTime.parse(run['started_at'] as String).toLocal();
    final localizations = MaterialLocalizations.of(context);
    final score = run['score'] as num?;
    final status = run['status'] as String;
    final detail = switch (status) {
      'pending' =>
        'Preparing this run’s assessment. An older score is not substituted.',
      'reference' => 'Used to establish your reference, not an independent health assessment.',
      'ready' => 'Consistency with the frozen baseline; not a mechanical-health diagnosis.',
      _ => 'Score unavailable: this run needs 5 assessed minutes and 80% coverage with reliable comparisons.',
    };
    final text = Theme.of(context).textTheme;
    return Semantics(
      container: true,
      liveRegion: true,
      child: Column(
        key: const ValueKey('latest-run-health'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Latest saved run', style: text.titleMedium),
          const SizedBox(height: 4),
          Text(
            '${localizations.formatMediumDate(at)} · '
            '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(at))}',
            style: text.bodySmall?.copyWith(color: AppColors.textSecondary),
          ),
          const SizedBox(height: 10),
          Text(
            score != null
                ? '${score.round()} / 100'
                : switch (status) {
                    'pending' => 'Assessment pending',
                    'reference' => 'Reference drive',
                    _ => 'Score unavailable',
                  },
            style: text.headlineSmall,
          ),
          const SizedBox(height: 6),
          Text(detail, style: text.bodyMedium),
          if (status != 'pending' && status != 'reference') ...[
            const SizedBox(height: 8),
            Text(
              '${_duration((run['assessed_seconds'] as num?) ?? 0)} assessed · '
              '${(((run['coverage'] as num?) ?? 0) * 100).round()}% coverage',
              style: text.bodySmall?.copyWith(color: AppColors.textSecondary),
            ),
          ],
          if (onOpen != null)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: onOpen,
                icon: const Icon(Icons.insights_outlined),
                label: const Text('View latest run'),
              ),
            ),
        ],
      ),
    );
  }
}

class _CalibrationBanner extends StatelessWidget {
  const _CalibrationBanner({required this.calibration});
  final Map<String, dynamic> calibration;

  @override
  Widget build(BuildContext context) {
    final fitDays = (calibration['fitting_days'] as int?) ?? 0;
    final checkDays = (calibration['calibration_days'] as int?) ?? 0;
    final drives = (calibration['qualified_drives'] as int?) ?? 0;
    final seconds = (calibration['usable_seconds'] as num?) ?? 0;
    final progress = ((calibration['progress'] as num?) ?? 0).round().clamp(
      0,
      99,
    );
    final message =
        calibration['message'] as String? ??
        'Save drives on different days to build your car’s reference.';
    final text = Theme.of(context).textTheme;
    return Semantics(
      container: true,
      child: Container(
        key: const ValueKey('calibration-banner'),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: Color.alphaBlend(
            AppColors.primary.withValues(alpha: .06),
            AppColors.surface,
          ),
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.tune_rounded,
                  color: AppColors.primary,
                  size: 26,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Calibrating your baseline',
                    style: text.titleLarge,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              'Learning what is usual for your car, across everyday driving conditions.',
              style: text.bodyMedium?.copyWith(
                color: AppColors.textSecondary,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: Text('Calibration progress', style: text.titleSmall),
                ),
                Text(
                  '$progress%',
                  style: text.titleMedium?.copyWith(
                    color: Color.lerp(
                      AppColors.primary,
                      AppColors.textPrimary,
                      .25,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            LinearProgressIndicator(
              value: progress / 100,
              minHeight: 8,
              borderRadius: BorderRadius.circular(4),
              backgroundColor: AppColors.border,
              semanticsLabel: 'Calibration readiness',
              semanticsValue: '$progress',
            ),
            const SizedBox(height: 8),
            Text(
              'Readiness checks, not a countdown',
              style: text.bodySmall?.copyWith(color: AppColors.textSecondary),
            ),
            const SizedBox(height: 20),
            _CalibrationStep(
              complete: fitDays >= 2,
              label: 'Build the reference',
              detail: '${fitDays.clamp(0, 2)} of 2 fitting days recorded',
            ),
            const SizedBox(height: 16),
            _CalibrationStep(
              complete: false,
              label: 'Check it on a later day',
              detail: checkDays > 0
                  ? 'Checking usable data and condition coverage'
                  : 'A separate drive checks the learned ranges',
            ),
            const SizedBox(height: 20),
            Text(message, style: text.bodyMedium),
            const SizedBox(height: 16),
            const Divider(),
            const SizedBox(height: 14),
            Wrap(
              spacing: 20,
              runSpacing: 10,
              children: [
                Text(
                  '$drives qualifying ${drives == 1 ? 'drive' : 'drives'}',
                  style: text.bodySmall?.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
                Text(
                  '${_duration(seconds)} usable data',
                  style: text.bodySmall?.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              'Uploaded runs for this account and car can supply calibration data. For new drives, keep the adapter connected at recording start and stop so ECU codes can be checked.',
              style: text.bodySmall?.copyWith(
                color: AppColors.textSecondary,
                height: 1.5,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CalibrationStep extends StatelessWidget {
  const _CalibrationStep({
    required this.complete,
    required this.label,
    required this.detail,
  });
  final bool complete;
  final String label;
  final String detail;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(
        complete
            ? Icons.check_circle_rounded
            : Icons.radio_button_unchecked_rounded,
        color: complete ? AppColors.success : AppColors.textTertiary,
        size: 22,
        semanticLabel: complete ? 'Complete' : 'Pending',
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 3),
            Text(
              detail,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: AppColors.textSecondary),
            ),
          ],
        ),
      ),
    ],
  );
}

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(value, style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 3),
      Text(
        label,
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: AppColors.textSecondary),
      ),
    ],
  );
}

String _dateKey(DateTime at) =>
    '${at.year.toString().padLeft(4, '0')}-${at.month.toString().padLeft(2, '0')}-${at.day.toString().padLeft(2, '0')}';

String _dateLabel(BuildContext context, String date) =>
    MaterialLocalizations.of(context).formatMediumDate(DateTime.parse(date));

String _duration(num seconds) {
  final minutes = seconds ~/ 60;
  if (minutes >= 60) return '${minutes ~/ 60}h ${minutes % 60}m';
  if (minutes > 0) return '${minutes}m';
  return '${seconds.floor()}s';
}
