# The current recommended way of installing RYSEN Master+ is in Docker

Docker is the fastest way to having a running system, complete with proxy and echo, ready to serve repeaters and hotspots. The Docker image can be run on any system that can run Linux docker containers. Tested hosts are Debian 10 or newer, Pi OS, and recent Ubuntu.

Not convinced? Read [why-docker.md](why-docker.md)

# Quick Start

For a one-shot install on a Debian or Debian-based system, paste this into the terminal of a running debian-like Linux system. This will install RYSEN Master+ only. For the RYSEN Master+ Suite scroll down to the bottom.

*Important!*
Must be root for this install to work correctly.

`curl https://raw.githubusercontent.com/ShaYmez/RYSEN/refs/heads/master/docker-configs/docker-compose_install.sh | bash`

This works on Debian 10, 11, 12, PiOs (Raspbian) and recent Ubuntu systems, on other flavours, you may need to follow the process below.

The installer uses Docker Compose V2 (`docker compose`). On **master** the installer pulls **`shaymez/rysen:latest`** and satellite proxy images from Docker Hub.

RYSEN reports its version automatically at startup (`--version`, container logs, monitor dashboard, and verified-server listings). No extra operator configuration is required.

The rest of this page details the manual install process.

## Prerequisites

Firstly, you need a system running docker with the Compose V2 plugin. Follow the instructions for your distro [here](https://docs.docker.com/engine/install/debian/).

Install the recommended packages:

`apt-get install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin`

A change needs to be made to the docker config for openbridge to work correctly:

`echo '{ "userland-proxy": false}' > /etc/docker/daemon.json`

`systemctl restart docker`

## Grab and edit the config file

Get the file: [rysen.cfg](https://github.com/ShaYmez/RYSEN/blob/master/docker-configs/config/rysen.cfg)

`mkdir /etc/rysen`

place the rysen.cfg file in this directory.

For IPSC, the docker install starts **rysen** and **ipsc-proxy** (public UDP **56002** CPS Master port; backends `IPSC-0`…`IPSC-199` on `56003`–`56202`). Enable IPSC auth in CPS and match `AUTH_KEY` in `rysen.cfg`. IPSC repeater selfcare and the dashboard require [RYSEN-MONITOR](https://github.com/ShaYmez/RYSEN-MONITOR) (v1.5.0+) and MariaDB — see [selfcare.md](selfcare.md); minimal compose here is RYSEN + proxy only. See [ipsc.md](ipsc.md), [ipsc-roadmap.md](ipsc-roadmap.md), [IPSC-SAMPLE.cfg](../docker-configs/config/IPSC-SAMPLE.cfg), and [ipsc-proxy-SAMPLE.cfg](../docker-configs/config/ipsc-proxy-SAMPLE.cfg).

Hytera uses the same master image. The proxy image is `shaymez/rysen-sp-hyt:latest` from [RYSEN-SP-HYT](https://github.com/ShaYmez/RYSEN-SP-HYT), synced from this repo — see [satellite-proxy-repos.md](satellite-proxy-repos.md). A source checkout can also build the local image `rysen-hytera-proxy:1.6.6` with `docker compose --profile hytera -f docker-configs/docker-compose-stack.yml`. Public ports are `50000`/`50001`/`50002`. See [hytera.md](hytera.md) and [hytera-proxy-SAMPLE.cfg](../hytera-proxy-SAMPLE.cfg).

## Make rules file

`echo "BRIDGES = {'9990': [{'SYSTEM': 'ECHO', 'TS': 2, 'TGID': 9990, 'ACTIVE': True, 'TIMEOUT': 2, 'TO_TYPE': 'NONE', 'ON': [], 'OFF': [], 'RESET': []},]}" > /etc/rysen/rules.py`

## Make JSON directory

`mkdir -p /etc/rysen/json`

## Make sure docker container can access config and rules ##

`chmod 755 /etc/rysen -R`

## create /etc/rysen/docker-compose.yml

Download the file here: [docker-compose.yml](https://github.com/ShaYmez/RYSEN/raw/master/docker-configs/docker-compose.yml)

## Add network tuning

Create `/etc/sysctl.d/99-rysen.conf` with:

```
net.core.rmem_default=134217728
net.core.rmem_max=134217728
net.core.wmem_max=134217728
net.core.netdev_max_backlog=250000
net.netfilter.nf_conntrack_udp_timeout=15
net.netfilter.nf_conntrack_udp_timeout_stream=35
```

Run command:

`sysctl --system`

## Run RYSEN Master+

`cd /etc/rysen`

`docker compose pull rysen ipsc-proxy`

`docker compose up rysen`

Once you are sure it has run correctly, you can restart in the background

`docker compose up -d rysen`

Optional hotspot proxy (not required for IPSC):

`docker compose --profile hotspot up -d`

## Stop docker container

`docker compose down`

## Full stack (test / production VM with dashboard + MariaDB)

For a **fresh installation**, run as root:

```bash
curl -fsSL https://raw.githubusercontent.com/ShaYmez/RYSEN/refs/heads/master/docker-configs/docker-compose_full_install.sh | bash
```

The [full-stack installer](../docker-configs/docker-compose_full_install.sh) installs Docker and starts `rysen`, `ipsc-proxy`, the hotspot selfcare `proxy`, `mariadb`, `monitor`, the PHP/Apache `dashboard`, and Nginx Proxy Manager (`npm`). It downloads the stack template as **`/etc/rysen/docker-compose.yml`** and dashboard build files into **`/etc/rysen/dashboard`**, prepares monitor configuration and shared alias files, generates database passwords, enables selfcare, and aligns credentials across all services. It builds the dashboard image, waits for MariaDB initialization, runs the monitor's schema creation command, and verifies the `Clients` table before starting the remaining services. Configuration files containing credentials are not world-readable.

The installer refuses to overwrite an existing configuration, compose file, or MariaDB data directory. Use the manual upgrade steps below for an existing installation. It configures and restarts the host Docker daemon, just like the minimal installer. Hytera remains optional and requires a source checkout.

Allow inbound TCP **80/443** for the dashboard and certificate issuance, plus UDP **62031** for hotspots and **56002** for IPSC as needed. Ports 80/443 must not already be occupied by another web server. TCP **9000** remains the monitor WebSocket endpoint, not the dashboard website; the new dashboard connects through NPM at `/wss/`. Keep MariaDB TCP **8306** restricted to trusted hosts. NPM's admin port **81** is bound only to `127.0.0.1`.

Template: [docker-compose-stack.yml](../docker-configs/docker-compose-stack.yml). When upgrading, **keep your existing** compose credentials, `rysen.cfg`, `ipsc-proxy.cfg`, `proxy.cfg`, MariaDB data under `/etc/rysen/mysql`, and monitor config; do not replace a working compose file with unresolved `CHANGE_ME_*` placeholders.

### Configure the dashboard domain

The installer starts both web containers, but the domain and certificate must be configured in NPM:

1. Point your domain's DNS record at the VPS. Configure an AAAA record only if IPv6 also reaches this server.
2. Open an SSH tunnel from your computer:

   ```bash
   ssh -L 8181:127.0.0.1:81 root@YOUR_SERVER
   ```

3. Open `http://localhost:8181` and complete NPM's initial administrator setup.
4. Add a **Proxy Host** for your domain: scheme **http**, forwarding hostname **dashboard**, port **80**. Enable **Websockets Support**. Do not enable **Cache Assets** for the selfcare website.
5. Add a **Custom Location** `/wss/`: scheme **http**, forwarding hostname **monitor**, port **9000**. In that location's advanced configuration, set:

   ```nginx
   proxy_read_timeout 3600s;
   ```

   Keep Websockets Support enabled on the Proxy Host; NPM also applies it to custom locations.
6. On the **SSL** tab, request a Let's Encrypt certificate and enable **Force SSL**. Visit `https://YOUR_DOMAIN/` and confirm the dashboard shows live data and selfcare login works.

The PHP image reads `/etc/rysen/fdmr-mon.cfg` using its existing `[SELF SERVICE]` credentials and reaches **`mariadb:3306`** on the compose network. Apache's `www-data` account belongs to group **54000**, allowing it to read the installer's group-readable configuration files without making passwords public. Only the two required configuration files are bind-mounted read-only; the database files are not exposed to the web container.

NPM stores its own settings in SQLite, not the selfcare database. Host bind mounts persist its settings under `/etc/rysen/npm/data`, certificates under `/etc/rysen/npm/letsencrypt`, PHP sessions under `/etc/rysen/dashboard/sessions`, and dashboard security logs under `/var/log/rysen-dashboard`. Back up these directories when upgrading. Session and log directories are owned by PHP's `www-data` user (UID/GID **33**); NPM storage starts root-owned with mode **700**. Missing storage directories fail explicitly rather than being silently created with incorrect permissions.

The [dashboard image](../docker-configs/dashboard/Dockerfile) packages RYSEN-MONITOR revision [`5c4832d0f15bafb8b8608b848622c8052b702339`](https://github.com/ShaYmez/RYSEN-MONITOR/tree/5c4832d0f15bafb8b8608b848622c8052b702339), verifies the source archive checksum, and changes only the browser WebSocket URL from direct `:9000` access to same-origin `/wss/`. Source remains PHP/JavaScript inside the image, with upstream licensing notices under `/usr/local/share/doc/rysen-dashboard`. A dashboard source upgrade requires updating the revision and checksum in the Dockerfile and rebuilding; pulling the monitor image alone does not update the website. Build context is `dashboard`; its `.dockerignore` allows only the build files, excluding session data, logs and credentials.

### Add the dashboard to an existing installation

Do not rerun the fresh-install script. As root:

```bash
cd /etc/rysen
cp -p docker-compose.yml docker-compose.yml.before-dashboard
install -d -m 750 /etc/rysen/dashboard
install -d -o 33 -g 33 -m 700 /etc/rysen/dashboard/sessions
install -d -o 33 -g 33 -m 750 /var/log/rysen-dashboard
install -d -m 750 /etc/rysen/npm
install -d -m 700 /etc/rysen/npm/data /etc/rysen/npm/letsencrypt
for file in Dockerfile apache.conf php.ini .dockerignore; do
  curl -fsSL "https://raw.githubusercontent.com/ShaYmez/RYSEN/refs/heads/master/docker-configs/dashboard/${file}" \
    -o "/etc/rysen/dashboard/${file}"
done
```

Merge the template's **`dashboard` and `npm` service blocks** into your existing compose file. Preserve all existing services, credentials and networks; the new services use `app_net` addresses `172.16.238.13` and `172.16.238.14`, which must be free. No new top-level named volumes are required. The directory-creation commands above are for first-time dashboard/NPM setup; if these directories already contain data, preserve their existing ownership and back them up before changing anything.

In `/etc/rysen/fdmr-mon.cfg`, check `[SELF SERVICE]` has `DB_SERVER = mariadb` and `DB_PORT = 3306`; leave the working database user, password and name unchanged. Make the two mounted configuration files readable by the dashboard group, then validate and start:

```bash
chgrp 54000 /etc/rysen/fdmr-mon.cfg /etc/rysen/rysen.cfg
chmod 640 /etc/rysen/fdmr-mon.cfg /etc/rysen/rysen.cfg
docker compose -f docker-compose.yml config --quiet &&
  docker compose -f docker-compose.yml pull npm &&
  docker compose -f docker-compose.yml build dashboard &&
  docker compose -f docker-compose.yml up -d --wait --wait-timeout 120 dashboard npm
```

Then configure your domain in NPM as above. The dashboard has no published host port of its own; the public website is served by NPM on **443**. For optional FreeSTAR API integration, also bind-mount an existing `/etc/rysen/systemx-network.ini` read-only at the same path in `dashboard`; keep server-held credentials outside the document root.

### Repair a missing selfcare schema

If an older installer created the `selfcare` database but logs report `Table 'selfcare.Clients' doesn't exist`, initialize the tables using the installed monitor image:

```bash
cd /etc/rysen
docker compose -f docker-compose.yml run --rm --no-deps -T --entrypoint python monitor mon_db.py --create
docker compose -f docker-compose.yml exec -T mariadb sh -c \
  'mariadb --host=127.0.0.1 --port=3306 --user="$MYSQL_USER" --password="$MYSQL_PASSWORD" --database="$MYSQL_DATABASE" --execute="SELECT int_id, dmr_id, callsign, host, options, opt_rcvd, mode, logged_in, modified, psswd, last_seen FROM Clients LIMIT 0"' &&
  docker compose -f docker-compose.yml restart rysen proxy monitor
```

Only restart after the table check succeeds; the monitor schema command can log SQL errors without a failing exit status. It uses `CREATE TABLE IF NOT EXISTS`, preserving existing tables and data. Do not delete `/etc/rysen/mysql` or rerun the fresh-install script.

Satellite images (pulled, not built locally):

- `shaymez/rysen-sp-ipsc:latest` — config mount `/opt/rysen-sp-ipsc/ipsc-proxy.cfg`
- `shaymez/rysen-sp-selfcare:latest` — config mount `/opt/rysen-sp-selfcare/proxy.cfg`

## Selfcare database credentials (full stack)

The production stack template ([docker-compose-stack.yml](../docker-configs/docker-compose-stack.yml)) ships with **`CHANGE_ME_*` placeholders** for MariaDB. The full-stack installer replaces these and aligns credentials during a fresh install. When using the template manually or changing passwords later, you must keep the values aligned yourself; there is no ongoing automatic sync from `rysen.cfg`.

### Where credentials live

| File | Read by | Relevant keys |
|------|---------|---------------|
| `/etc/rysen/rysen.cfg` `[SELF SERVICE]` | **rysen** (IPSC repeater selfcare) | `DB_HOST`, `DB_PORT`, `DB_USER`, `DB_PASS`, `DB_NAME`, `ENABLED` |
| `/etc/rysen/proxy.cfg` `[SELF SERVICE]` | **proxy** (hotspot selfcare) | `server`, `port`, `username`, `password`, `db_name`, `use_selfservice` |
| `/etc/rysen/fdmr-mon.cfg` `[SELF SERVICE]` | **monitor** | `DB_SERVER`, `DB_PORT`, `DB_USERNAME`, `DB_PASSWORD`, `DB_NAME` |
| `/etc/rysen/docker-compose.yml` | **mariadb** + **proxy** containers | `MYSQL_*` and `DB_*` environment variables |

On the compose network, `DB_HOST` / `server` should be **`mariadb`** (the compose service name), not `127.0.0.1`.

### Compose placeholders to edit

After copying the stack template to `/etc/rysen/docker-compose.yml`, set:

| Placeholder in compose | Set to |
|------------------------|--------|
| `CHANGE_ME_SELFCARE` | Same as `DB_PASS` in `rysen.cfg` and `password` in `proxy.cfg` (mariadb `MYSQL_PASSWORD` and proxy `DB_PASS`) |
| `CHANGE_ME_ROOT` | MariaDB root password used when `/etc/rysen/mysql` was first created |

Also confirm `MYSQL_DATABASE` / `MYSQL_USER` / `DB_NAME` / `DB_USER` match `DB_NAME` and `DB_USER` in `rysen.cfg` (default: `selfcare`).

### Enable selfcare

In `rysen.cfg`:

```
[SELF SERVICE]
ENABLED: True
```

In `proxy.cfg` (if using the selfcare hotspot proxy):

```
[SELF SERVICE]
USE_SELFSERVICE = True
```

### Existing MariaDB data

If `/etc/rysen/mysql` already exists from a prior install, the database users and passwords are **already defined** in that volume. Set compose env vars to those existing values — do not change `MYSQL_*` to something new unless you intend to re-init MariaDB (which would wipe selfcare data).

`MYSQL_ROOT_PASSWORD` only applies on **first** container init. On an existing volume it should still match the root password from the original install so the linuxserver MariaDB image behaves correctly.

### Upgrading the stack compose file

Downloading a fresh `docker-compose-stack.yml` **overwrites** `/etc/rysen/docker-compose.yml` and resets DB placeholders. Either:

1. Edit the placeholders again after download, or  
2. Copy your `mariadb` / `proxy` `environment:` block from the old compose file before replacing it.

This does **not** modify `rysen.cfg`, `proxy.cfg`, or `mysql/` — only the compose file.

## Update stack (master — pull all images)

Does **not** overwrite `/etc/rysen/*.cfg` or `mysql/`:

```bash
curl -fsSL https://raw.githubusercontent.com/ShaYmez/RYSEN/refs/heads/master/docker-configs/docker-compose-stack.yml \
  -o /etc/rysen/docker-compose.yml
# Re-apply DB credentials — see "Selfcare database credentials" above

cd /etc/rysen
docker compose down
docker compose pull
docker compose up -d
conntrack -F
docker compose ps
```

Remove stale images only (optional, does not touch `/etc/rysen`):

```bash
docker rmi rysen-local:latest 2>/dev/null || true
docker image prune -f
```

## Update rysen only (minimal compose — no monitor)

```bash
curl -fsSL https://raw.githubusercontent.com/ShaYmez/RYSEN/refs/heads/master/docker-configs/docker-compose.yml -o /etc/rysen/docker-compose.yml
cd /etc/rysen
docker compose pull rysen ipsc-proxy
docker compose up -d rysen ipsc-proxy
conntrack -F
```

If `ipsc-proxy` is missing from `docker compose config --services`, check for a stale `compose.yaml` in `/etc/rysen` that overrides `docker-compose.yml`.

## Restart the container (for example when config is changed)

`docker compose restart`

## After rysen is updated or restarted this may be required

`conntrack -F`

This flushes the connection tracking table for NAT. Without this, you might not see traffic for a while.

Common commands after config changes:

```bash
cd /etc/rysen
docker compose restart
conntrack -F
docker compose logs -f rysen
```

## Post-install

### RYSEN Master+ Suite (SystemX)

For the full SystemX suite with Whiptail menus and additional services, use the official installer: [RYSEN-Installer](https://github.com/shaymez/RYSEN-Installer)

Optional ops scripts are in the repo [scripts/](../scripts/) directory.

## Documentation

- [features.md](features.md) — feature catalog
- [architecture.md](architecture.md) — stack overview
- [options.md](options.md) — OPTIONS= syntax
- [selfcare.md](selfcare.md) — MariaDB selfcare
- [ipsc.md](ipsc.md) — Motorola IPSC
- [hytera.md](hytera.md) — native Hytera
- [unit-call.md](unit-call.md) — private unit calls
- [hotspot-proxy-v2.md](hotspot-proxy-v2.md) — hotspot proxy

*Credits:*
Simon G7RZU (original Docker installer),
Shane Daley M0VUB aka ShaYmez (RYSEN / SystemX — IPSC, selfcare, Docker stack, bridge routing, primary development since v1.3.9)
