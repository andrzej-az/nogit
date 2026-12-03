t_theme = executable(
  'test-theme-and-icons',
  ['test_theme_and_icons.vala'],
  link_with: nogit_ui_lib,
  include_directories: root_inc,
  dependencies: nogit_deps,
  vala_args: ['--target-glib=2.76'],
)
test('theme_and_icons', t_theme, suite: 'unit')

t_renderers = executable(
  'test-renderers',
  ['test_renderers.vala'],
  link_with: nogit_ui_lib,
  include_directories: root_inc,
  dependencies: nogit_deps,
  vala_args: ['--target-glib=2.76'],
)
test('renderers', t_renderers, suite: 'unit')

t_log_docking = executable(
  'test-log-docking',
  ['test_log_docking.vala'],
  link_with: nogit_ui_lib,
  include_directories: root_inc,
  dependencies: nogit_deps,
  vala_args: ['--target-glib=2.76'],
)
test('log_docking', t_log_docking, suite: 'unit')

t_main_windows_docking = executable(
  'test-main-windows-docking',
  ['test_main_windows_docking.vala'],
  link_with: nogit_ui_lib,
  include_directories: root_inc,
  dependencies: nogit_deps,
  vala_args: ['--target-glib=2.76'],
)
test('main_windows_docking', t_main_windows_docking, suite: 'integration', timeout: 60)

t_window_instantiation = executable(
  'test-window-instantiation',
  ['test_window_instantiation.vala'],
  link_with: nogit_ui_lib,
  include_directories: root_inc,
  dependencies: nogit_deps,
  vala_args: ['--target-glib=2.76'],
)
test('window_instantiation', t_window_instantiation, suite: 'integration', timeout: 90)
