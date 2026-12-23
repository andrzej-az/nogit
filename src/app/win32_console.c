/* Windows-only helper for Cli.main_cli (built only when host_machine is windows). */
#include <glib.h>

#ifdef G_OS_WIN32
#include <windows.h>
#include <stdio.h>

/*
 * nogit.exe is a GUI-subsystem program, so it starts without a console and its stdout/stderr go
 * nowhere. When it was started from a console (cmd, PowerShell, Windows Terminal), attach to
 * that console so command-line output such as --list or --help shows there. Does nothing when
 * there is no parent console or the streams are already redirected (to a file or pipe).
 */
void
nogit_win32_attach_console (void)
{
  if (GetStdHandle (STD_OUTPUT_HANDLE) != NULL && GetFileType (GetStdHandle (STD_OUTPUT_HANDLE)) != FILE_TYPE_UNKNOWN)
    return; /* already redirected by the caller */
  if (!AttachConsole (ATTACH_PARENT_PROCESS))
    return;
  freopen ("CONOUT$", "w", stdout);
  freopen ("CONOUT$", "w", stderr);
}
#endif
