## Docker

This box has a private Docker daemon of its own: `docker`, `docker compose`
and `docker buildx` work, so you can build and run containerized apps. It is
not the user's Docker: nothing you start there touches their machine, and you
see only your own images and containers. They're kept across restarts.

- **Published ports are at `docker:<port>`, not localhost**: the daemon runs
  next to you, not inside your box. `docker run -p 8080:80 ...` is then
  `curl http://docker:8080`.
- **Bind mounts work only from the workspace.** The daemon sees /work/<name>
  at the same path and nothing else: `-v "$PWD":/app` works there, but a path
  in /tmp or your home folder mounts an empty folder.
- **Containers reach the outside only through the proxy, for the same listed
  hosts.** `docker build` and `docker run` pass them the proxy settings
  (from ~/.docker/config.json), so package managers in a Dockerfile work.
  Images come from Docker Hub; other registries and package hosts, such as
  Alpine's or Debian's mirrors, are refused unless the user allows them.
  Containers can't resolve outside names themselves, only through the proxy.
- **Between containers, plain HTTP by service name may go to the proxy** and
  be refused. Set `NO_PROXY` to those names in the containers that call them.
- Testcontainers works: `DOCKER_HOST` and `TESTCONTAINERS_HOST_OVERRIDE` are
  set.
