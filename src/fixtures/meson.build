# NoGit.Fixtures: sample data for demo mode and tests (FakeGitBackend + SampleRepository). No GTK.
nogit_fixtures_lib = static_library('nogit_fixtures',
  files(
    'sample_data.vala',
    'sample_repository.vala',
    'fake_git_backend.vala',
  ),
  dependencies: [nogit_git_dep],
  vala_args: nogit_vala_args,
)
nogit_fixtures_dep = declare_dependency(
  link_with: nogit_fixtures_lib,
  dependencies: [nogit_git_dep],
  include_directories: include_directories('.'),
)
