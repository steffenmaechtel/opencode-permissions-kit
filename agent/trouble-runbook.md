# Trouble runbook (agent sessions)

> Status: on-demand operational runbook — the agent-side twin of
> [docs/troubleshooting.md](../docs/troubleshooting.md). The sudo-based
> recipes there run from the developer's terminal — an agent session
> cannot use them; this page carries the agent-side shapes for those
> cases. Non-sudo entries there either work for you unchanged or label
> their own carve-out (developer-side, by-design). Load when a session
> hits docker/ddev/network failures.

Your session already runs as the `opencode` user — the owner of the
rootless container backend. Every `sudo` call is refused for you (no
sudoers rule names `opencode` as the invoking user — the refusal is
"opencode is not in the sudoers file"), including the sanctioned
`ddev-as-opencode` helper via sudo: the kit's grants name the developer
only. Never copy the sudo recipes from the user docs — run the commands
directly. Agent-side probes, live on a kit-managed host 2026-12-24: direct
docker / `systemctl --user` / ddev runs rc 0, every sudo probe rc 1
(evidence timeline: issue #975).

## docker: "all predefined address pools have been fully subnetted"

Your session environment carries `DOCKER_HOST` — the rootless socket — so
plain docker reaches the daemon. Reclaim abandoned networks directly:

```sh
docker network prune -f
```

The failure mode itself (ddev keeps one network per stopped project; the
default pools hold roughly 30): docs/troubleshooting.md, the
address-pools entry.

## Restart the rootless docker daemon

`XDG_RUNTIME_DIR` is set in your session; the daemon is your own systemd
user service:

```sh
systemctl --user restart docker.service
```

## ddev global flags (no-bind-mounts, router ports)

You are the user ddev runs as — plain ddev works:

```sh
ddev config global --no-bind-mounts
ddev config global --router-http-port 8080 --router-https-port 8443
```

## Belt: the ddev helper, directly

If your session environment is off (HOME, `XDG_RUNTIME_DIR`,
`DOCKER_HOST`), the kit's helper re-derives all three itself — HOME via
getent, `XDG_RUNTIME_DIR` from the uid, `DOCKER_HOST` per the
install.conf backend keys — and execs the real ddev. Run it directly —
no sudo; it refuses every caller except the opencode user:

```sh
/usr/local/lib/opencode-permissions-kit/bin/ddev-as-opencode <ddev args>
```
