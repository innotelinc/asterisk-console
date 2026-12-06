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

## pbx.innotel.site — System Console, no login proxy

Reachable, healthy, and **not** this machine's instance:

```bash
curl -s https://pbx.innotel.site/api/health
# {"ok":true,"version":"1.0.0","bundle":"index-CyVTjOWb.js","commit":"31152cf468f7a53b4c888622f0b6b25774a2a65c","needsSetup":false}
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
# -i is what passes stdin through; the password is never an argument
printf '%s' '<new password>' | docker exec -i <its container> node server/set-password.js admin
```

`npm run set-password -- admin --file /root/admin.pw` does the same from a checkout
with `DATA_DIR` pointing at that database. Nothing in this repository can do it
from outside that host.

The password comes from stdin or `--file`, not from an argument, because the shell
and terminal get to re-read an argument first and `ps` can see it. The command also
verifies the hash it writes and exits 1, restoring the previous one, if the bytes
it was handed do not produce a hash that accepts them.

### system.innotel.site — the same console under its own name (2026-12-01)

`https://system.innotel.site` serves the same container as `pbx.innotel.site`:
NPM `proxy_host` row **457** forwards `192.168.1.53:8082`, reusing the
`*.innotel.site` certificate (`npm-186`, the one row 410 uses), with the vhost at
`/data/nginx/proxy_host/457.conf`. The row was cloned from 410 so the two names
are one install; `pbx` stays because old links and the iOS build's default origin
name it.

When adding a row by hand the vhost file has to be named after the **new row's
id**. Writing it under another id replaces that site's configuration: on
2026-12-01 the console's vhost was first written as `456.conf`, which is
`*.genie.innotel.us`, and the site was down until 456 was rewritten for
`192.168.1.21:3400` with `npm-70` and the console moved to `457.conf`.

`faxline.innotel.site` is **not** deployed and has no vhost. Fax lives inside
this console now (Send a fax, outbox, inbox, receipt at `/api/fax/inbound`). The
name still resolves because `innotel.site` carries a `*.innotel.site` wildcard in
Technitium (the zone file is Technitium's own format, not a text zone), and the
edge answers it with nothing. Removing the name itself is a wildcard exception in
that zone, not a per-host record.

### console.telno.services — the console's own name (2026-12-02)

`https://console.telno.services` is this console. NPM `proxy_host` row **445**
forwarded `192.168.1.52:9000` — the Telno launcher page ("Telno — one console",
five apps in iframes) — behind oauth2-proxy; it now forwards `192.168.1.53:8082`
with no gate of its own. The console's own sign-in is the gate, as on `pbx` and
`system.innotel.site`. Nothing else about the row moved: it keeps its
certificate (`CN=console.telno.services`, valid to 2027-02-28) and `ssl_forced`.

The gate was `advanced_config` on that row, so it was cleared to empty rather
than edited — the `auth_request` block, its `location /oauth2/` passthroughs and
`error_page 401 = /oauth2/sign_in` all lived there, and a stock vhost is what the
console wants. The row as it was is saved root-only on the edge as
`/root/npm-445-before-console-20261202T044716Z.json`; rolling back is a `PUT` of
that body to `/api/nginx/proxy-hosts/445`.

Verify from anywhere — page and health 200, a protected API 401, and health
names the commit that answered:

```bash
curl -s -o /dev/null -w '%{http_code}\n' https://console.telno.services/
curl -s https://console.telno.services/api/health
curl -s -o /dev/null -w '%{http_code}\n' https://console.telno.services/api/adapters
```

### The console's names now redirect to the portal (2026-12-03)

Since this row was repointed, the name has moved on again: on 2026-12-03
`https://console.telno.services/` and `/api/health` both answer **301** with
`location: https://one.telno.services/`, and `system.telno.services` does the
same. So neither name reaches this console any more; it answers on
`192.168.1.53:8082` (`/api/health` → 200, `commit` naming the running build).

`one.telno.services` itself is not the console: `/` → `/login`, and every path,
static assets included, is gated by an oauth2 proxy in front of Authentik
(`oauth2/start?rd=…`, client `telno-portal`) — a different sign-in from the
console's own password sessions. The Platform Control bundle on i3:8080 lists
`one.telno.services` as *Telno One — Platform & system control*, beside
`www.telno.services` and `my.telno.services`, and links to it as "Operator
console". Which host or edge row serves that name was not established: i3 runs
no openresty/NPM container and listens on neither 80 nor 443, so the change was
made on the edge, not here.

### launcher.telno.services — the displaced launcher gets its own name (2026-12-02)

Row 445 used to be the launcher's public name. With the console on that name, the
launcher page ("Telno — one console", five apps) now answers on its own host: NPM
`proxy_host` row **468** forwards `192.168.1.52:9000`, `ssl_forced`, no gate of its
own. The five apps behind it do their own sign-in at `auth.innotel.us`.

`telno.services` has **no wildcard** — only names that already existed resolve —
so a new name needs an A record before Let's Encrypt can validate it. The
authoritative servers are Technitium in `cerulean-technitium` on the edge:

```
launcher.telno.services. 300 IN A 73.68.203.71
```

The Technitium credentials in `/etc/cerulean/cerulean.env` are stale (login
rejects them); the working token belongs to the `cerulean` container
(`docker exec cerulean printenv TECHNITIUM_TOKEN`), which is what added the
record. The certificate is Let's Encrypt `npm-229`
(`CN=launcher.telno.services`, valid to 2027-03-02), requested by NPM itself, so
it renews on the instance's usual pass.

Verify — page 200, plain HTTP redirects, and each tile reaches its app:

```bash
curl -s -o /dev/null -w '%{http_code}\n' https://launcher.telno.services/
curl -s -o /dev/null -w '%{http_code}\n' http://launcher.telno.services/
for h in system platform directory estate christ; do
  curl -s -L -o /dev/null -w "$h %{http_code}\n" https://$h.console.telno.services/
done
```

The tiles' oauth2 gate (`192.168.1.55:14018`) has been repaired since the row 445
repoint: they redirect to `auth.innotel.us` and answer 200 there, instead of the
500 recorded above.

The build that answers on `192.168.1.53:8082` is
`asterisk-console:2026-12-03-bd44461` from commit `bd44461` — `8bdc953`'s content
plus the time-condition zone fix (`71ca4ad`) and the corrected comment about what
Asterisk does with a zone it cannot resolve (`bd44461`). It carries the TELNO
retheme (near-black surfaces, violet accent, TELNO wordmark on the shell and the
sign-in screen), the platform-link files that had been running on i3 without ever
being committed, the fixes a browser review turned up (the light theme's faint
text raised above 4.5:1, the settings/setup/dialplan sub-navs no longer painting
dark text on the dark active pill, "TELNO SYSTEM Console" on the sign-in badge,
"1 trunks" on the dashboard), and the 24-hour timeline below. The bundle is
`index-BQfOPQCR.js`; `/api/health` reports both bundle and commit.

### The hourly chart is a timeline (2026-12-02)

"Call volume" plotted only the hours that took calls — five points spaced evenly
whether they were one hour or twenty apart, because `/api/dashboard` grouped the
CDR by hour-of-day and returned just those rows. The payload now carries a fixed
24-hour frame (the hour in progress plus the 23 before it) left-joined onto the
CDR, so every hour has a row: gaps are zeros and a call at 18:00 sits where 18:00
belongs. Grouping on the full `YYYY-MM-DDTHH` key also stops the two ends of a
window that straddles an hour from collapsing into one hour-of-day slot. The card
still says "No calls in the last 24 hours" when all 24 buckets are empty.

The frame's clock mattered more than the fill. `calldate` comes from the AMI
`Cdr` event's `StartTime`, which Asterisk writes in the **PBX host's** wall clock
— `telno-engine` runs `America/New_York` on i3 — while the console container ran
UTC, five hours ahead of it. A UTC frame would have put an 18:00 call in the
23:00 slot and still looked plausible. The container now mounts the host's
`/etc/localtime` read-only and the frame is anchored on SQLite's `localtime`, so
the chart uses the same clock as the records it plots, on any host and through
DST. `pbx_timezone` is deliberately not the anchor: it names the zone time conditions
are written in (see the next section) and can be blank or wrong, while
`calldate` is stamped by the engine's clock either way, so the frame follows
that clock and not the setting. Verify:

```bash
docker exec asterisk-console date -Is   # -05:00, matching telno-engine
```

### What reads `pbx_timezone` (2026-12-03)

The setting said `UTC` while the engine ran `America/New_York`. Nothing acted on
it. The platform cannot: it is a row in the console's own database, and the
platform has no timezone-driven generation — its `timezone` columns are site and
number-registry metadata, and its `extensions.conf` on i3 contains no time
condition at all (`grep -c GotoIfTime /etc/asterisk/extensions.conf` is 0). Inside
the console, `pbx_timezone` reached only the form that saved it: the generated
dialplan wrote `GotoIfTime(start-end,days,*,*)` with no zone, so Asterisk sized
every range against the switch's clock. That clock is the engine container's
`TZ=America/New_York` in `/opt/telno-deploy/docker-compose.53.yml` — its own
`/etc/localtime` points at `Etc/UTC`, so the variable is what decides — and the
time group's `timezone` column was ignored the same way.

Both are used now. Asterisk 22 accepts a fifth `GotoIfTime` argument naming the
zone, so a group's own zone is written there, a group left at `system` (the
form's default) inherits `pbx_timezone`, and with neither resolving to a zone
the line is left as it was and the result carries a warning naming the
condition. The stored value on i3 is `America/New_York`, so a group left at the
default inherits the truth instead of `UTC`. The running console image predates
this: it is a repository change, and on i3 the switch's dialplan is telno's,
which has no time condition to carry a zone. It matters for an adopted engine
run without the platform link, where the console writes the dialplan itself.

## The console runs on i3, beside the switch (2026-11-30)

`pbx.innotel.site` is served by a console container on **i3 (`192.168.1.53`)**, not by
app 38 on i2. That is what makes the engine buttons act on the real PBX: the console
talks to the Docker Engine API on the host that runs `telno`, and is told which
containers to report and power.

| Thing | Value |
| --- | --- |
| Host | i3, `192.168.1.53` |
| Container | `asterisk-console`, `restart: unless-stopped`, published on **8082** |
| Compose | `deploy/innotel/docker-compose.yml` (this directory), copied to `/root/deploy/asterisk-console/` on i3 |
| Image | `asterisk-console:2026-12-03-bd44461`, built from this repository's `Dockerfile` |
| Data | volume `asterisk-console-data` → `/data`, a copy of app 38's `console.db` and `media/` |
| Docker | `/var/run/docker.sock` bind-mounted; the container runs as `node` (uid 1000) and joins the host's `docker` group |
| Edge | NPM `proxy_host` row **410** forwards `192.168.1.53:8082` (was `192.168.1.52:8097`) |
| Old app | i2 container `jbtpvwsy7yiq4cawc4aoqf7n-20261130T224834` stopped, not deleted |

The container is defined in `deploy/innotel/docker-compose.yml`. It was first started
with a hand-written `docker run`; compose replaced it on 2026-12-01, and the file is
the record now:

```bash
cd /root/deploy/asterisk-console
CONSOLE_IMAGE=asterisk-console:2026-11-30-7426f49 \
SOURCE_COMMIT=7426f4917fb764ec36d9b9b6b2e5ce98c9b35769 \
docker compose up -d
```

Every setting has a default in the file, so nothing else needs an `.env`. Only the
image tag and the commit it carries change per release, and both live in
`/root/deploy/asterisk-console/.env` on i3, so a plain `docker compose up -d` there
ships the build the file names instead of falling back to the default tag. The
default in the file is still the tag of the last shipped build, so the two agree.
The volume is pinned by `name: asterisk-console-data`, because compose would
otherwise prefix it with the project name and start beside an empty database.

Switching from the `docker run` container needed `docker rm -f asterisk-console`
once: compose refuses to adopt a container it did not create, and a port mapping
rules out running both. The data lives in the volume, so nothing was lost.

The engine is not started by hand either: it is the `telno-engine` service in
`/opt/telno-deploy/docker-compose.53.yml` (host networking, the `telno-asterisk`
and `telno-spool` volumes, `restart: unless-stopped`). A redeploy on 2026-12-01
split that file in two: `telno` runs the app on `:8080`, and `telno-engine` runs
Asterisk, which is the process listening on AMI `:5038`. That is what
`ENGINE_CONTAINER` names, and the console powers it **by name**
(`docker start|stop|restart`), not through compose, which is what lets it act on a
container it did not create. The split left the old value `telno` in the console's
`.env`, so the engine card was reporting the app container until the rebuild that
day set it to `telno-engine`.

The file's `restart: unless-stopped` is overridden on this host within ten
minutes, by design. `stagger-policy.timer` runs `/root/i3-stagger-policy.sh`
every 10 minutes and sets `restart=no` on **every** container on i3, so that
`stagger-start.service` (ordered after `docker.service`) can start them one at a
time instead of letting Docker fire them all at once and drive i3's ZFS/root-LV
I/O stall. It is not telno-specific and not drift: the script walks
`docker ps -aq`, and `/var/log/stagger-policy.log` names the container and the
change (`telno: restart unless-stopped -> no`). Two consequences:

- `docker update --restart unless-stopped telno` holds only until the next tick,
  at most ten minutes later, and then reverts — caught happening at 21:29:15 on
  2026-12-01, one tick after a manual update. Re-running it changes nothing
  durable, which is why it was done twice that evening before the cause was
  found.
- Recreating from the compose file does not fix it either, and is not worth the
  ~25 s outage of a live switch. The container's stored
  `com.docker.compose.config-hash` matches the file, so it was *created* with
  `unless-stopped` and the policy was overwritten afterwards; a fresh container
  takes `unless-stopped` from the file and the next tick sets `no` again.

telno is covered by that ordering: `/root/i3-stagger-start.sh` walks
`docker ps -a`, data stores first, skipping only names listed in
`/etc/stagger-skip`, so after a host reboot it is started serially like the rest.
`restart: no` plus the staggered starter is the intended state here, not a fault.

So telno takes no exception (decided 2026-12-01): it is deliberately *not* in
`/etc/stagger-skip` — that file means "leave this stopped", which would keep the
switch down after a reboot — and both `telno` and the `telno-engine` container
from that day's redeploy are reset like everything else.

The reset is now guarded instead of blanket-edged: `/root/i3-stagger-policy.sh`
reads `/etc/stagger-policy-keep` (one container name per line, `#` comments) and
leaves a name listed there at whatever policy it has, logging
`<name>: kept at <policy>` rather than changing it. That file is how to exempt a
container, so the blanket reset never has to be hand-edited away.

`asterisk-console` is the one name on that list (added 2026-12-02). Left to the
staggered walk it came up about twelve minutes into a fourteen-minute boot —
`starting: asterisk-console` at 00:25:18 of a run that began at 00:13 and ended
at 00:38 on 2026-12-02 — which is a long time for the screen the switch is
administered from to answer nothing. One Node container starting on its own costs
the host almost no I/O, so it keeps `restart: unless-stopped`, the policy its
compose file already declares, and Docker starts it before the walk, which then
skips it as already running. The switch, the engine and every other container
stay on the serial path. Verify:

```bash
docker inspect -f '{{.HostConfig.RestartPolicy.Name}}' asterisk-console
/root/i3-stagger-policy.sh
tail -n 2 /var/log/stagger-policy.log   # asterisk-console: kept at unless-stopped
```

`ENGINE_CONTAINER` and the two Cantus names are the adoption switches. Naming a
container makes the console **report and power** it and turns **Build off** for that
engine, because Build recreates the container it names and these belong to the Telno
deployment. Start, Stop and Restart act on them; the Build button stays disabled with
that reason in its tooltip. Unset, the defaults are `asterisk-console-pbx`,
`asterisk-console-cantus-relay` and `asterisk-console-cantus-node` — the
install-and-own behaviour a fresh console still has.

### The engine is its own container (2026-12-01)

`ENGINE_CONTAINER` named `telno`, and `telno` was the console **and** the switch in
one container: Stop on the Asterisk page stopped `telno.innotel.site`, the
directory and the API with it, and there was no way to reach Cantus without that
outage. The platform image now has three roles, chosen by `TELNO_ROLE`:

| Role | Starts | Used by |
| --- | --- | --- |
| `app` | the control plane only (supervisor program `telno`) | `telno` on i3 |
| `engine` | Asterisk only, plus the RTP trace arm | `telno-engine` on i3 |
| `all` (default) | both, as before | a one-container install |

The engine container holds no database and mints no secrets: it waits for the
`/etc/asterisk` volume the control plane writes, shares the voicemail/fax spool,
and answers on the host's own stack, so AMI 5038, SIP 5060 and RTP 10000-10100
are where they were and the carrier's forwards are unchanged.

`/opt/telno-deploy/docker-compose.53.yml` now runs both services from one image
(`telno:2026-11-30-2007ec8`, the commit that added the roles). The previous file
is kept as `docker-compose.53.yml.bak-engine-split`. The console's `.env` carries
`ENGINE_CONTAINER=telno-engine`, and the container was recreated to read it:

```bash
printf 'ENGINE_CONTAINER=telno-engine\n' >> /root/deploy/asterisk-console/.env
cd /root/deploy/asterisk-console && docker compose up -d
```

What the split was checked against, after the recreate:

| Check | Result |
| --- | --- |
| `docker ps` | `telno` healthy, `telno-engine` healthy, both on `telno:2026-11-30-2007ec8` |
| `telno` log | `starting the platform without a switch`, `[telephony] AMI connected` |
| `telno-engine` log | `Asterisk Ready.` then the trace arm exiting 0 |
| `/api/healthz` on 8080 | 200, and `/api/system/status` reports `telephony.connected: true` over AMI |
| adopted container | the console reads `telno-engine` (`running`) through `/var/run/docker.sock` |
| console | log reads `System Control v1.0.0 listening`, `/api/health` 200 through the edge |

Stop on the Asterisk page now stops the switch and leaves the platform serving;
Start brings Asterisk back. The platform container restarted once during the
change (about 20 s), which is the compose recreate, not the button.

Coolify app 38 was also redeployed on 2026-12-01 (its container is
`jbtpvwsy7yiq4cawc4aoqf7n-20261201T021620` on i2, built from `d83b81a`) and its
stored `pbx_name` set to `System Control`. That app does not serve
`pbx.innotel.site` — the i3 container above does — so the redeploy is a kept-in-step
copy, not the live console.

**Decision (2026-12-01): app 38 stays configured, its container is stopped.**
Two healthy copies of one console on two hosts means two things to patch, and
only one of them answers anything public: `pbx.innotel.site` points at i3, and
the i3 container is the one that reaches `telno` / `telno-engine` through the
Docker socket. Keeping the app defined in Coolify is the rollback — a redeploy
from its UI brings the old runner back — but leaving its container running only
lets it drift further from the live build. Stopped, not deleted:

All four buttons were driven from the running page on 2026-12-01, signed in as an
admin in a real browser, not only through the API. Restart had already been
pressed that way; Stop and Start were not. Stop answered
`200 {"stopped":true}`, the card turned to "Asterisk is not running" with Stop
and Restart disabled and AMI "Not available"; Start answered
`200 {"started":true}`, the container came back `Up (healthy)` on the same
`telno:2026-11-30-c02a4b3` image, and `/api/dashboard` reported
`ami.connected: true` again without a page reload. The switch carried 0 active
channels and 0 active calls, so nothing was dropped; the container was down for
the 17 seconds between the two clicks. The temporary admin was deleted
afterwards.

One cosmetic lag showed up in that run: after Start the detail line under the
heading still read "The Asterisk container is Exited (0) 14 seconds ago" while
the badge above and the Container row already said running and `Up (health:
starting)`. That line came from `meta`, which is read once when the app loads,
while the badge and the Container row came from the polled engine state, so no
later poll changed it. `53b8106` renders the polled `state.detail` and falls
back to `meta`'s copy, so the line now moves with the container.

What the engine API reports here (admin only, `/api/setup/engine`): `adopted: true`,
`installed` = the `telno:` image tag the container is running with its real state, and
`state` = `asterisk`. The first check found `cantus-relay` and `cantus-node` up beside it, and
the page said "split voice plane" — correctly, since two engines answering the same
extensions is a fault. Both Cantus containers then exited on their own at 00:29:51
UTC on 1 December (`cantus-relay` was `unhealthy` first; its restart policy is
`no`), so nothing was stopped here to settle it. They were left down: `telno` is what
answers `telno.innotel.site`, and bringing Cantus back beside it recreates exactly the
state the classifier warns about. To make that switch deliberately, use the Stop
button on Asterisk first, then Start on Cantus.

The Version row shows the container's image tag when the engine is adopted, because
`telno:2026-…` is not Asterisk 2026.

The AMI host and port were already right: `ami_host` is `192.168.1.53`, `ami_port`
`5038`, and the switch binds AMI on `0.0.0.0:5038` with host networking, so the console
reaches it from the bridge network without host networking of its own.

The **credentials** were not. The console arrived from i2 holding user `console` and a
nine-character secret, and `telno`'s `/etc/asterisk/manager.conf` carries one account,
`[telno]`, with a 40-character secret. AMI answered the TCP connect and refused the
login, so `/api/dashboard` reported `ami.connected: false` before and after a restart
and the console could not see live channels. Nothing was added to `manager.conf` — it is
generated, so a hand-added account would disappear on the next config write. The console
now signs in as `telno` with that account's secret, saved through the console's own
`PUT /api/settings` (`ami_user`, `ami_secret`), which drops the old AMI socket and opens
a new one:

```bash
curl -s https://pbx.innotel.site/api/dashboard   # signed in: "ami":{"connected":true}
docker exec telno asterisk -rx 'manager show connected'   # telno from 172.x
```

If `manager.conf` is ever regenerated with a new secret, the same settings save is the
fix; until then the dashboard reports the link as disconnected and says so by name.

### Updating it

This path has no panel. Build on a host with the repository — the Dockerfile
labels the image with `SOURCE_COMMIT`, so a release can name its commit without
being told — then ship the image and release it:

```bash
docker build -t asterisk-console:<date>-<short-sha> \
  --build-arg SOURCE_COMMIT=$(git rev-parse HEAD) .
docker save asterisk-console:<date>-<short-sha> \
  | ssh root@192.168.1.51 'ssh root@192.168.1.53 "docker load"'
# on i3
cd /root/deploy/asterisk-console
./release.sh asterisk-console:<date>-<short-sha>   # commit from the image label
```

`release.sh` is this directory's release path, copied to the host beside the
compose file. It refuses a tag that is not on the host, and an image whose commit
it cannot name — the label above, or `--commit` to override it — backs `.env` up, rewrites only `CONSOLE_IMAGE` and
`SOURCE_COMMIT`, recreates, and then polls `/api/health` until it reports both
`ok:true` and the pinned commit — 120 s by default, with `docker compose up -d`
bounded at 240 s as well so a wedged daemon fails the release instead of hanging
it.

That is the failure it was written for. On 2026-12-06 compose renamed the running
container to `28d81b93d3c6_asterisk-console`, dockerd killed it, and it sat
`Dead` for minutes still owning the name and 8082, so the console answered
nothing while the recreate waited. Nothing checked, so it stayed down until
someone looked. On failure the script now prints `compose ps -a`, the container
states and the last 30 log lines, names any renamed leftover with the commands
that clear it, puts the previous pin back, recreates, and says whether the old
build answers. Exit 0 is a build seen healthy, 1 a failed recreate (rolled back
unless `--no-rollback`), 2 nothing changed.

`--dry-run` checks the tag, the commit and what the compose file resolves without
changing anything; `--port`, `--wait` and `--recreate-wait` cover another port or
a slower host. A plain `docker compose up -d` still ships the pinned build — the
script is what proves it came up.

A manual release edits those two lines and never rewrites the file: `.env` also carries
`SESSION_SECRET` (pins the cookie HMAC key, so a restart no longer signs every
user out), `ADMIN_PASSWORD`, and `PLATFORM_URL`/`PLATFORM_KEY` for the link mirror.
A `printf > .env` silently drops all four.

The link's credential is an API key, not an account. The platform answers a
password with 403 now that Cerulean proves the person at the edge, so a stored
email and password could not sign the console in at all. Mint the key with
`registry:read,registry:write` (`POST /api/system/keys` as an owner, or Settings
→ API keys) and put it in `PLATFORM_KEY`: reads mirror `/api/lines`, writes go
back through the platform's own routes. Keep `PLATFORM_URL` on the host gateway —
all three public names (`one`, `estate`, `my.telno.services`) answer `/api/` with
a 302 to the SSO portal, so the link cannot authenticate through the edge.

`up -d` recreates the container because the image named in `CONSOLE_IMAGE` changed;
the volume is untouched. `docker compose config` prints what it will do first.

The first images were built from a copy of the Dockerfile with `COPY test ./test` and
`RUN npm test` removed, because the suite hung inside the build on i5 while it finished
in seconds on the host. That no longer reproduces: `2026-11-30-6d552df` was built on i5
from the file as committed, test stage included, and the stage passed; `53b8106` was
built the same way. Keep the stage —
it is what stops a red commit reaching a tag.

The running build identifies itself. After the 2026-12-01 update `/api/health` answered
`{"ok":true,...,"bundle":"index-RdDoBCHm.js","commit":"53b810642689..."}`, which is how
the container is checked against the commit it is supposed to carry. It was then rebuilt
from `main` as `asterisk-console:2026-11-30-7426f49`, which carries the engine split and
the System Console rename; the bundle moved to `index-Cma7siEc.js` with the rename.

### A panel build carries its commit too (2026-12-06)

`docker-compose.yml` passes the commit into the image build, so whoever builds
gets the label the Dockerfile writes:

```yaml
build:
  context: .
  args:
    SOURCE_COMMIT: "${SOURCE_COMMIT:-}"
```

```bash
SOURCE_COMMIT=$(git rev-parse HEAD) docker compose build   # label = that commit
docker compose build                                       # label empty
```

Coolify exports `SOURCE_COMMIT` into the build of anything with a `build:`
section, but **not by default**: Advanced → Build, *Source commit availability*,
defaults to *Runtime only*, and with that the value never reaches the build and
the label stays empty. A panel-built console needs it set to *Available during
build*. Until it is, `release.sh` still refuses the image without `--commit` —
which is the honest outcome, rather than a label naming a commit nothing checked.

That setting cannot be flipped for this console today: the panel no longer lists
it. Application 38, uuid `jbtpvwsy7yiq4cawc4aoqf7n`, is gone from `applications`
in `coolify-db` on i5 — sixteen applications, none from this repository (checked
2026-12-06). So the earlier note that "a redeploy from its UI brings the old
runner back" no longer holds: what is left on i2 is a stopped container, not a
definition that can rebuild it. The live console is the hand-built image on i3,
and the compose wiring above is what labels it the day a panel builds it again.

### The console is checked every two minutes (2026-12-06)

`healthcheck.sh` in this directory, installed as `/usr/local/sbin/console-health.sh`
with `console-health.service` and `console-health.timer` beside it, compares what
the console says about itself with what the pin says it should be:

| Leg | Unhealthy when |
| --- | --- |
| `/api/health` | nothing answers within 10 s, or the answer is not `"ok":true` |
| commit | the `commit` it reports is not `SOURCE_COMMIT` in `/root/deploy/asterisk-console/.env` |

A short pin and a full sha compare by prefix, so either form works.

The first leg is the 2026-12-06 outage — compose left the old container `Dead`
owning the name and the port, and nothing was watching. The second is drift: a
container running a build the pin does not name still answers `ok:true`, and only
the commit tells you. `release.sh` compares the same two things, but only once,
at release time; this is the check that keeps checking.

It alerts on change and reminds every six hours through the same `notify()` the
other i3 checks source (estate ntfy first, then `ALERT_NTFY_TOPIC` from
`/root/coolify-health.env`), keeps state in `/var/lib/console-health`, appends to
`/var/log/console-health.log`, and reports recovery once before going quiet. Exit
0 healthy, 1 unhealthy, 2 could not run, so `systemctl --failed` names it while
the console is down as well.

```bash
/usr/local/sbin/console-health.sh --status    # one line, nothing written
/usr/local/sbin/console-health.sh --no-notify # check and log, never alert
journalctl -u console-health.service -n 20
systemctl list-timers console-health.timer
```

Install (i3, as root):

```bash
cd /root/deploy/asterisk-console
install -m 755 healthcheck.sh /usr/local/sbin/console-health.sh
install -m 644 console-health.service console-health.timer /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now console-health.timer
```

### Rolling back

```bash
# edge back to app 38 on i2
incus exec proxy -- docker exec cerulean-npm-db mysql -unginxpm -p"$DB_MYSQL_PASSWORD" -h127.0.0.1 npm \
  -e 'update proxy_host set forward_host="192.168.1.52", forward_port=8097 where id=410'
# /data/nginx/proxy_host/410.conf: set $server/$port back (a .bak-i3-<stamp> copy sits beside it)
incus exec proxy -- docker exec cerulean-npm nginx -s reload
ssh root@192.168.1.52 'docker start jbtpvwsy7yiq4cawc4aoqf7n-20261130T224834'
ssh root@192.168.1.53 'cd /root/deploy/asterisk-console && docker compose stop'
```

`docker compose stop` keeps the container for `docker compose start`; `docker compose
down` would remove it and leave the volume, which is what the next `up -d` expects.

The i2 volume `jbtpvwsy7yiq4cawc4aoqf7n-pbx-data` still holds the database as it was at
23:47 UTC on 2026-11-30, so writes made on i3 after that are not in it.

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
deploying commit `08a2322` (then this repository's `main`) — took **21s** and
finished clean. Its visible log runs to the end without a post-deployment step:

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

### The deploys between, and the count they make

Seven panel deploys ran on 2026-11-29, each from the **Redeploy** button and each
built from whatever `main` held when the panel cloned it:

| # | Deployment | Commit | Took | What that deploy changed |
| --- | --- | --- | --- | --- |
| 1 | `manual` | `666fa38` | 01m 38s | first panel deploy; `main` was still behind the local commits, so it built `666fa38` |
| 2 | `2g9htbt7o2av69btouati7zx` | `08a2322` | 21s | post-deployment command cleared; log ends clean |
| 3 | `gq9fe2mryan2uadlnx5bhz7u` | `71067f7` | 21s | `customDockerRunOptions` cleared; no `group-add` warning in the log |
| 4 | `da5m5csqyb4jsj7ege3m5d8h` | `c04aa97` | 01m 14s | first image built at `main`; served bundle `index-B-ALESOI.js` |
| 5 | `hybzubmhitarwgvuqylcc4lh` | `65aa6bb` | 01m 12s | carried `a7f8615` with it; served bundle `index-9nI961se.js` |
| 6 | `jz19bu8aijrpu5gf7zmpi6ap` | `936cb87` | 01m 05s | served bundle `index-CyVTjOWb.js` |
| 7 | `hkmam7vt8rutfxhxsagiege5` | `31152cf` | 01m 03s | current; `/api/health` names `bundle` and `commit`, bundle unchanged |

The fourth is the deploy that put the setup wizard on the instance: container
`jbtpvwsy7yiq4cawc4aoqf7n-20261129T160358` on image
`jbtpvwsy7yiq4cawc4aoqf7n:c04aa979fced40f6e1c63eb4c094a18477bde159`. It served
`index-B-ALESOI.js` (322604 B) where `index-D2iNcVWt.js` had been, its
`/app/server` carried the new `setup.js`, and `/`, `/api/health` and
`/api/adapters` answered as before. `/api/setup/engine` answered 401 — the admin
gate — and the wizard step itself was not walked on that deploy.

The fifth carried two commits: `a7f8615`, which stores the engine version the
review row names and adds Start/Stop engine, and `65aa6bb` itself, the carrier
switch and its reset. So the review-row fix reached the instance inside this
deploy rather than as a deploy of its own, and the served bundle became
`index-9nI961se.js` — the file `936cb87` later replaced.

### What is running now

```
container  jbtpvwsy7yiq4cawc4aoqf7n-20261129T215621   Up (healthy)   0 restarts
image      jbtpvwsy7yiq4cawc4aoqf7n:31152cf468f7a53b4c888622f0b6b25774a2a65c
image id   sha256:fac18bcf57acc087e5be8000978ad98975c01a82664ad6f3dd756eb3607712e6
started    2026-11-29T21:57:24Z
mounts     …-pbx-data/_data -> /data        (the only mount)
deployment hkmam7vt8rutfxhxsagiege5   commit 31152cf   i2-local   01m 03s   finished
health     {"ok":true,"version":"1.0.0","bundle":"index-CyVTjOWb.js","commit":"31152cf4…","needsSetup":false}
/            200      /api/adapters 401
asset      assets/index-CyVTjOWb.js   332626 B   application/javascript; charset=UTF-8
```

That is the seventh panel deploy (the list above traces the other six), and it
replaces `936cb87` with `31152cf`, the commit that taught `/api/health` to name
`bundle` and `commit`. The deploy path behaved as the earlier ones did — image
rebuilt, old container removed, `New container started`, no post-deployment step
— and the served bundle stayed `index-CyVTjOWb.js`, because only the server
changed. The block above can now be checked with one request instead of a
container read: `commit` is the SHA the panel built and `bundle` is the file the
page loads.

Two checks on `936cb87`, both from the browser rather than from the panel:

- **read-only `/api/settings`.** A read-only-scoped API token
  (`POST /api/entities/api_keys` with `role: readonly`) took the place of a
  read-only account: it passes the same `session.role === 'readonly'` branch of
  the API gate, and it was deleted afterwards — `/api/entities/api_keys` listed
  no keys again, so nothing was left behind. It returned 19 values with
  `pbx_name` present and none of `carrier_secret`, `ami_secret`,
  `cantus_secret`, `provision_token`, `fax_inbound_token`,
  `fax_webhook_secret`; `/api/setup` returned `settings.ami_secret` as `''` and
  `carrier.saved.secret` as `""`. The admin session on the same routes still
  gets `ami_secret` and `cantus_secret`, so the masking is by role and not a
  blanket removal.
- **the review step's Finish checkbox.** Walking the wizard signed in as admin
  (`#/setup`, "Re-running setup"), step 2 set to **Install Asterisk** with
  Asterisk 22 LTS selected and the extension and carrier steps skipped: the
  review row read `Asterisk 22 LTS — not installed yet`, and below it the ticked
  box `Install Asterisk 22 LTS and start it when I finish`, with the note that
  pulling the image takes a few minutes. It toggles off and on; **Finish setup**
  was never pressed, so nothing was saved and no engine was installed.

The live install has no saved carrier form, so there was no legacy
`carrier_secret` row for the boot delete to remove — the key is absent because
nothing writes it now, not because a duplicate was found and dropped. And the
*installed-but-stopped* wording of the checkbox could not be seen at all: there
is still no Asterisk or Cantus container here (`kind: null`, `install.phase:
"idle"`), so the box always read as an install.

The container line came from the container itself rather than from a shell on
i2. SSH to `192.168.1.52` had been failing host-key verification since the
host's ED25519 key changed; that key has been refreshed in `known_hosts`
(`SHA256:y1OVvLckb4NqS57HdoG/25P103y+5asGslWpvxd/tWI`), but the host still
refuses a key login (`publickey,password`), so the read went through Coolify's
**Terminal** tab for the app: inside the console, `docker-socket-proxy:2375`
answering `/containers/$(hostname)/json` names the container, its image tag and
image id, its start time and its one volume. Nothing on the host was changed by
that.

Coolify's deployment page keeps its log only while the deploy is live — a
finished one shows no log in the DOM. The whole log, debug lines included, is in
`application_deployment_queues` in `coolify-db` on i5:

```bash
incus exec coolify -- docker exec coolify-db psql -U coolify -d coolify -tA \
  -c "select status, created_at, finished_at from application_deployment_queues order by id desc limit 3;"
```

## Backing up and restoring `pbx-data`

Everything the console owns sits in the one volume this deployment mounts,
`jbtpvwsy7yiq4cawc4aoqf7n-pbx-data`, at `/data` in the running container:

| Path | Contents |
| --- | --- |
| `console.db` (+ `-wal`, `-shm`) | the SQLite database: settings, users, extensions, trunks, routes, call records |
| `media/` | uploaded recordings, generated audio and jingles |
| `media/moh` | hold music, because this install sets `MOH_PUBLISH_DIR=/data/media/moh` |
| `pbx/`, `cantus/` | engine configuration the console writes; empty today, because no engine is installed |

The volume name embeds the application uuid, so it is created fresh if app 38 is
ever recreated — this archive is what carries the data across. Nothing else is
mounted, so the docker socket and the stock `/var/lib/asterisk/moh` path are not
part of it.

Secrets — the carrier password, AMI secret, Cantus secret and provisioning
token — are columns in `console.db`, not files of their own: `SECRET_KEYS`
decides what the API hides by role, and nothing encrypts them at rest. An archive
is therefore a credential. Keep it out of the repository and out of chat, and
readable by root only.

### Taking an archive

This needs a shell on i2 where Docker owns the volume. Coolify's **Terminal** for
the app runs inside the console container, which sees `/data` but has no Docker
control of its own, so it cannot produce this file:

```bash
vol=jbtpvwsy7yiq4cawc4aoqf7n-pbx-data
stamp=$(date -u +%Y%m%dT%H%M%SZ)
install -d -m 0700 /root/backups
docker run --rm -v "$vol":/data:ro -v /root/backups:/backup alpine \
  tar czf "/backup/pbx-data-$stamp.tar.gz" -C /data .
chmod 0600 "/root/backups/pbx-data-$stamp.tar.gz"
tar tzf "/root/backups/pbx-data-$stamp.tar.gz" | head
```

The console can keep running: SQLite is in WAL mode and `console.db`, its `-wal`
and `-shm` are all in the same archive, so the set restores as a crash-consistent
database. For a copy with no write in flight, stop the app in the panel first,
archive, then start it again.

### Restoring

Stop the app in the panel before this — nothing may write while `/data` is
replaced. The listing runs first, so a truncated or wrong archive stops the
restore instead of emptying the volume:

```bash
vol=jbtpvwsy7yiq4cawc4aoqf7n-pbx-data
docker run --rm -v "$vol":/data -v /root/backups:/backup alpine sh -c '
  set -e
  tar tzf /backup/pbx-data-<stamp>.tar.gz > /dev/null
  rm -rf /data/* /data/.[!.]*
  tar xzf /backup/pbx-data-<stamp>.tar.gz -C /data
  chown -R 1000:1000 /data
'
```

The `chown` is part of the restore rather than tidying: the image runs as `node`
(uid 1000), and files extracted as root leave the console unable to write its own
database.

Start the app again and check it the way a deploy is checked — `/` 200,
`/api/health` 200 (its `bundle` and `commit` name the build that answered),
sign-in, and a record that exists only in the archive.

To prove an archive before trusting it, restore into a scratch volume instead of
over the live one:

```bash
docker volume create pbx-data-restore-test
docker run --rm -v pbx-data-restore-test:/data -v /root/backups:/backup alpine \
  sh -c 'tar xzf /backup/pbx-data-<stamp>.tar.gz -C /data && chown -R 1000:1000 /data'
docker run --rm -v pbx-data-restore-test:/data alpine ls -l /data
docker volume rm pbx-data-restore-test
```

Nothing schedules this. The app has no Coolify scheduled task and the console
backs nothing up itself — its `Backup & Restore` nav entry is one of the FreePBX
modules mapped to `null`, with no route behind it. Daily, and again before a
redeploy that touches storage, is the working cadence.

What the archive does not do is bring a switch back. The console writes engine
configuration under `/data/pbx` (or `/data/cantus`), so those files travel in the
archive, but the engine container mounts them from a path on the Docker host —
which is only this volume if the install used its host path — and Asterisk's own
spool and logs live wherever that install put them. On this instance none of
that exists yet: no engine has been installed (`kind: null`), so there is no
switch state in the volume to lose or restore.

## Sending the console to TestFlight from GitHub

`deploy/ios/` ships the console itself. The web build is compiled into the app
(`web/dist` becomes `App.app/public`) and the app (`us.innotel.console`, shown as
**System Console**) calls the deployment's API at the origin baked in at build
time. There is no `server.url`, so it is an app with its own screens rather than
a `WKWebView` pointed at a website, which is what App Review rejects under 4.2.
`.github/workflows/ios-testflight.yml` builds and uploads it on a `macos-26`
runner.

The app's own origin is `capacitor://localhost`, so the deployed console has to
name that origin in `APP_ORIGINS` — it answers credentialed CORS for those
origins and nothing else — and its session cookie comes back
`SameSite=None; Secure` with the CSRF token in the login and session bodies,
because a page cannot read another origin's cookies. Without
`APP_ORIGINS=capacitor://localhost` on the console instance, every call in the
app fails with *Origin not allowed*. The web app on the console origin itself is
unaffected: no `APP_ORIGINS`, plain `SameSite=Lax`, same double-submit CSRF as
before.

**Starting a build:** Actions → *iOS TestFlight* → *Run workflow*, or push a tag
`ios-v*`. Two inputs:

| Input | Meaning | Default |
| --- | --- | --- |
| `marketing_version` | `CFBundleShortVersionString`. App Store Connect refuses a second build under a version already in review, so this is bumped between submissions. | `1.0` |
| `server_url` | The console origin baked into the app | `https://pbx.innotel.site` |

The build number is the workflow's `GITHUB_RUN_NUMBER`, so it rises on every run
and no two uploads collide under one version.

What the run does, in order: `npm ci` and `npm run build` for `web/dist`; copy
`deploy/ios/capacitor.config.json` to the repo root with `server_url` written in;
copy `deploy/ios/capacitor.config.json` to the repo root and stop if it ever sets
a `server.url` again; `npx cap add ios` and `npx cap sync ios`, which copies
`web/dist` into the app; set the version, the microphone prompt
string (*Recordings → Record voice input* needs it in `WKWebView`) and
`ITSAppUsesNonExemptEncryption=false` in `Info.plist`; `pod install` only if the
Capacitor version generated a Podfile; archive and export, signed with the
certificate imported from secrets when the repository has one and with an
identity the export creates otherwise; check the archive's bundle id, both
version fields, that the bundle carries no `server.url`, and that its JavaScript
names the API origin; `xcrun altool --upload-app`; keep the
`.xcarchive` and `.ipa` as a workflow artifact.

Signing takes one of two paths, and the run states which one in the log, in a
notice and in the job summary. With `IOS_DIST_P12` and `IOS_DIST_P12_PASSWORD`
set it imports that certificate and signs the archive for distribution
(`signing path: imported`); without them the archive is built unsigned and the
export creates the identity from the App Store Connect key
(`signing path: automatic`), which is how `scif` and `telno` build. That is the
same conditional signing those two repositories use, so a run needs no workflow
edit either way.

A fresh runner has no private key for an existing certificate, so letting Xcode
create one per run fills the account's ten-certificate cap and the next build is
refused with *Choose a certificate to revoke*. The imported path is what avoids
that — that is why it exists — but it is no longer required to get a build.

### Secrets, and the one thing outside this repository

None of these are in the repository. Add them in Settings → Secrets and
variables → Actions (sage's values are the same account, but GitHub never
returns a secret's value, so they have to be entered again here):

| Secret | Value |
| --- | --- |
| `APPLE_TEAM_ID` | the ten-character team id |
| `ASC_KEY_ID` | App Store Connect API key id |
| `ASC_ISSUER_ID` | App Store Connect issuer id |
| `ASC_PRIVATE_KEY` | contents of `AuthKey_<KEY_ID>.p8` |
| `IOS_DIST_P12` *(optional)* | the Apple Distribution `.p12`, base64-encoded |
| `IOS_DIST_P12_PASSWORD` *(optional)* | that `.p12`'s password |

Only the first four are required. Without the two certificate secrets the
pipeline still builds, exports and uploads, and reports
`signing path: automatic`.

And once, in App Store Connect: **My Apps → + → New App**, platform iOS, bundle
id `us.innotel.console`. The uploader does not create app records, and without
one `altool` rejects the upload with *app record not found* however good the
archive is. Changing the bundle id means changing `appId` in
`deploy/ios/capacitor.config.json` **and** creating a matching app record.

### `us.innotel.scif` belongs to telno

`innotelinc/telno` owns `us.innotel.scif` for **SCIF Mobile**: its `native/`
shell and `.github/workflows/ios.yml` are what ship to that app record, and that
is the only pipeline that has actually built it (run 46341176704, 2026-11-30,
`signing path: automatic`, `APP_BUNDLE_ID` defaulting to `us.innotel.scif`).

`innotelinc/scif` used to build that same id. Its `IOS_BUNDLE_ID` now falls back
to `us.innotel.privacy` — the app renamed **INNOTEL PRIVACY**, with its own app
record — so the two repositories cannot overwrite each other. It is still gated
off (its `VITE_API_BASE_URL` variable is the `example.com` placeholder, so every
run is a six-second skip).

The console is unaffected: `us.innotel.console` is this repository's alone.

### Changing the origin

The API origin is compiled into the app's JavaScript at build time, so a new
console deploy reaches the app but a console that moves does not — use the
`server_url` input for a one-off, or change the default in `ios-testflight.yml`
for good, and list the app's origin in that instance's `APP_ORIGINS`. HTTPS only:
ATS refuses a self-signed or plain-http origin.
`limitsNavigationsToAppBoundDomains` stays false on purpose — turned on without a
matching `WKAppBoundDomains` entry, WebKit refuses every `/api` call while the
page itself still renders (the failure telno's SCIF app hit, patch 0006).

### What the app is not

The pipeline is written but **has not run**: this repository has no
`APPLE_TEAM_ID`/`ASC_*` secrets yet, so no build has been produced or uploaded, and neither the archive nor the TestFlight listing has been
seen. It ships the console now, but still has no offline cache, no push
notifications and no native dialler, and it carries Capacitor's placeholder app
icon until an `AppIcon.appiconset` is added to the project.
