# nogit-askpass: standalone helper for GIT_ASKPASS / SSH_ASKPASS and git credential.helper.
# Links only GLib/GIO and libsecret (never GTK).
# gio-unix-2.0 is for UnixSocketAddress, which GIO also builds on Windows (AF_UNIX, Windows 10+);
# UnixInputStream is used only in `#if !WINDOWS` code.
# On Windows the helper sits next to nogit.exe in bindir, where InstallPaths looks for it; it stays a
# console program, since git reads its answer from stdout.
askpass_exe = executable(
  'nogit-askpass',
  files('askpass_main.vala'),
  dependencies: [glib_dep, gobject_dep, gio_dep, libsecret_dep],
  vala_args: nogit_vala_args + ['--pkg', 'gio-unix-2.0'],
  install: true,
  install_dir: is_windows ? get_option('bindir') : get_option('libexecdir'),
)
