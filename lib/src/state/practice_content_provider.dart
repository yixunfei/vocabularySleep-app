import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../services/learning/practice_content_preparation.dart';

final practiceContentPreparationProvider = Provider<PracticeContentPreparation>(
  (_) => preparePracticeContent,
);
