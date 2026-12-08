i18n.gettext(meson.project_name(),
  preset: 'glib',
  args: [
    '--from-code=UTF-8',
    '--add-comments=TRANSLATORS',
    '--keyword=_',
    '--keyword=N_',
    '--keyword=C_:1c,2',
    '--keyword=ngettext:1,2',
    '--flag=_:1:c-format',
    '--flag=N_:1:c-format',
    '--flag=ngettext:1:c-format',
    '--flag=ngettext:2:c-format',
  ],
)

msgfmt_prog = find_program('msgfmt', required: true)
python_prog = find_program('python3', required: true)
# Test-only pseudo-locale, generated from the template on every build so it can never go stale.
nogit_pseudo_po = custom_target('nogit_pseudo_po',
  input: 'nogit.pot',
  output: 'en@pseudo.po',
  command: [python_prog, meson.project_source_root() / 'build-aux' / 'pseudo_locale.py', '@INPUT@', '@OUTPUT@'],
  depend_files: files(meson.project_source_root() / 'build-aux' / 'pseudo_locale.py'),
  build_by_default: true,
  install: false,
)
nogit_pseudo_mo = custom_target('nogit_pseudo_mo',
  input: nogit_pseudo_po,
  output: 'nogit_en_pseudo.mo',
  command: [
    'sh', '-c',
    'mkdir -p "$1/en@pseudo/LC_MESSAGES" && "$2" -c -o "$1/en@pseudo/LC_MESSAGES/nogit.mo" "$3" && cp "$1/en@pseudo/LC_MESSAGES/nogit.mo" "$4"',
    'sh',
    meson.current_build_dir() / 'pseudo-locale',
    msgfmt_prog,
    '@INPUT@',
    '@OUTPUT@',
  ],
  build_by_default: true,
  install: false,
)
nogit_pseudo_locale_dir = meson.current_build_dir() / 'pseudo-locale'
