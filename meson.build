project('nogit', 'vala', 'c',
  version: '0.9.8',
  meson_version: '>= 0.62',
  default_options: ['warning_level=1']
)

gnome = import('gnome')
i18n = import('i18n')
cc = meson.get_compiler('c')
add_project_arguments('-DGETTEXT_PACKAGE="nogit"', language: 'c')

# Windows (MSYS2 UCRT64/MINGW64) builds compile platform branches with `#if WINDOWS` in Vala.
is_windows = host_machine.system() == 'windows'
if is_windows
  add_project_arguments('--define=WINDOWS', language: 'vala')
endif
# posix.vapi has no MinGW counterpart: only Unix builds use it (code using it sits in `#if !WINDOWS`).
posix_vala_args = is_windows ? [] : ['--pkg', 'posix']

gtk4_dep = dependency('gtk4', version: '>= 4.12')
gio_dep = dependency('gio-2.0')
glib_dep = dependency('glib-2.0')
gobject_dep = dependency('gobject-2.0')
cairo_dep = dependency('cairo')
pangocairo_dep = dependency('pangocairo')
json_glib_dep = dependency('json-glib-1.0')
gee_dep = dependency('gee-0.8')
m_dep = cc.find_library('m', required: false)

# Layers below the UI (core, git, services, fixtures, viewmodels) must not use GTK.
nogit_base_deps = [glib_dep, gobject_dep, gio_dep, gee_dep, json_glib_dep]
nogit_gtk_deps = [gtk4_dep, cairo_dep, pangocairo_dep, m_dep]
nogit_vala_args = ['--target-glib=2.76']

# Runtime dependencies: git CLI and libsecret.
# libsecret needs a Secret Service (D-Bus), which Windows lacks: there it is optional and, when
# absent, NoGit stores no credentials itself and leaves them to Git Credential Manager.
libsecret_dep = dependency('libsecret-1', version: '>= 0.20', required: not is_windows)
if libsecret_dep.found()
  add_project_arguments('--define=HAVE_LIBSECRET', language: 'vala')
endif

# Runtime: the git backend drives the git CLI (porcelain v2, NUL-separated formats).
git_prog = find_program('git', version: '>= 2.38')

if get_option('fatal_vala_warnings')
  add_project_arguments('--fatal-warnings', language: 'vala')
endif

nogit_resources = gnome.compile_resources(
  'nogit-resources',
  'resources/nogit.gresource.xml',
  source_dir: meson.project_source_root(),
)

subdir('data')
nogit_schema_dir = meson.project_build_root() / 'data'

# Layer libraries, each linking only the layers below it (see docs/architecture.md):
#   core <- git <- services <- viewmodels <- ui <- app;  fixtures <- app, tests
subdir('src/core')
subdir('src/git')
subdir('src/askpass')
subdir('src/services')
subdir('src/fixtures')
subdir('src/viewmodels')
subdir('src/ui')
subdir('src/app')
subdir('po')

# Test suites and UI file validation. Packages configure with -Dtests=false: they install
# none of it, and the ~80 test programs dominate the build (with LTO, by far).
if get_option('tests')
  xmllint = find_program('xmllint', required: true)
  gtk4_builder_tool = find_program('gtk4-builder-tool', required: true)

  ui_files = [
    'ui/dialogs_new_worktree.ui',
    'ui/dialogs_remove_worktree.ui',
    'ui/dialogs_workflow.ui',
    'ui/main_chrome_classic.ui',
    'ui/main_chrome_standard.ui',
    'ui/main_menu.ui',
    'ui/menus/toolbar_menus.ui',
    'ui/prefs_window.ui',
    'ui/panels/agent_composer.ui',
    'ui/panels/agent_conversation.ui',
    'ui/panels/agent_sessions.ui',
    'ui/panels/worktrees.ui',
    'ui/panels/branches.ui',
    'ui/panels/changes.ui',
    'ui/panels/comments.ui',
    'ui/panels/commit_box.ui',
    'ui/panels/commit_details.ui',
    'ui/panels/commit_files.ui',
    'ui/panels/directories.ui',
    'ui/panels/graph.ui',
    'ui/panels/history_sidebar.ui',
    'ui/panels/journal.ui',
    'ui/panels/repositories.ui',
    'ui/panels/working_files.ui',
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

  subdir('tests')
endif

makepkg_prog = find_program('makepkg', required: false)
if makepkg_prog.found()
  manjaro_pkgbuild = configure_file(
    input: 'build-aux/manjaro/PKGBUILD.in',
    output: 'PKGBUILD',
    configuration: {
      'VERSION': meson.project_version(),
      'SRC_ROOT': meson.project_source_root(),
    },
  )
  run_target(
    'manjaro-pkg',
    command: [
      find_program('build-aux/manjaro/build_pkg.sh'),
      meson.project_build_root(),
      manjaro_pkgbuild,
    ],
  )
endif
