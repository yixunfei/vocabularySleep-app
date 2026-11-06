import '../../models/learning_today_plan_request.dart';
import 'learning_today_plan.dart';
import 'learning_today_plan_worker.dart';

typedef LearningTodayPlanTask =
    Future<LearningTodayPlan> Function(LearningTodayPlanRequest request);

/// The owner checks request identity, scope, revision and date at publication.
/// An obsolete failure must not replace a newer successful preview either.
Future<LearningTodayPlan?> prepareLearningTodayPlan(
  LearningTodayPlanRequest request, {
  required bool Function() isCurrent,
  LearningTodayPlanTask run = runLearningTodayPlanInBackground,
}) async {
  if (!isCurrent()) return null;
  try {
    final result = await run(request);
    return isCurrent() ? result : null;
  } catch (_) {
    if (!isCurrent()) return null;
    rethrow;
  }
}
