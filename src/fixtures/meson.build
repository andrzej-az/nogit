# NoGit.Fixtures: sample data for demo mode and tests (Stage 2 adds FakeGitBackend). No GTK.
nogit_fixtures_lib = static_library('nogit_fixtures',
  files('sample_data.vala'),
  dependencies: [nogit_core_dep],
  vala_args: nogit_vala_args,
)
nogit_fixtures_dep = declare_dependency(
  link_with: nogit_fixtures_lib,
  dependencies: [nogit_core_dep],
  include_directories: include_directories('.'),
)
