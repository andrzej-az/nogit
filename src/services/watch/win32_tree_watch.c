/*
 * Windows-only helpers for DirectoryTreeMonitor (built only when host_machine is windows):
 * one recursive ReadDirectoryChangesW watch per working tree, and the filesystem type of a path.
 */
#include <glib.h>

#ifdef G_OS_WIN32
#include <windows.h>

/* Actions passed to the callback: FILE_ACTION_* (1..5), or one of these with a NULL path. */
#define NOGIT_WATCH_OVERFLOW (-1) /* events were lost: rescan everything */
#define NOGIT_WATCH_FAILED   (-2) /* the watch stopped working (folder gone, ...) */

typedef void (*NogitWin32WatchFunc) (const char *rel_path, int action, gpointer user_data);

typedef struct
{
  gint ref_count;
  gint stopped; /* atomic; set (on the owner's thread) before any shutdown */
  HANDLE dir;
  HANDLE stop_event;
  GThread *thread;
  GMainContext *ctx;
  NogitWin32WatchFunc func;
  gpointer user_data;
} Watch;

typedef struct
{
  Watch *w;
  char *rel;
  int action;
} WatchEvent;

static void
watch_unref (Watch *w)
{
  if (!g_atomic_int_dec_and_test (&w->ref_count))
    return;
  if (w->dir != INVALID_HANDLE_VALUE)
    CloseHandle (w->dir);
  if (w->stop_event != NULL)
    CloseHandle (w->stop_event);
  g_main_context_unref (w->ctx);
  g_free (w);
}

/* Runs on the owner's main context; nothing is delivered once the watch is stopped. */
static gboolean
deliver (gpointer data)
{
  WatchEvent *e = data;
  if (!g_atomic_int_get (&e->w->stopped))
    e->w->func (e->rel, e->action, e->w->user_data);
  return G_SOURCE_REMOVE;
}

static void
event_free (gpointer data)
{
  WatchEvent *e = data;
  watch_unref (e->w);
  g_free (e->rel);
  g_free (e);
}

static void
post (Watch *w, const char *rel, int action)
{
  WatchEvent *e = g_new0 (WatchEvent, 1);
  g_atomic_int_inc (&w->ref_count);
  e->w = w;
  e->rel = g_strdup (rel);
  e->action = action;
  g_main_context_invoke_full (w->ctx, G_PRIORITY_DEFAULT, deliver, e, event_free);
}

/* `.git` and everything under it, which RepositoryWatcher covers; skipped here to spare the
 * main loop the object and index churn of every git command. */
static gboolean
is_git_dir_path (const char *rel)
{
  return g_ascii_strncasecmp (rel, ".git", 4) == 0 && (rel[4] == '\0' || rel[4] == '/');
}

static gpointer
watch_thread (gpointer data)
{
  Watch *w = data;
  const DWORD buf_size = 64 * 1024; /* the limit for network shares */
  DWORD *buf = g_malloc (buf_size);  /* DWORD-aligned, as the API requires */
  OVERLAPPED ov;
  HANDLE waits[2];

  ZeroMemory (&ov, sizeof ov);
  ov.hEvent = CreateEventW (NULL, TRUE, FALSE, NULL);
  if (ov.hEvent == NULL)
    {
      post (w, NULL, NOGIT_WATCH_FAILED);
      goto out;
    }
  waits[0] = ov.hEvent;
  waits[1] = w->stop_event;

  while (!g_atomic_int_get (&w->stopped))
    {
      DWORD got = 0;
      ResetEvent (ov.hEvent);
      if (!ReadDirectoryChangesW (w->dir, buf, buf_size, TRUE,
                                  FILE_NOTIFY_CHANGE_FILE_NAME | FILE_NOTIFY_CHANGE_DIR_NAME
                                  | FILE_NOTIFY_CHANGE_SIZE | FILE_NOTIFY_CHANGE_LAST_WRITE
                                  | FILE_NOTIFY_CHANGE_CREATION,
                                  NULL, &ov, NULL))
        {
          post (w, NULL, NOGIT_WATCH_FAILED);
          break;
        }
      if (WaitForMultipleObjects (2, waits, FALSE, INFINITE) != WAIT_OBJECT_0)
        {
          /* Stop requested: cancel the read and wait for it to finish with the buffer. */
          CancelIoEx (w->dir, &ov);
          GetOverlappedResult (w->dir, &ov, &got, TRUE);
          break;
        }
      if (!GetOverlappedResult (w->dir, &ov, &got, FALSE))
        {
          if (GetLastError () == ERROR_NOTIFY_ENUM_DIR)
            {
              post (w, NULL, NOGIT_WATCH_OVERFLOW);
              continue;
            }
          post (w, NULL, NOGIT_WATCH_FAILED);
          break;
        }
      if (got == 0)
        {
          /* The buffer overflowed and the events were dropped. */
          post (w, NULL, NOGIT_WATCH_OVERFLOW);
          continue;
        }

      FILE_NOTIFY_INFORMATION *fni = (FILE_NOTIFY_INFORMATION *) buf;
      for (;;)
        {
          char *rel = g_utf16_to_utf8 ((const gunichar2 *) fni->FileName,
                                       (glong) (fni->FileNameLength / sizeof (WCHAR)),
                                       NULL, NULL, NULL);
          if (rel != NULL)
            {
              g_strdelimit (rel, "\\", '/');
              if (!is_git_dir_path (rel))
                post (w, rel, (int) fni->Action);
              g_free (rel);
            }
          if (fni->NextEntryOffset == 0)
            break;
          fni = (FILE_NOTIFY_INFORMATION *) ((guint8 *) fni + fni->NextEntryOffset);
        }
    }

out:
  if (ov.hEvent != NULL)
    CloseHandle (ov.hEvent);
  g_free (buf);
  watch_unref (w);
  return NULL;
}

/*
 * Starts watching `utf8_root` and everything under it. `func` runs on the calling thread's
 * thread-default main context with a `/`-separated path relative to the root and a
 * FILE_ACTION_* code, or a NULL path and NOGIT_WATCH_OVERFLOW / NOGIT_WATCH_FAILED.
 * Returns NULL when the folder can't be watched. Stop with nogit_win32_tree_watch_stop.
 */
gpointer
nogit_win32_tree_watch_start (const char *utf8_root, NogitWin32WatchFunc func, gpointer user_data)
{
  wchar_t *wroot = g_utf8_to_utf16 (utf8_root, -1, NULL, NULL, NULL);
  if (wroot == NULL)
    return NULL;

  Watch *w = g_new0 (Watch, 1);
  w->ref_count = 1;
  w->func = func;
  w->user_data = user_data;
  w->ctx = g_main_context_ref_thread_default ();
  w->dir = CreateFileW (wroot, FILE_LIST_DIRECTORY,
                        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                        NULL, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OVERLAPPED, NULL);
  g_free (wroot);
  w->stop_event = CreateEventW (NULL, TRUE, FALSE, NULL);
  if (w->dir == INVALID_HANDLE_VALUE || w->stop_event == NULL)
    {
      watch_unref (w);
      return NULL;
    }

  g_atomic_int_inc (&w->ref_count); /* the thread's */
  w->thread = g_thread_try_new ("nogit-tree-watch", watch_thread, w, NULL);
  if (w->thread == NULL)
    {
      g_atomic_int_set (&w->ref_count, 1);
      watch_unref (w);
      return NULL;
    }
  return w;
}

/* Stops the watch; call it on the thread that started it. No callback runs afterwards. */
void
nogit_win32_tree_watch_stop (gpointer watch)
{
  Watch *w = watch;
  if (w == NULL)
    return;
  g_atomic_int_set (&w->stopped, 1);
  SetEvent (w->stop_event);
  g_thread_join (w->thread);
  watch_unref (w);
}

/*
 * Filesystem type of the volume holding `utf8_path`: "remote" for network drives and UNC
 * shares, else the lower-cased volume filesystem name ("ntfs", "refs", ...). NULL if unknown.
 */
char *
nogit_win32_fs_type (const char *utf8_path)
{
  wchar_t *wpath = g_utf8_to_utf16 (utf8_path, -1, NULL, NULL, NULL);
  wchar_t root[MAX_PATH + 1];
  wchar_t fs_name[MAX_PATH + 1];
  char *result = NULL;

  if (wpath == NULL)
    return NULL;
  if (!GetVolumePathNameW (wpath, root, MAX_PATH + 1))
    goto out;
  if (GetDriveTypeW (root) == DRIVE_REMOTE || (root[0] == L'\\' && root[1] == L'\\'))
    {
      result = g_strdup ("remote");
      goto out;
    }
  if (GetVolumeInformationW (root, NULL, 0, NULL, NULL, NULL, fs_name, MAX_PATH + 1))
    {
      char *name = g_utf16_to_utf8 ((const gunichar2 *) fs_name, -1, NULL, NULL, NULL);
      if (name != NULL)
        {
          result = g_ascii_strdown (name, -1);
          g_free (name);
        }
    }

out:
  g_free (wpath);
  return result;
}
#endif
