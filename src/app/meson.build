# NoGit.App: Application, Navigator, ScreenRegistry, CLI, developer gallery.
nogit_app_lib = static_library('nogit_app',
  files(
    'application.vala',
    'navigator.vala',
    'demo_services.vala',
    'perf_monitor.vala',
    'screen_registry.vala',
    'cli.vala',
  ) + (is_windows ? files('win32_console.c') : []),
  dependencies: [nogit_ui_dep, nogit_fixtures_dep],
  vala_args: nogit_vala_args,
)
nogit_app_dep = declare_dependency(
  link_with: nogit_app_lib,
  dependencies: [nogit_ui_dep],
  include_directories: include_directories('.'),
)

nogit_exe = executable('nogit',
  files('main.vala') + nogit_win_res,
  dependencies: [nogit_app_dep],
  vala_args: nogit_vala_args,
  install: true,
  # GUI subsystem on Windows: no console window opens with the app (ignored elsewhere).
  win_subsystem: 'windows',
)
