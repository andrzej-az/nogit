# NoGit.Services: sessions, watcher, job queue, registry, settings. No GTK.
nogit_services_lib = static_library('nogit_services',
  files(
    'services.vala',
    'refresh_scope.vala',
    'repository_session.vala',
    'session_manager.vala',
    'settings/settings_service.vala',
    'jobs/job.vala',
    'jobs/job_queue.vala',
    'jobs/job_center.vala',
    'jobs/refresh_job.vala',
    'watch/ignore_filter.vala',
    'watch/directory_tree_monitor.vala',
    'watch/repository_watcher.vala',
    'registry/repository_entry.vala',
    'registry/repository_registry.vala',
    'registry/repository_discovery.vala',
    'cache/cached_git_backend.vala',
    'app_services.vala',
  ),
  dependencies: [nogit_git_dep],
  vala_args: nogit_vala_args,
)
nogit_services_dep = declare_dependency(
  link_with: nogit_services_lib,
  dependencies: [nogit_git_dep],
  include_directories: include_directories('.'),
)
