# NoGit.App: Application, Navigator, ScreenRegistry, CLI, developer gallery.
nogit_app_lib = static_library('nogit_app',
  files(
    'application.vala',
    'navigator.vala',
    'demo_services.vala',
    'perf_monitor.vala',
    'screen_registry.vala',
    'launcher_view.vala',
    'cli.vala',
  ),
  dependencies: [nogit_ui_dep],
  vala_args: nogit_vala_args,
)
nogit_app_dep = declare_dependency(
  link_with: nogit_app_lib,
  dependencies: [nogit_ui_dep],
  include_directories: include_directories('.'),
)

nogit_exe = executable('nogit',
  files('main.vala'),
  dependencies: [nogit_app_dep],
  vala_args: nogit_vala_args,
  install: true,
)
