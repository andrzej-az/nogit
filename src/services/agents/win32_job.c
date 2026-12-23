/*
 * Windows-only helpers for AgentProcess (built only when host_machine is windows): a Job Object
 * stands in for the Unix process group, so stopping an agent also ends the processes it started.
 */
#include <glib.h>

#ifdef G_OS_WIN32
#include <windows.h>

/*
 * Puts process `pid` in a new Job Object and returns the job handle, or NULL on failure.
 * Processes it starts later join the job too. The job has no kill-on-close limit: like a Unix
 * process group, closing it leaves its processes running; only nogit_win32_job_terminate ends them.
 */
gpointer
nogit_win32_job_attach (gint pid)
{
  HANDLE job = CreateJobObjectW (NULL, NULL);
  if (job == NULL)
    return NULL;

  HANDLE proc = OpenProcess (PROCESS_SET_QUOTA | PROCESS_TERMINATE, FALSE, (DWORD) pid);
  if (proc == NULL)
    {
      CloseHandle (job);
      return NULL;
    }
  BOOL ok = AssignProcessToJobObject (job, proc);
  CloseHandle (proc);
  if (!ok)
    {
      CloseHandle (job);
      return NULL;
    }
  return job;
}

/* Ends every process in the job. */
gboolean
nogit_win32_job_terminate (gpointer job, guint exit_code)
{
  if (job == NULL)
    return FALSE;
  return TerminateJobObject ((HANDLE) job, exit_code) ? TRUE : FALSE;
}

void
nogit_win32_job_close (gpointer job)
{
  if (job != NULL)
    CloseHandle ((HANDLE) job);
}
#endif
