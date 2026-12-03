# Monitoring

Metrics, logs and traces from the cchess server, kept and shown at home:
Prometheus, Loki and Tempo for the three, Grafana to look at them and to
alert, run on a machine at home with Docker. The server only
collects and sends, with Grafana Alloy, over a WireGuard tunnel.

```
cchess server (a VM)                               home (Docker)
────────────────────                               ─────────────
api ──OTLP──▶ alloy ─┐                          ┌─▶ prometheus :9090  metrics
server stats ──────▶ │ ══ WireGuard 10.88.0.1 ══▶ ├─▶ loki       :3100  logs
container logs ────▶ │    (home dials out)  .2  └─▶ tempo      :4318  traces
postgres stats ────▶ ┘                               grafana    :3000  on your network only
```

**What it gives you:**

- **Dashboards**, each marking the api's starts (deploys, restarts) and
  maintenance on its graphs:
  - `cchess overview` - live games, sockets, seeks, moves a minute and how
    long they take, REST and query latency, the event loop, the server's
    CPU, memory and disk, memory by container, Postgres, database size, and
    the api's warnings and errors.
  - `cchess socket events` - every socket event (a move, a seek, a draw
    offer): how often, how many fail, how long they take, and the service
    graph. Tempo makes these metrics from the traces.
  - `cchess players` - players active in a day, week and month, sign-ups
    and new guests, games and moves a day by type, rated or casual, how
    games end, and the busiest hours.
  - `cchess monitoring pipeline` - whether monitoring itself is working:
    what the server's Alloy sends home, how far behind it is, what it
    drops, and the stores at home.
  - Two by others, fetched by `scripts/fetch-community-dashboards.sh` (step
    3): Node Exporter Full and PostgreSQL Exporter Quickstart.
- **Alerts, by email:** server or api not reporting, disk over 85% full,
  memory under 10% free, a container killed for memory, Postgres down,
  moves slow, REST errors over 5%, socket events failing over 5%, event
  loop lagging (`grafana/provisioning/alerting/rules.yaml`).
- **Traces:** each REST request and each socket event - a move is
  `ws game:move`, with its Postgres transaction and the pushes it sent.
- **Logs:** every container's, searchable, kept 30 days.

**What it costs:**

- **The server:** Alloy takes 50-80 MiB, and the api's telemetry a few
  tens more. On a 512 MiB, one-vCPU VM, a burst load test lost about a
  third of its moves a second with monitoring on, waited twice as long for
  each move, and couldn't start 400 games at once (it could without). Real
  play is far gentler than that burst, so 512 MiB works for a small player
  base; a 1 GB VM gives the headroom back.
- **Home:** about 1 GB of memory (Grafana 450 MiB, Tempo 200, Prometheus,
  Loki 100 each) and, at a few thousand series, a few GB of disk a year.
  Metrics are kept 180 days (or 20 GB), logs 30 days, traces 14.
- **Outside services:** healthchecks.io's and UptimeRobot's free plans, and
  Resend for the alert emails, which the api already uses.

## Setting it up

Your part, in this order. Commands marked _server_ run on the cchess
server, _home_ on the machine that runs this stack, the rest on your
own.

### 1. Keys for the tunnel

Two key pairs, one for each end. With `wg` installed (`brew install
wireguard-tools`), or through Docker:

```sh
for end in server home; do
  key=$(docker run --rm --entrypoint wg lscr.io/linuxserver/wireguard:1.0.20260223 genkey)
  echo "$end private: $key"
  echo "$end public:  $(echo "$key" | docker run --rm -i --entrypoint wg lscr.io/linuxserver/wireguard:1.0.20260223 pubkey)"
done
```

Keep the private keys secret: in your password manager until they're in
place, and nowhere in this repo.

### 2. The server's end of the tunnel

_server_ - WireGuard is in Ubuntu's kernel; this adds its tools, the
tunnel, and a firewall hole for it:

```sh
sudo apt install -y wireguard-tools
sudo tee /etc/wireguard/wg0.conf >/dev/null <<'EOF'
[Interface]
Address = 10.88.0.1/24
ListenPort = 51820
PrivateKey = <server private key>

[Peer]
# Home: it dials in and keeps the tunnel open.
PublicKey = <home public key>
AllowedIPs = 10.88.0.2/32
EOF
sudo chmod 600 /etc/wireguard/wg0.conf
sudo ufw allow 51820/udp
sudo systemctl enable --now wg-quick@wg0
```

Only the home end can talk over it - `AllowedIPs` - and only to the ports
its stack receives on (`wireguard/wg0.conf.example`'s `PostUp`).

If your provider has a cloud firewall in front of the VM too, allow UDP
51820 in there.

### 3. The home stack

_home_ - this folder copied to a folder of its own there. From your
machine:

```sh
rsync -a monitoring/ <user>@<home-server>:<path>/cchess-monitoring/
```

Then, in that folder:

```sh
cp wireguard/wg0.conf.example wireguard/wg0.conf && chmod 600 wireguard/wg0.conf
cp .env.example .env && chmod 600 .env
```

- In `wireguard/wg0.conf`: the home private key, the server's public key,
  and the server's public IP.
- In `.env`: `GRAFANA_ADMIN_PASSWORD` (`openssl rand -hex 16`),
  `GRAFANA_URL`, and the email settings (step 4) - the watchdog's URL
  comes in step 5.

Start it: `docker compose up -d` in the folder. A NAS whose apps are
compose files can run it as one, pointing at the folder's `compose.yaml`
and `.env` so the files stay where you can edit them:

```yaml
include:
  - path: <path>/cchess-monitoring/compose.yaml
    env_file: <path>/cchess-monitoring/.env
services: {}
```

Check it:

- The `wireguard` container turns **healthy** within a minute: the server
  has answered. If it stays unhealthy, see Troubleshooting.
- Grafana at `http://<home-server>:3000` (or `GRAFANA_PORT`), as `admin`
  with your password. It already has Prometheus, Loki and Tempo, the
  dashboards, and the alerts.

Optional: two dashboards made by others, too detailed to keep here -
Node Exporter Full (the server) and PostgreSQL Exporter Quickstart. From
the folder, on any machine with `curl` (they're downloaded from
grafana.com, into `grafana/dashboards/community/`, which git ignores):

```sh
scripts/fetch-community-dashboards.sh
```

Grafana picks them up within a minute; their data source is a dropdown at
the top, Prometheus.

### 4. Alert emails

Grafana sends them through Resend's SMTP server, like the api's email:

1. In Resend: API Keys > Create, with sending access only - for your
   verified domain if you have one.
2. In `.env`: `SMTP_ENABLED=true`, `SMTP_PASSWORD` the key, `SMTP_FROM` an
   address on your verified domain (`alerts@mail.chux.dev`), `ALERT_EMAIL`
   where they go.
3. Restart the stack. Then in Grafana, Alerting > Contact points > email >
   Test.

No domain verified in Resend yet? It still sends, from
`onboarding@resend.dev` and only to the address your Resend account is
registered with: `SMTP_FROM=onboarding@resend.dev`, `ALERT_EMAIL` that
address. Switch `SMTP_FROM` once the domain is verified (the main README's
going-live item 2, which the api's own email needs anyway).

### 5. Who watches the watchers: healthchecks.io and UptimeRobot

Three checks that live outside both your network and the server, so they
still work when either is down. All free.

- **The watchdog** ([healthchecks.io](https://healthchecks.io)): a check
  with period 5 minutes, grace 10. Its ping URL goes in `.env` as
  `WATCHDOG_URL`; restart the stack. Grafana's always-firing Watchdog alert
  pings it every 5 minutes, so the pings stopping means the home stack
  (or its internet, or its alerting) is down.
- **Backups** (healthchecks.io): a check with period 1 day, grace 2 hours.
  Its ping URL goes in the server's `.env` (step 6) as `BACKUP_PING_URL`.
- **The api from outside** ([UptimeRobot](https://uptimerobot.com)): an
  HTTP monitor on `https://api.chux.dev/health` every 5 minutes, with SSL
  expiry notifications on. Grafana can't tell you the api is unreachable
  when it's the server's network that's down.

### 6. Turn it on on the server

1. Optional: resize the VM to 1 GB for the headroom monitoring takes (see
   "What it costs"; at your provider, CPU and RAM only if it offers that,
   so you can go back): usually a reboot - do it between games.
2. Add to the server's `.env` (`scripts/secrets.sh edit <server>`):
   ```sh
   COMPOSE_PROFILES=monitoring     # with bots: COMPOSE_PROFILES=bots,monitoring
   MONITORING_HOST=10.88.0.2
   OTEL_EXPORTER_OTLP_ENDPOINT=http://alloy:4318
   LOG_FORMAT=json
   BACKUP_PING_URL=https://hc-ping.com/<uuid>
   ```
3. `scripts/deploy.sh deploy@<server>`.

Within a minute, Grafana's `cchess overview` fills in.

## Going live

Moving monitoring from a test server to the production VM, in order. The
tunnel joins home to one server at a time: once it points at the VM, the
test server stops reporting.

**The VM:**

- [ ] A key pair of its own (step 1) - not the test server's.
- [ ] Its end of the tunnel (step 2), with that private key and home's
      public key; UDP 51820 open in ufw, and in your provider's cloud
      firewall if you use one.
- [ ] Optional: a reserved (static) IP from your provider, so the address
      home dials stays the same if the VM is ever rebuilt.
- [ ] Optional: the 1 GB size, for the headroom monitoring takes (see "What
      it costs").

**Home:**

- [ ] In `wireguard/wg0.conf`: `PublicKey` the VM's, `Endpoint` its
      public IP (or reserved IP) and `:51820`.
- [ ] The whole stack restarted (`docker compose up -d`, or restarting the
      app), so every container comes back on the new tunnel.
- [ ] `GRAFANA_URL` is the address you open Grafana at, for the links in
      alert emails.
- [ ] Alert emails from your own domain, once it's verified in Resend (the
      main README's going-live item 2): a key for that domain as
      `SMTP_PASSWORD`, `SMTP_FROM` an address on it - not
      `onboarding@resend.dev` (step 4) - and `ALERT_EMAIL` any address you
      like.

**The VM's settings and deploy:**

- [ ] Its `.env` has step 6's lines, `BACKUP_PING_URL` included
      (`scripts/secrets.sh edit <server>`).
- [ ] `scripts/deploy.sh deploy@<server>`.

**Checks:**

- [ ] Home's `wireguard` container is healthy; on the VM, `sudo wg
      show` has a recent handshake and `curl -s
      http://10.88.0.2:9090/-/ready` answers.
- [ ] `cchess overview` fills in, its server panels under the VM's
      domain; a game played shows up in the game panels, and as a
      `ws game:move` trace.
- [ ] Alerting > Alert rules: Watchdog firing, the rest normal; and
      healthchecks.io's watchdog check getting its pings.
- [ ] Alert emails: Contact points > email > Test arrives (step 4).
- [ ] The morning after: healthchecks.io's backup check has its first ping.
- [ ] UptimeRobot's monitor on `https://<domain>/health` is up, with SSL
      expiry notifications on (step 5).

## Learning Grafana with it

A path through it, each step on data you already have:

1. **Explore > Prometheus.** Type a metric's name - `cchess_moves_total` -
   then make it a rate: `sum(rate(cchess_moves_total[5m])) * 60` is moves a
   minute. `histogram_quantile(0.95, sum by (le)
   (rate(cchess_move_duration_seconds_bucket[5m])))` is the move time 1 in
   20 moves is slower than. The metrics browser lists them all;
   cchess-be's `docs/observability.md` says what each of its own is.
2. **Explore > Loki.** `{service="api"}` is the api's log; `{service="api"}
   | json | level="error"` its errors; `| json | context="GamesService"`
   one part of it. `sum by (level) (count_over_time({service="api"} | json
   [5m]))` turns lines into a graph.
3. **Explore > Tempo.** Search, or TraceQL: `{name="ws game:move" &&
   duration > 50ms}` finds slow moves; open one to see where the time went.
   From a span, "Logs for this span" opens Loki around it.
4. **A panel of your own:** on the dashboard, Edit > Add > Visualization,
   from any query above. Save, then Export > Export as JSON into
   `grafana/dashboards/` to keep it (the file wins over Grafana's copy on a
   restart).
5. **Someone else's dashboard:** Node Exporter Full, fetched in step 3,
   is everything about the server in detail; any other from
   grafana.com/grafana/dashboards is Dashboards > New > Import, by its ID,
   with the Prometheus data source.
6. **An alert of your own:** Alerting > Alert rules > New, from a query;
   then copy it into `grafana/provisioning/alerting/rules.yaml` (Export
   gives the YAML) to keep it.

## Troubleshooting

**The `wireguard` container is unhealthy** (no handshake): on the server,
`sudo wg show` - a recent "latest handshake" means the tunnel's up, and the
problem is past it. Otherwise check the keys are crossed (each end has its
own private key and the other's public key), the server's IP in home's
`wg0.conf`, and UDP 51820 open on the server (`sudo ufw status`, and
your provider's firewall if you use one). `docker logs` on the container
says what it tried.

**The server is a VM on the same machine as this stack** (a stand-in for
the production VM, say): a host often can't reach a VM whose network card
is attached straight to its own port - `ping` from the host fails while the
rest of the network reaches the VM - so the tunnel never comes up. Attach
the VM to a bridge on the host instead; `Endpoint` in home's `wg0.conf` is
then the VM's address on your network.

**The tunnel's up but nothing arrives:** _server_ - `docker compose logs
alloy` says what it can't send, and where. From the server itself,
`curl -s http://10.88.0.2:9090/-/ready` should say Prometheus is ready.

**Everything at home stopped answering after the `wireguard` container
restarted:** the other containers share its network, and lose it when it
restarts by itself. `docker compose up -d` (or restarting the app), which
restarts them with it.

**`cchess socket events` is empty, or counts too few, just after the
stack restarts:** Tempo makes those counts from the traces, and an event's
count first appears at the number seen so far, with nothing before it for
Prometheus's `rate()` to measure from. From the next events on they count;
Tempo then keeps them a week past the last event, so quiet spells don't
start them over.

**After an outage at home:** the server's Alloy keeps the metrics it
couldn't send for up to 8 hours and sends them once the tunnel's back; logs
are retried for a few hours; traces from the gap are lost.

**Memory by container is empty:** check cAdvisor sees the containers -
`container_memory_working_set_bytes{job="cadvisor"}` in Explore should
have a `name` label for each. It needs compose.yaml's `cgroup: host` and
the `/var/lib/docker` mount for that (Docker's classic image store, as
provision/cloud-init.yaml sets it), and doesn't work on Docker Desktop.

## Security

- Nothing here is open to the internet: Grafana and Prometheus are
  published on your network only, and the home machine opens no port - home
  dials out to the server.
- The server reaches only Prometheus's, Loki's and Tempo's receiving ports
  through the tunnel (`wg0.conf`'s `PostUp`): not Grafana, not the home
  machine itself, not
  the rest of your network.
- Alloy on the server mounts the Docker socket, read-only as a file but
  not as an API: it can do anything Docker can. It needs it for the
  containers' logs and memory. Nothing outside the server reaches Alloy.
- Traces carry the player's user ID on socket events (`enduser.id`), and
  query statements without their values; logs are what the api logs. All of
  it stays at home.

## Files

| File | What it is |
|---|---|
| `compose.yaml` | The stack: `wireguard`, `prometheus`, `loki`, `tempo`, `grafana`, sharing the `wireguard` container's network |
| `.env.example` | Its settings, for `.env` |
| `wireguard/wg0.conf.example` | The home end of the tunnel, for `wg0.conf` |
| `prometheus/`, `loki/`, `tempo/` | Each one's config: retention, ports, storage |
| `grafana/provisioning/` | Data sources, alert rules, contact points, the dashboard folder |
| `grafana/dashboards/` | The dashboards, as JSON (and `community/`, fetched, not kept here) |
| `scripts/fetch-community-dashboards.sh` | Downloads the two community dashboards |
| `../alloy/config.alloy` | The server's side: what's collected and where it goes |
