import 'package:autopulse_ai/models/driving_context.dart';
import 'package:autopulse_ai/services/driving_context/context_evaluator.dart';
import 'package:autopulse_ai/services/driving_context/context_features.dart';

/// Versioned diagnostic replay, independent of the dashboard's live evaluator.
/// Load targets must never define their own operating group.
class BaselineContextEvaluator implements ContextEvaluator {
  const BaselineContextEvaluator({required this.load});
  final bool load;
  @override
  ContextSource get source => ContextSource.rules;
  @override
  String get version => 'baseline-snapshot-v2-${load ? 'load' : 'airflow'}';
  @override
  DrivingState evaluate(ContextFeatures features, DrivingState previous) =>
      const RulesContextEvaluator().evaluate(features, previous);
}
