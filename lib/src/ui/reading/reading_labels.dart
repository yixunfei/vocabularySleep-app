import '../../i18n/app_i18n.dart';
import '../../models/reading_material.dart';
import '../../models/study_sense_snapshot.dart';

String readingLanguageLabel(AppI18n i18n, String code) {
  final base = code.split('-').first.toLowerCase();
  return AppI18n.supportedLanguages.contains(base)
      ? i18n.languageName(code)
      : code;
}

String readingGenreLabel(AppI18n i18n, ReadingGenre genre) =>
    i18n.t(switch (genre) {
      ReadingGenre.story => 'reading.create.story',
      ReadingGenre.practical => 'reading.create.practical',
      ReadingGenre.email => 'reading.create.email',
      ReadingGenre.instructions => 'reading.create.instructions',
    });

String readingSourceLabel(AppI18n i18n, ReadingMaterialSource source) =>
    i18n.t(switch (source) {
      ReadingMaterialSource.dictionary => 'ai.usage.dictionary_example',
      ReadingMaterialSource.template => 'reading.source.template',
      ReadingMaterialSource.online => 'ai.source.online',
    });

String readingMaterialLabel(
  AppI18n i18n, {
  required String language,
  required ReadingGenre? genre,
  required ReadingMaterialSource source,
}) => [
  if (language.toLowerCase() != 'und') readingLanguageLabel(i18n, language),
  if (genre != null) readingGenreLabel(i18n, genre),
  readingSourceLabel(i18n, source),
].join(' · ');

String readingTranslationLabel(AppI18n i18n, String language) => i18n.t(
  'reading.create.translation_language',
  params: {'language': readingLanguageLabel(i18n, language)},
);

String readingTargetLabel(StudySenseSnapshot target) =>
    [target.word, target.meaning, ?target.sourceName].join(' · ');
