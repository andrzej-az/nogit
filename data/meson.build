schema_file = files('dev.nogit.NoGit.gschema.xml')

compiled_schemas = gnome.compile_schemas(
  depend_files: schema_file,
)

install_data(
  schema_file,
  install_dir: get_option('datadir') / 'glib-2.0' / 'schemas',
)

desktop_file = i18n.merge_file(
  input: 'dev.nogit.NoGit.desktop.in',
  output: 'dev.nogit.NoGit.desktop',
  type: 'desktop',
  po_dir: meson.project_source_root() / 'po',
  install: true,
  install_dir: get_option('datadir') / 'applications',
)

metainfo_file = i18n.merge_file(
  input: 'dev.nogit.NoGit.metainfo.xml.in',
  output: 'dev.nogit.NoGit.metainfo.xml',
  po_dir: meson.project_source_root() / 'po',
  install: true,
  install_dir: get_option('datadir') / 'metainfo',
)

install_data(
  meson.project_source_root() / 'icons/hicolor/scalable/apps/dev.nogit.NoGit.svg',
  install_dir: get_option('datadir') / 'icons' / 'hicolor' / 'scalable' / 'apps',
)
install_data(
  meson.project_source_root() / 'icons/hicolor/symbolic/apps/dev.nogit.NoGit-symbolic.svg',
  install_dir: get_option('datadir') / 'icons' / 'hicolor' / 'symbolic' / 'apps',
)

# Update caches/schemas on `meson install`.
gnome.post_install(
  glib_compile_schemas: true,
  gtk_update_icon_cache: true,
  update_desktop_database: true,
)

glib_compile_schemas = find_program('glib-compile-schemas', required: true)
test(
  'gschema_validate',
  glib_compile_schemas,
  args: ['--strict', '--dry-run', meson.current_source_dir()],
  suite: 'ui',
)

desktop_validate = find_program('desktop-file-validate', required: false)
if desktop_validate.found()
  test(
    'desktop_validate',
    desktop_validate,
    args: [desktop_file],
    suite: 'ui',
  )
endif

appstreamcli = find_program('appstreamcli', required: false)
if appstreamcli.found()
  test(
    'metainfo_validate',
    appstreamcli,
    args: ['validate', '--no-net', '--explain', metainfo_file],
    suite: 'ui',
  )
endif
