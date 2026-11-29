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

Its database holds its own admin, and that admin's password is not the one used
locally. There is deliberately no HTTP route that resets a password without the
current one, so it is changed on the host that owns the data:

```bash
docker exec <its container> node server/set-password.js admin '<new password>'
```

`npm run set-password -- admin '<new password>'` does the same from a checkout with
`DATA_DIR` pointing at that database. Nothing in this repository can do it from
outside that host.
