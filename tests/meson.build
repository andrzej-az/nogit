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

# Visual regression against committed PNGs in tests/baseline/.
# Refresh the baselines after an intended UI change with:
#   meson compile -C build update-baseline
t_visual_baseline = executable(
  'test-visual-baseline',
  ['test_visual_baseline.vala'],
  link_with: nogit_ui_lib,
  include_directories: root_inc,
  dependencies: nogit_deps,
  vala_args: ['--target-glib=2.76'],
)
visual_env = {
  'NOGIT_BASELINE_DIR': meson.current_source_dir() / 'baseline',
  'NOGIT_VISUAL_OUT': meson.current_build_dir() / 'visual-out',
}
test('visual_baseline', t_visual_baseline, suite: 'visual', timeout: 180, env: visual_env)

update_env = visual_env
update_env += {'NOGIT_UPDATE_BASELINE': '1'}
run_target('update-baseline', command: [t_visual_baseline], env: update_env)
