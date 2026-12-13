#include <stddef.h>
#include <string.h>

#ifdef _WIN32
#define EXPORT __declspec(dllexport)
#else
#define EXPORT __attribute__((visibility("default")))
#endif

typedef const char *(*db_filename)(void *, const char *);
typedef int (*exec_callback)(void *, int, char **, char **);
typedef int (*db_exec)(void *, const char *, exec_callback, void *, char **);

static const char *limited_path;
static db_filename get_filename;
static db_exec execute;

EXPORT void lexicon_configure_page_limit(
    const char *path, db_filename filename, db_exec exec) {
  limited_path = path;
  get_filename = filename;
  execute = exec;
}

static int is_limited_path(const char *file) {
  if (file == NULL || limited_path == NULL) return 0;
#ifdef _WIN32
  const char *target = limited_path;
  while (*file && *target) {
    char a = *file++;
    char b = *target++;
    if (a == '\\') a = '/';
    if (b == '\\') b = '/';
    if (a >= 'A' && a <= 'Z') a += 'a' - 'A';
    if (b >= 'A' && b <= 'Z') b += 'a' - 'A';
    if (a != b) return 0;
  }
  return *file == *target;
#else
  return strcmp(file, limited_path) == 0;
#endif
}

/* Keep this callback native because verification opens DBs in other isolates. */
EXPORT int lexicon_limit_database_pages(void *database, char **error, const void *api) {
  (void)error;
  (void)api;
  if (!is_limited_path(get_filename(database, "main"))) return 0;
  /* SQLite clamps the limit to the current page count on a populated file. */
  return execute(database, "PRAGMA max_page_count=1", NULL, NULL, NULL);
}
