# innotel hosts the console does not own

Two hosts in front of this project that this repository does not deploy. Notes here
are the config a human pastes on the machine that terminates TLS — they are not
applied by anything in this repo.

## terminal.innotel.us — Termix, behind Authentik forward auth

| Thing | Value |
| --- | --- |
| Front | openresty (`Server: openresty`) |
| Login proxy | Authentik outpost at `auth.innotel.us/outpost.goauthentik.io/` |
| Behaviour today | **every** path 302s to `…/start?rd=…`, including `/favicon.ico` |
| Consequence | plugin bundles and static assets arrive as HTML login pages, so plugins cannot load their files |

`authentik-termix-exempt.conf` (this directory) exempts the paths Termix serves
publicly — `/plugin-assets/`, `/assets/`, `/fonts/`, `/icons/`, `/sw.js`,
`/manifest.json`, `/favicon.ico` and root-level files by extension — and leaves
`/plugin-api/`, `/plugin-ws/` and `/plugins` behind the login proxy, because those
carry sessions and terminal input.

Install it above the `location /` that carries `auth_request`, then reload:

```bash
openresty -t && openresty -s reload
```

Verify from anywhere — the first group must stop redirecting, the last two must
still redirect:

```bash
for p in /plugin-assets/ /assets/ /sw.js /manifest.json /favicon.ico / /plugin-api/; do
  printf '%-18s ' "$p"
  curl -s -o /dev/null -w '%{http_code} %{redirect_url}\n' "https://terminal.innotel.us$p"
done
```

A 200 or 404 on the static paths is success: 404 means the proxy reached Termix and
Termix had no such file, which is not a login redirect. A 302 back to
`auth.innotel.us` means the location block did not take effect — check that it is
above `location /` and that `auth_request off;` is present.

Then reload the Termix page with the cache disabled (or bump the plugin's `?v=`),
since a failed asset is likely cached by the service worker.

## pbx.innotel.site — Asterisk Console, no login proxy

Reachable, healthy, and **not** this machine's instance:

```bash
curl -s https://pbx.innotel.site/api/health
# {"ok":true,"version":"1.0.0","needsSetup":false}
```

Forward auth was removed on 2026-11-29. The vhost
(`proxy_host/410.conf` on the Cerulean edge, the `proxy` incus container) had an
Authentik `auth_request` block added the same day, so every path — including
`/api/health` — 302'd to `auth.innotel.us`. That block is gone: the console's own
sign-in is the only gate, and `/api/*` is unchanged behind its session auth
(`/api/health` stays public for the edge health probe). The block lived in two
places and both were changed: the generated vhost (kept as
`proxy_host/410.conf.bak-ungate-20261129T062202Z`) and the Cerulean/NPM database
row `proxy_host.id = 410`, whose `advanced_config` was that same block (kept as
`/root/pbx-410-advanced-config.bak-*.txt`). The database matters most — a UI save
or a `cerulean-npm` restart regenerates the vhost from `advanced_config`, so
editing only the file would have put the gate back. Re-gating is restoring that
field (and the file) and reloading.

Verify from anywhere — page and health answer 200, a protected API answers 401:

```bash
curl -s -o /dev/null -w '%{http_code}\n' https://pbx.innotel.site/
curl -s https://pbx.innotel.site/api/health
curl -s -o /dev/null -w '%{http_code}\n' https://pbx.innotel.site/api/adapters
```

Nothing on the edge puts the block back on its own: `npm-auth-headers.sh` only
rewrites hosts listed in `/etc/npm-auth-headers.list` (165), and
`login-proxy-probe.sh` watches `pbx.telno.services`, not this host. Forcing
`npm-hsts-emit.service` left the vhost unchanged. Port 8097 stays restricted on
i2 by `pbx-8097-restrict.service`.

The Authentik side was tidied the same day: provider 73 "Innotel PBX Console NPM
Forward Auth", its application `innotel-pbx-console`, the "PBX Console Outpost"
outpost instance and the `authentik-pbx-outpost` container on the edge are all
gone. Their descriptions were exported first to
`/root/pbx-authentik-tidy-20261129T065003Z.json` on i2; putting them back means
re-creating the same fields (or a blueprint), not replaying that file. The
outpost token carried by such a container cannot delete anything — it is a
service account with no rights — so the deletion was done with
`ak shell` in `auth-authentik-server-1` on i2.

Its database holds its own admin, and that admin's password is not the one used
locally. There is deliberately no HTTP route that resets a password without the
current one, so it is changed on the host that owns the data:

```bash
docker exec <its container> node server/set-password.js admin '<new password>'
```

`npm run set-password -- admin '<new password>'` does the same from a checkout with
`DATA_DIR` pointing at that database. Nothing in this repository can do it from
outside that host.

## Where the edge and the Coolify panel actually are

Neither answers on the address it looks like it owns — both are incus containers,
so there is no SSH user to ask for:

| Thing | Really is | Reach it with |
| --- | --- | --- |
| Cerulean edge, `192.168.1.71` | incus container **`proxy`** on i4 (`192.168.1.54`) | `incus exec proxy -- …` from i4 |
| Coolify panel, `http://192.168.1.85:8000` | incus container **`coolify`** on i5 (`192.168.1.55`) | `incus exec coolify -- …`, or the panel with the `admin@innotel.us` account |

Both run Docker inside, so `docker exec`/`docker cp` reach `cerulean-npm`,
`cerulean-vault` and `coolify`, `coolify-db` from their host. The panel holds this
console as application **38**, `asterisk-console`, uuid
`jbtpvwsy7yiq4cawc4aoqf7n`, fqdn `https://pbx.innotel.site`, repo
`innotelinc/asterisk-console`, and its page renders with a Deploy button — so a
console deploy is now the panel's normal path (or an API token minted under
Keys & Tokens) instead of editing the generated `docker-compose.yaml` by hand.

## Deploying the console through the panel (2026-11-29)

The first panel-driven deploy of application 38, from its **Redeploy** button —
no token, no hand edit to the generated compose:

```
deployment   manual, commit 666fa38, server i2-local, 01m 38s
image        jbtpvwsy7yiq4cawc4aoqf7n:666fa381e54c919c04c74a80936b2216843571c2
container    jbtpvwsy7yiq4cawc4aoqf7n-20261129T070258   Up (healthy)
public       /  200          /api/health  200  {"ok":true,"version":"1.0.0","needsSetup":false}
```

The old container is removed rather than kept: the log says `Application has
ports mapped to the host system, rolling update is not supported`, so there is no
old image left running to fall back to. The panel deploys what is pushed to
`innotelinc/asterisk-console:main`. At the time of that deploy the recent commits
were still local, so it built `666fa38`; once they were pushed, the following two
deploys picked up `08a2322` and `71067f7` without being asked.

Two things this path did differently from the hand-edited compose, both harmless
on this install:

| Panel behaviour | Effect | Why it does not matter here |
| --- | --- | --- |
| the app then carried `customDockerRunOptions`, which Coolify refused (`not supported and were not applied: -v, --group-add`), so that container mounted only the `pbx-data` volume | no `/var/run/docker.sock`, no moh bind mount at `/var/lib/asterisk/moh` | Docker is reached with `PBX_DOCKER_HOST=tcp://docker-socket-proxy:2375` over the shared `coolify` network (the proxy answers Docker 29.10.1), and `MOH_PUBLISH_DIR=/data/media/moh` is inside the mounted volume — verified in the new container |
| the app's **post-deployment command** `apk add --no-cache python3` ran as uid 1000 and ended `ERROR: Unable to open log: Permission denied` | that deploy's last log lines were red | the image already ships `/usr/bin/python3`; the command was a no-op and is now cleared (see below) |

If the moh bind mount is ever wanted back for a different install (one that keeps
`MOH_PUBLISH_DIR` on the stock path), it belongs in the app's **Persistent
Storage** as a bind mount, not in `customDockerRunOptions`. The docker socket
cannot be restored this way: `/var/run/docker.sock` is `root:docker 0660` and
Coolify cannot add the group (`--group-add` is one of the refused options).

### Both of those settings are gone (2026-11-29)

The table above describes the panel as it behaved on this deploy. The app's
General page no longer carries either setting:

| Field | Was | Now |
| --- | --- | --- |
| post-deployment command | `apk add --no-cache python3` — failed as uid 1000 on every deploy | empty |
| `customDockerRunOptions` | the moh bind mount plus `-v /var/run/docker.sock:… --group-add …` | empty |

The redeploy after the first of those — deployment `2g9htbt7o2av69btouati7zx`,
deploying commit `08a2322` (this repository's `main`) — took **21s** and finished
clean. Its visible log runs to the end without a post-deployment step:

```
Starting deployment of innotelinc/asterisk-console:main to i2-local.
Importing innotelinc/asterisk-console:main (commit sha 08a2322a9afdfbdc…)
Image not found (…:08a2322a…). Building new image.
Building docker image completed.
Application has ports mapped to the host system, rolling update is not supported.
Removing old containers.
New container started.
Gracefully shutting down build container: 2g9htbt7o2av69btouati7zx
```

The deployment row reads `finished`, and its stored log contains **no**
`post-deployment` entry at all — the step that used to turn the end of a deploy
red is gone, not merely quiet. What the site answered afterwards:

```
container  jbtpvwsy7yiq4cawc4aoqf7n-20261129T073313   Up (healthy)
image      jbtpvwsy7yiq4cawc4aoqf7n:08a2322a9afdfbdc4233337e41df5c956db6b73e
/            200
/api/health  200  {"ok":true,"version":"1.0.0","needsSetup":false}
/api/adapters 401
```

Emptying `customDockerRunOptions` leaves the `not supported and were not applied:
-v, --group-add` warning nothing to report: it came only from that field, and the
deploy after that edit — `gq9fe2mryan2uadlnx5bhz7u`, commit `71067f7`, 21s —
carried no such line. Its log goes from `Building new image.` straight to the
`-----` separator, a search of the stored log for `group-add` finds nothing, and
the single hit for `custom Docker options` is this commit message in the hidden
git line rather than a warning.

### What is running now

```
container  jbtpvwsy7yiq4cawc4aoqf7n-20261129T160358   Up (healthy)
image      jbtpvwsy7yiq4cawc4aoqf7n:c04aa979fced40f6e1c63eb4c094a18477bde159
mounts     …-pbx-data/_data -> /data        (the only mount)
/            200      /api/health 200      /api/adapters 401
/api/setup/engine 401
asset      assets/index-B-ALESOI.js   322604 B   application/javascript
```

That is the fourth panel deploy (`da5m5csqyb4jsj7ege3m5d8h`, 01m 14s,
finished) and the first whose image is `main` instead of behind it: it replaces
`…T073804` / `71067f7` with `c04aa97`, which carries the wizard's engine work
(`3be8bbe`, `c04aa97`). The served bundle moved from `index-D2iNcVWt.js` to
`index-B-ALESOI.js`, and searching that file finds the review row — `"Engine"`
next to the `Existing PBX at ${c.ami_host}:${c.ami_port} as ${c.ami_user}`
fallback — along with the install step's `onChoice` wiring. The container's
`/app/server` carries the new `setup.js`.

`/api/setup/engine` answering 401 is the admin gate, not a broken route, and it
is also the limit of this check: the rendered step was not walked, because that
needs an admin sign-in the deploy check did not have. Everything after
`c04aa97` is documentation — this file, the telno patch list — so the instance
trails `main` by design rather than by a failed deploy.

Coolify's deployment page keeps its log only while the deploy is live — a
finished one shows no log in the DOM. The whole log, debug lines included, is in
`application_deployment_queues` in `coolify-db` on i5:

```bash
incus exec coolify -- docker exec coolify-db psql -U coolify -d coolify -tA \
  -c "select status, created_at, finished_at from application_deployment_queues order by id desc limit 3;"
```
