schema_file = files('dev.nogit.NoGit.gschema.xml')

compiled_schemas = gnome.compile_schemas(
  depend_files: schema_file,
)

install_data(
  schema_file,
  install_dir: get_option('datadir') / 'glib-2.0' / 'schemas',
)
# Compile the installed schemas on `meson install` (otherwise GSettings cannot find the schema).
gnome.post_install(glib_compile_schemas: true)

glib_compile_schemas = find_program('glib-compile-schemas', required: true)
test(
  'gschema_validate',
  glib_compile_schemas,
  args: ['--strict', '--dry-run', meson.current_source_dir()],
  suite: 'ui',
)
