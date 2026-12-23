/* Windows-only helper for PathUtil.canonical_path (built only when host_machine is windows). */
#include <glib.h>

#ifdef G_OS_WIN32
#include <windows.h>

/*
 * The on-disk path of an existing file or folder: symlinks and junctions resolved, 8.3 short
 * names expanded, each component in its stored case, with any \\?\ or \\?\UNC\ prefix removed.
 * Returns NULL when `utf8_path` does not exist or cannot be opened. Free with g_free.
 */
char *
nogit_win32_final_path (const char *utf8_path)
{
  wchar_t *wpath = g_utf8_to_utf16 (utf8_path, -1, NULL, NULL, NULL);
  if (wpath == NULL)
    return NULL;

  /* No access rights are needed to query the name; BACKUP_SEMANTICS allows folders. */
  HANDLE h = CreateFileW (wpath, 0,
                          FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                          NULL, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, NULL);
  g_free (wpath);
  if (h == INVALID_HANDLE_VALUE)
    return NULL;

  DWORD flags = FILE_NAME_NORMALIZED | VOLUME_NAME_DOS;
  DWORD needed = GetFinalPathNameByHandleW (h, NULL, 0, flags);
  if (needed == 0)
    {
      CloseHandle (h);
      return NULL;
    }
  wchar_t *buf = g_new (wchar_t, needed + 1);
  DWORD got = GetFinalPathNameByHandleW (h, buf, needed + 1, flags);
  CloseHandle (h);
  if (got == 0 || got > needed)
    {
      g_free (buf);
      return NULL;
    }

  char *utf8 = g_utf16_to_utf8 ((const gunichar2 *) buf, (glong) got, NULL, NULL, NULL);
  g_free (buf);
  if (utf8 == NULL)
    return NULL;

  char *result;
  if (g_str_has_prefix (utf8, "\\\\?\\UNC\\"))
    result = g_strconcat ("\\\\", utf8 + 8, NULL);
  else if (g_str_has_prefix (utf8, "\\\\?\\"))
    result = g_strdup (utf8 + 4);
  else
    return utf8;
  g_free (utf8);
  return result;
}
#endif
