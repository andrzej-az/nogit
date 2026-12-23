/* Windows-only helpers for NoGit.Core.PlatformSecurity (built only when host_machine is windows). */
#include <glib.h>

#ifdef G_OS_WIN32
#include <windows.h>
#include <aclapi.h>
#include <bcrypt.h>

/* Fills `buf` from the system CSPRNG. */
gboolean
nogit_win32_random_bytes (guint8 *buf, gsize len)
{
  return BCRYPT_SUCCESS (BCryptGenRandom (NULL, buf, (ULONG) len, BCRYPT_USE_SYSTEM_PREFERRED_RNG))
    ? TRUE : FALSE;
}

/* One information class of the current process token (TokenUser, TokenOwner), or NULL.
 * Free with g_free. */
static gpointer
current_token_info (TOKEN_INFORMATION_CLASS cls)
{
  HANDLE token = NULL;
  DWORD len = 0;
  gpointer info = NULL;

  if (!OpenProcessToken (GetCurrentProcess (), TOKEN_QUERY, &token))
    return NULL;
  GetTokenInformation (token, cls, NULL, 0, &len);
  if (len > 0)
    {
      info = g_malloc (len);
      if (!GetTokenInformation (token, cls, info, len, &len))
        {
          g_free (info);
          info = NULL;
        }
    }
  CloseHandle (token);
  return info;
}

/*
 * Makes `utf8_path` a folder only the current user can open: creates it with a protected DACL
 * granting the user full control (inherited by what is created inside), or, when it already
 * exists, checks that it is a real folder owned by the user (or by Administrators, as after an
 * elevated run) and puts that DACL back on it.
 * The parent folder must exist. On failure returns FALSE and sets `error_message` (g_free it).
 */
gboolean
nogit_win32_secure_dir (const char *utf8_path, char **error_message)
{
  gboolean ok = FALSE;
  wchar_t *wpath = NULL;
  TOKEN_USER *tu = NULL;
  TOKEN_OWNER *tdo = NULL;
  PACL acl = NULL;
  PSECURITY_DESCRIPTOR owner_sd = NULL;
  PSID owner = NULL;
  EXPLICIT_ACCESSW ea;
  SECURITY_DESCRIPTOR sd;
  SECURITY_ATTRIBUTES sa;
  DWORD err;
  DWORD attrs;

  *error_message = NULL;
  wpath = g_utf8_to_utf16 (utf8_path, -1, NULL, NULL, NULL);
  tu = current_token_info (TokenUser);
  tdo = current_token_info (TokenOwner);
  if (wpath == NULL || tu == NULL)
    {
      *error_message = g_strdup ("cannot identify the current user");
      goto out;
    }

  ZeroMemory (&ea, sizeof ea);
  ea.grfAccessPermissions = GENERIC_ALL;
  ea.grfAccessMode = SET_ACCESS;
  ea.grfInheritance = SUB_CONTAINERS_AND_OBJECTS_INHERIT;
  ea.Trustee.TrusteeForm = TRUSTEE_IS_SID;
  ea.Trustee.TrusteeType = TRUSTEE_IS_USER;
  ea.Trustee.ptstrName = (LPWSTR) tu->User.Sid;
  err = SetEntriesInAclW (1, &ea, NULL, &acl);
  if (err != ERROR_SUCCESS)
    {
      *error_message = g_win32_error_message ((gint) err);
      goto out;
    }

  InitializeSecurityDescriptor (&sd, SECURITY_DESCRIPTOR_REVISION);
  SetSecurityDescriptorDacl (&sd, TRUE, acl, FALSE);
  SetSecurityDescriptorControl (&sd, SE_DACL_PROTECTED, SE_DACL_PROTECTED);
  sa.nLength = sizeof sa;
  sa.lpSecurityDescriptor = &sd;
  sa.bInheritHandle = FALSE;

  if (CreateDirectoryW (wpath, &sa))
    {
      ok = TRUE;
      goto out;
    }
  err = GetLastError ();
  if (err != ERROR_ALREADY_EXISTS)
    {
      *error_message = g_win32_error_message ((gint) err);
      goto out;
    }

  /* It exists: a real folder (no junction or symlink) owned by this user, or nothing. */
  attrs = GetFileAttributesW (wpath);
  if (attrs == INVALID_FILE_ATTRIBUTES || !(attrs & FILE_ATTRIBUTE_DIRECTORY)
      || (attrs & FILE_ATTRIBUTE_REPARSE_POINT))
    {
      *error_message = g_strdup ("not a plain directory");
      goto out;
    }
  err = GetNamedSecurityInfoW (wpath, SE_FILE_OBJECT, OWNER_SECURITY_INFORMATION,
                               &owner, NULL, NULL, NULL, &owner_sd);
  /* An elevated run creates objects owned by its default owner, usually Administrators, not by
   * the user; such a folder counts as ours too (only an administrator can make one). */
  if (err != ERROR_SUCCESS || owner == NULL
      || !(EqualSid (owner, tu->User.Sid)
           || (tdo != NULL && EqualSid (owner, tdo->Owner))
           || IsWellKnownSid (owner, WinBuiltinAdministratorsSid)))
    {
      *error_message = g_strdup ("owned by another user");
      goto out;
    }
  /* Put the owner-only DACL back, in case something loosened it. */
  err = SetNamedSecurityInfoW (wpath, SE_FILE_OBJECT,
                               DACL_SECURITY_INFORMATION | PROTECTED_DACL_SECURITY_INFORMATION,
                               NULL, NULL, acl, NULL);
  if (err != ERROR_SUCCESS)
    {
      *error_message = g_win32_error_message ((gint) err);
      goto out;
    }
  ok = TRUE;

out:
  if (owner_sd != NULL)
    LocalFree (owner_sd);
  if (acl != NULL)
    LocalFree (acl);
  g_free (tdo);
  g_free (tu);
  g_free (wpath);
  return ok;
}
#endif
