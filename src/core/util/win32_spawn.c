/*
 * Windows-only process start for NoGit.Core.ChildProcess (built only when host_machine is windows).
 *
 * NoGit is a GUI program with no console. GLib starts children through gspawn-win64-helper.exe,
 * itself a GUI program, which starts them with _wspawnv: a console program such as git.exe then
 * gets a console of its own, and a console window flashes up for every git command. This starts
 * the child with CreateProcessW and CREATE_NO_WINDOW instead: it gets a console with no window,
 * which the programs it starts (hooks, ssh, credential helpers, nogit-askpass) share.
 *
 * The pipes are passed as the child's Win32 standard handles (STARTF_USESTDHANDLES), and only
 * they are inherited (PROC_THREAD_ATTRIBUTE_HANDLE_LIST), so a process started at the same time
 * never keeps another one's pipe open.
 */
#include <glib.h>

#ifdef G_OS_WIN32
#include <windows.h>
#include <gio/gio.h>
#include <gio/gwin32inputstream.h>
#include <gio/gwin32outputstream.h>

static void
close_handle (HANDLE *h)
{
  if (*h != NULL && *h != INVALID_HANDLE_VALUE)
    CloseHandle (*h);
  *h = NULL;
}

/* An inheritable pipe whose end kept by NoGit (read end for an output of the child, write end
 * for its stdin) is made non-inheritable. */
static gboolean
make_pipe (HANDLE *child_end, HANDLE *our_end, gboolean child_reads)
{
  SECURITY_ATTRIBUTES sa = { sizeof sa, NULL, TRUE };
  HANDLE r = NULL, w = NULL;

  if (!CreatePipe (&r, &w, &sa, 0))
    return FALSE;
  *child_end = child_reads ? r : w;
  *our_end = child_reads ? w : r;
  SetHandleInformation (*our_end, HANDLE_FLAG_INHERIT, 0);
  return TRUE;
}

/* "KEY=VALUE" strings as a CREATE_UNICODE_ENVIRONMENT block, or NULL if one is not UTF-8. */
static wchar_t *
environment_block (char **envp, int envc)
{
  GArray *block = g_array_new (FALSE, FALSE, sizeof (wchar_t));
  const wchar_t nul = 0;

  for (int i = 0; i < envc; i++)
    {
      glong len = 0;
      gunichar2 *w = g_utf8_to_utf16 (envp[i], -1, NULL, &len, NULL);
      if (w == NULL)
        {
          g_array_free (block, TRUE);
          return NULL;
        }
      if (len > 0)
        {
          g_array_append_vals (block, w, len);
          g_array_append_val (block, nul);
        }
      g_free (w);
    }
  /* An empty block still needs its two terminating NULs. */
  if (block->len == 0)
    g_array_append_val (block, nul);
  g_array_append_val (block, nul);
  return (wchar_t *) g_array_free (block, FALSE);
}

static void
set_spawn_error (GError **error, DWORD code, const char *exe)
{
  gchar *msg = g_win32_error_message (code);
  GSpawnError kind;

  switch (code)
    {
    case ERROR_FILE_NOT_FOUND:
    case ERROR_PATH_NOT_FOUND:
      kind = G_SPAWN_ERROR_NOENT;
      break;
    case ERROR_ACCESS_DENIED:
      kind = G_SPAWN_ERROR_ACCES;
      break;
    case ERROR_DIRECTORY:
      kind = G_SPAWN_ERROR_CHDIR;
      break;
    case ERROR_BAD_EXE_FORMAT:
      kind = G_SPAWN_ERROR_NOEXEC;
      break;
    default:
      kind = G_SPAWN_ERROR_FAILED;
      break;
    }
  g_set_error (error, G_SPAWN_ERROR, kind, "Failed to execute “%s”: %s", exe, msg);
  g_free (msg);
}

/*
 * Starts `exe` (a full path) with the command line `cmdline`, the environment `envp` and the
 * working folder `cwd` (NULL: NoGit's). Each stream the child should get as a pipe comes back
 * as a stream; the others are the NUL device. Returns the process handle (close it with
 * nogit_win32_process_close) and sets `out_pid`, or returns NULL and sets `error`.
 */
gpointer
nogit_win32_spawn (const char *exe,
                   const char *cmdline,
                   char **envp,
                   int envc,
                   const char *cwd,
                   gboolean pipe_stdin,
                   gboolean pipe_stdout,
                   gboolean pipe_stderr,
                   guint *out_pid,
                   GOutputStream **out_stdin,
                   GInputStream **out_stdout,
                   GInputStream **out_stderr,
                   GError **error)
{
  SECURITY_ATTRIBUTES sa = { sizeof sa, NULL, TRUE };
  HANDLE child_in = NULL, child_out = NULL, child_err = NULL;
  HANDLE our_in = NULL, our_out = NULL, our_err = NULL;
  HANDLE nul = NULL;
  HANDLE inherit[3];
  int n_inherit = 0;
  wchar_t *wexe = NULL, *wcmd = NULL, *wcwd = NULL, *wenv = NULL;
  LPPROC_THREAD_ATTRIBUTE_LIST attrs = NULL;
  SIZE_T attrs_size = 0;
  STARTUPINFOEXW si;
  PROCESS_INFORMATION pi;
  gpointer process = NULL;
  DWORD code;

  *out_pid = 0;
  *out_stdin = NULL;
  *out_stdout = NULL;
  *out_stderr = NULL;

  wexe = g_utf8_to_utf16 (exe, -1, NULL, NULL, NULL);
  wcmd = g_utf8_to_utf16 (cmdline, -1, NULL, NULL, NULL);
  wcwd = cwd != NULL ? g_utf8_to_utf16 (cwd, -1, NULL, NULL, NULL) : NULL;
  wenv = environment_block (envp, envc);
  if (wexe == NULL || wcmd == NULL || (cwd != NULL && wcwd == NULL) || wenv == NULL)
    {
      g_set_error (error, G_SPAWN_ERROR, G_SPAWN_ERROR_FAILED,
                   "Failed to execute “%s”: invalid UTF-8 in its command line, folder or environment",
                   exe);
      goto out;
    }

  if ((pipe_stdin && !make_pipe (&child_in, &our_in, TRUE))
      || (pipe_stdout && !make_pipe (&child_out, &our_out, FALSE))
      || (pipe_stderr && !make_pipe (&child_err, &our_err, FALSE)))
    {
      set_spawn_error (error, GetLastError (), exe);
      goto out;
    }
  if (!pipe_stdin || !pipe_stdout || !pipe_stderr)
    {
      nul = CreateFileW (L"NUL", GENERIC_READ | GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE,
                         &sa, OPEN_EXISTING, 0, NULL);
      if (nul == INVALID_HANDLE_VALUE)
        {
          nul = NULL;
          set_spawn_error (error, GetLastError (), exe);
          goto out;
        }
      inherit[n_inherit++] = nul;
    }
  if (pipe_stdin)
    inherit[n_inherit++] = child_in;
  if (pipe_stdout)
    inherit[n_inherit++] = child_out;
  if (pipe_stderr)
    inherit[n_inherit++] = child_err;

  InitializeProcThreadAttributeList (NULL, 1, 0, &attrs_size);
  attrs = g_malloc (attrs_size);
  if (!InitializeProcThreadAttributeList (attrs, 1, 0, &attrs_size))
    {
      g_free (attrs);
      attrs = NULL;
      set_spawn_error (error, GetLastError (), exe);
      goto out;
    }
  if (!UpdateProcThreadAttribute (attrs, 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST,
                                  inherit, n_inherit * sizeof (HANDLE), NULL, NULL))
    {
      set_spawn_error (error, GetLastError (), exe);
      goto out;
    }

  ZeroMemory (&si, sizeof si);
  si.StartupInfo.cb = sizeof si;
  si.StartupInfo.dwFlags = STARTF_USESTDHANDLES;
  si.StartupInfo.hStdInput = pipe_stdin ? child_in : nul;
  si.StartupInfo.hStdOutput = pipe_stdout ? child_out : nul;
  si.StartupInfo.hStdError = pipe_stderr ? child_err : nul;
  si.lpAttributeList = attrs;
  ZeroMemory (&pi, sizeof pi);

  if (!CreateProcessW (wexe, wcmd, NULL, NULL, TRUE,
                       CREATE_NO_WINDOW | CREATE_UNICODE_ENVIRONMENT | EXTENDED_STARTUPINFO_PRESENT,
                       wenv, wcwd, &si.StartupInfo, &pi))
    {
      code = GetLastError ();
      set_spawn_error (error, code, exe);
      goto out;
    }
  CloseHandle (pi.hThread);
  process = pi.hProcess;
  *out_pid = pi.dwProcessId;

  if (pipe_stdin)
    {
      *out_stdin = g_win32_output_stream_new (our_in, TRUE);
      our_in = NULL;
    }
  if (pipe_stdout)
    {
      *out_stdout = g_win32_input_stream_new (our_out, TRUE);
      our_out = NULL;
    }
  if (pipe_stderr)
    {
      *out_stderr = g_win32_input_stream_new (our_err, TRUE);
      our_err = NULL;
    }

out:
  /* The child has its own copies of its ends now (or was never started). */
  close_handle (&child_in);
  close_handle (&child_out);
  close_handle (&child_err);
  close_handle (&nul);
  close_handle (&our_in);
  close_handle (&our_out);
  close_handle (&our_err);
  if (attrs != NULL)
    {
      DeleteProcThreadAttributeList (attrs);
      g_free (attrs);
    }
  g_free (wexe);
  g_free (wcmd);
  g_free (wcwd);
  g_free (wenv);
  return process;
}

typedef void (*NogitExitFunc) (gint exit_code, gpointer user_data);

typedef struct
{
  NogitExitFunc func;
  gpointer data;
  GDestroyNotify notify;
} ExitWatch;

static void
exit_watch_fire (GPid pid, gint exit_code, gpointer user_data)
{
  ExitWatch *w = user_data;
  (void) pid;
  w->func (exit_code, w->data);
}

static void
exit_watch_free (gpointer user_data)
{
  ExitWatch *w = user_data;
  if (w->notify != NULL)
    w->notify (w->data);
  g_free (w);
}

/* Calls `func` with the exit code once `process` has ended, from `context` (NULL: the default). */
guint
nogit_win32_watch_exit (gpointer process, GMainContext *context,
                        NogitExitFunc func, gpointer data, GDestroyNotify notify)
{
  ExitWatch *w = g_new0 (ExitWatch, 1);
  GSource *source = g_child_watch_source_new ((GPid) process);
  guint id;

  w->func = func;
  w->data = data;
  w->notify = notify;
  g_source_set_callback (source, (GSourceFunc) (void (*) (void)) exit_watch_fire, w, exit_watch_free);
  id = g_source_attach (source, context);
  g_source_unref (source);
  return id;
}

/* Waits for `process` to end and returns its exit code (blocking). */
gint
nogit_win32_process_wait (gpointer process)
{
  DWORD code = 1;
  WaitForSingleObject ((HANDLE) process, INFINITE);
  if (!GetExitCodeProcess ((HANDLE) process, &code))
    code = 1;
  return (gint) code;
}

gboolean
nogit_win32_process_terminate (gpointer process)
{
  return TerminateProcess ((HANDLE) process, 1) ? TRUE : FALSE;
}

void
nogit_win32_process_close (gpointer process)
{
  if (process != NULL)
    CloseHandle ((HANDLE) process);
}
#endif
