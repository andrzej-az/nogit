project('nogit', 'vala', 'c',
  version: '0.1.0',
  meson_version: '>= 0.62',
  default_options: ['warning_level=1']
)

gnome = import('gnome')
cc = meson.get_compiler('c')

gtk4_dep = dependency('gtk4', version: '>= 4.12')
gio_dep = dependency('gio-2.0')
glib_dep = dependency('glib-2.0')
gobject_dep = dependency('gobject-2.0')
cairo_dep = dependency('cairo')
pangocairo_dep = dependency('pangocairo')
json_glib_dep = dependency('json-glib-1.0')
gee_dep = dependency('gee-0.8')
m_dep = cc.find_library('m', required: false)

nogit_deps = [
  gtk4_dep,
  gio_dep,
  glib_dep,
  gobject_dep,
  cairo_dep,
  pangocairo_dep,
  json_glib_dep,
  gee_dep,
  m_dep,
]

nogit_resources = gnome.compile_resources(
  'nogit-resources',
  'resources/nogit.gresource.xml',
  source_dir: meson.project_source_root(),
)

nogit_ui_lib = static_library(
  'nogit_ui',
  sources: [
    'src/theme.vala',
    'src/sample_data.vala',
    'src/renderers.vala',
    'src/docking.vala',
    'src/widgets.vala',
    'src/window_loader.vala',
    nogit_resources,
  ],
  dependencies: nogit_deps,
  vala_args: ['--target-glib=2.76'],
)

executable(
  'nogit',
  ['src/main.vala'],
  link_with: nogit_ui_lib,
  dependencies: nogit_deps,
  vala_args: ['--target-glib=2.76'],
  install: true,
)

xmllint = find_program('xmllint', required: true)
gtk4_builder_tool = find_program('gtk4-builder-tool', required: true)

ui_files = [
  'ui/dialogs_workflow.ui',
  'ui/launcher_window.ui',
  'ui/main_log_window.ui',
  'ui/main_standard_window.ui',
  'ui/main_working_tree_window.ui',
  'ui/prefs_window.ui',
  'ui/repo_selection_view.ui',
  'ui/tool_agent_window.ui',
  'ui/tool_blame_window.ui',
  'ui/tool_compare_editor.ui',
  'ui/tool_conflict_solver.ui',
  'ui/tool_index_editor.ui',
  'ui/tool_investigate.ui',
  'ui/tool_scoped_git_log.ui',
  'ui/welcome_wizard.ui',
]

foreach ui_rel : ui_files
  ui_abs = meson.project_source_root() / ui_rel
  slug = ui_rel.underscorify()
  test('xmllint_' + slug, xmllint, args: ['--noout', ui_abs], suite: 'ui')
  test('gtk4_builder_' + slug, gtk4_builder_tool, args: ['validate', ui_abs], suite: 'ui')
endforeach

root_inc = include_directories('.')

subdir('tests')
