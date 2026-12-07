# nogit-askpass: standalone helper for GIT_ASKPASS / SSH_ASKPASS and git credential.helper.
# Links only GLib/GIO and libsecret (never GTK).
askpass_exe = executable(
  'nogit-askpass',
  files('askpass_main.vala'),
  dependencies: [glib_dep, gobject_dep, gio_dep, libsecret_dep],
  vala_args: nogit_vala_args + ['--pkg', 'gio-unix-2.0'],
  install: true,
  install_dir: get_option('libexecdir'),
)
