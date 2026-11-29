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
