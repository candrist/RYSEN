#!/bin/bash
#
###############################################################################
#   Copyright (C) 2020 Simon Adlem, G7RZU <g7rzu@gb7fr.org.uk>
#   Further Developed (C) 2026 by Shane Daley, M0VUB <shane@freestar.network>
#   This program is free software; you can redistribute it and/or modify
#   it under the terms of the GNU General Public License as published by
#   the Free Software Foundation; either version 3 of the License, or
#   (at your option) any later version.
#
#   This program is distributed in the hope that it will be useful,
#   but WITHOUT ANY WARRANTY; without even the implied warranty of
#   MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
#   GNU General Public License for more details.
#
#   You should have received a copy of the GNU General Public License
#   along with this program; if not, write to the Free Software Foundation,
#   Inc., 51 Franklin Street, Fifth Floor, Boston, MA 02110-1301  USA
###############################################################################

set -euo pipefail
umask 027

RYSEN_REPO_BASE="https://raw.githubusercontent.com/ShaYmez/RYSEN/refs/heads/master"
MONITOR_REPO_BASE="https://raw.githubusercontent.com/ShaYmez/RYSEN-MONITOR/refs/heads/master"

if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
    echo "This installer must be run as root."
    exit 1
fi

for path in /etc/rysen/rysen.cfg /etc/rysen/rules.py /etc/rysen/ipsc-proxy.cfg \
    /etc/rysen/proxy.cfg /etc/rysen/fdmr-mon.cfg /etc/rysen/mysql \
    /etc/rysen/docker-compose.yml /etc/rysen/docker-compose.yaml \
    /etc/rysen/compose.yml /etc/rysen/compose.yaml /etc/rysen/dashboard /etc/rysen/npm; do
    if [[ -e "$path" || -L "$path" ]]; then
        echo "Existing installation found at $path; refusing to overwrite it."
        echo "For upgrades, follow doc/install.md instead."
        exit 1
    fi
done

. /etc/os-release
case "$ID" in
    debian|raspbian) DOCKER_DISTRO=debian ;;
    ubuntu) DOCKER_DISTRO=ubuntu ;;
    *)
        echo "Unsupported distribution: $ID. Use the manual Docker installation instructions."
        exit 1
        ;;
esac

echo "RYSEN Master+ full-stack Docker installer..."
echo "Installing Docker Community Edition and Compose V2 plugin..."
apt-get -y remove docker docker-engine docker.io || true
apt-get -y update
apt-get -y install ca-certificates curl gnupg openssl

install -m 0755 -d /etc/apt/keyrings
curl -fsSL "https://download.docker.com/linux/${DOCKER_DISTRO}/gpg" -o /etc/apt/keyrings/docker.asc
chmod a+r /etc/apt/keyrings/docker.asc
echo \
    "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/${DOCKER_DISTRO} \
    ${VERSION_CODENAME} stable" \
    > /etc/apt/sources.list.d/docker.list

apt-get -y update
apt-get -y install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin

echo "Configure and restart Docker..."
mkdir -p /etc/docker
cat <<'EOF' > /etc/docker/daemon.json
{
    "userland-proxy": false,
    "log-driver": "json-file",
    "log-opts": {
        "max-size": "10m",
        "max-file": "3"
    }
}
EOF
systemctl enable docker
systemctl restart docker

echo "Create configuration and log directories..."
mkdir -p /etc/rysen/acme.sh /etc/rysen/certs /etc/rysen/json /etc/rysen/mysql
mkdir -p /etc/rysen/dashboard /etc/rysen/dashboard/sessions /etc/rysen/npm/data /etc/rysen/npm/letsencrypt
mkdir -p /var/log/rysen /var/log/rysen-monitor /var/log/rysen-dashboard
touch /var/log/rysen/rysen.log /var/log/rysen-monitor/fdmr-mon.log

echo "Download RYSEN, proxy and monitor configurations..."
curl -fsSL "${RYSEN_REPO_BASE}/docker-configs/config/rysen.cfg" -o /etc/rysen/rysen.cfg
curl -fsSL "${RYSEN_REPO_BASE}/docker-configs/config/rules.py" -o /etc/rysen/rules.py
curl -fsSL "${RYSEN_REPO_BASE}/docker-configs/config/ipsc-proxy-SAMPLE.cfg" -o /etc/rysen/ipsc-proxy.cfg
curl -fsSL "${RYSEN_REPO_BASE}/docker-configs/config/proxy-SAMPLE.cfg" -o /etc/rysen/proxy.cfg
curl -fsSL "${MONITOR_REPO_BASE}/fdmr-mon_SAMPLE.cfg" -o /etc/rysen/fdmr-mon.cfg
curl -fsSL "${RYSEN_REPO_BASE}/docker-configs/docker-compose-stack.yml" -o /etc/rysen/docker-compose.yml

echo "Download dashboard build files..."
for file in Dockerfile apache.conf php.ini .dockerignore; do
    curl -fsSL "${RYSEN_REPO_BASE}/docker-configs/dashboard/${file}" -o "/etc/rysen/dashboard/${file}"
done

echo "Generate and align selfcare database credentials..."
DB_ROOT_PASSWORD=$(openssl rand -hex 24)
DB_SELFCARE_PASSWORD=$(openssl rand -hex 24)
sed -i \
    -e "s/CHANGE_ME_ROOT/${DB_ROOT_PASSWORD}/g" \
    -e "s/CHANGE_ME_SELFCARE/${DB_SELFCARE_PASSWORD}/g" \
    /etc/rysen/docker-compose.yml
sed -i '/^\[SELF SERVICE\]/,/^\[/ {
    s/^ENABLED:.*/ENABLED: True/
    s/^DB_HOST:.*/DB_HOST: mariadb/
    s/^DB_PORT:.*/DB_PORT: 3306/
    s/^DB_USER:.*/DB_USER: selfcare/
    s/^DB_NAME:.*/DB_NAME: selfcare/
}' /etc/rysen/rysen.cfg
sed -i "s/^DB_PASS:.*/DB_PASS: ${DB_SELFCARE_PASSWORD}/" /etc/rysen/rysen.cfg
sed -i \
    -e 's/^USE_SELFSERVICE =.*/USE_SELFSERVICE = True/' \
    -e 's/^SERVER =.*/SERVER = mariadb/' \
    -e 's/^USERNAME =.*/USERNAME = selfcare/' \
    -e "s/^PASSWORD =.*/PASSWORD = ${DB_SELFCARE_PASSWORD}/" \
    -e 's/^DB_NAME =.*/DB_NAME = selfcare/' \
    /etc/rysen/proxy.cfg
sed -i \
    -e 's/^DB_SERVER =.*/DB_SERVER = mariadb/' \
    -e 's/^DB_USERNAME =.*/DB_USERNAME = selfcare/' \
    -e "s/^DB_PASSWORD =.*/DB_PASSWORD = ${DB_SELFCARE_PASSWORD}/" \
    -e 's/^DB_NAME =.*/DB_NAME = selfcare/' \
    -e 's/^FDMR_IP =.*/FDMR_IP = rysen/' \
    -e 's/^SUBSCRIBER_FILE =.*/SUBSCRIBER_FILE = subscriber_ids.json/' \
    -e 's|^PEER_URL =.*|PEER_URL = https://radioid.net/static/rptrs.json|' \
    -e 's|^SUBSCRIBER_URL =.*|SUBSCRIBER_URL = https://radioid.net/static/users.json|' \
    -e 's|^TGID_URL =.*|TGID_URL = https://api.freestar.network/v1/talkgroup_ids.json|' \
    /etc/rysen/fdmr-mon.cfg
unset DB_ROOT_PASSWORD DB_SELFCARE_PASSWORD

# These file bind mounts must exist before Compose creates the monitor.
echo "Download shared alias files..."
curl -fsSL https://radioid.net/static/rptrs.json -o /etc/rysen/json/peer_ids.json
curl -fsSL https://radioid.net/static/users.json -o /etc/rysen/json/subscriber_ids.json
curl -fsSL https://api.freestar.network/v1/talkgroup_ids.json -o /etc/rysen/json/talkgroup_ids.json

chmod 755 /etc/rysen
chmod -R 750 /etc/rysen/acme.sh /etc/rysen/certs /etc/rysen/json /etc/rysen/mysql
chmod 640 /etc/rysen/*.cfg /etc/rysen/rules.py /etc/rysen/docker-compose.yml
chmod 750 /etc/rysen/dashboard
chmod 640 /etc/rysen/dashboard/Dockerfile /etc/rysen/dashboard/apache.conf /etc/rysen/dashboard/php.ini /etc/rysen/dashboard/.dockerignore
chown -R 54000:54000 /etc/rysen
chmod -R 755 /var/log/rysen /var/log/rysen-monitor
chown -R 54000:54000 /var/log/rysen /var/log/rysen-monitor

echo "Set dashboard and NPM storage permissions..."
install -d -o 33 -g 33 -m 700 /etc/rysen/dashboard/sessions
install -d -o 33 -g 33 -m 750 /var/log/rysen-dashboard
chown -R root:root /etc/rysen/npm
chmod 750 /etc/rysen/npm
chmod 700 /etc/rysen/npm/data /etc/rysen/npm/letsencrypt

echo "Tune network stack..."
cat <<'EOF' > /etc/sysctl.d/99-rysen.conf
net.core.rmem_default=134217728
net.core.rmem_max=134217728
net.core.wmem_max=134217728
net.core.netdev_max_backlog=250000
net.netfilter.nf_conntrack_udp_timeout=15
net.netfilter.nf_conntrack_udp_timeout_stream=35
EOF
sysctl --system

cd /etc/rysen
docker compose -f docker-compose.yml config --quiet
echo "Pull full-stack images..."
docker compose -f docker-compose.yml pull rysen ipsc-proxy proxy mariadb monitor npm
echo "Build PHP dashboard..."
docker compose -f docker-compose.yml build dashboard
echo "Initialize MariaDB..."
docker compose -f docker-compose.yml up -d mariadb
DB_READY=false
for ((attempt = 0; attempt < 120; attempt++)); do
    if docker compose -f docker-compose.yml exec -T mariadb sh -c \
        'mariadb --host=127.0.0.1 --port=3306 --user="$MYSQL_USER" --password="$MYSQL_PASSWORD" --database="$MYSQL_DATABASE" --execute="SELECT 1"' \
        >/dev/null 2>&1; then
        DB_READY=true
        break
    fi
    sleep 2
done
if [[ "$DB_READY" != true ]]; then
    echo "MariaDB did not become ready within 240 seconds."
    docker compose -f docker-compose.yml logs --tail=100 mariadb
    exit 1
fi

echo "Initialize selfcare and monitor database tables..."
docker compose -f docker-compose.yml run --rm --no-deps -T --entrypoint python monitor mon_db.py --create
# The monitor schema command logs SQL errors without returning a failing status.
if ! docker compose -f docker-compose.yml exec -T mariadb sh -c \
    'mariadb --host=127.0.0.1 --port=3306 --user="$MYSQL_USER" --password="$MYSQL_PASSWORD" --database="$MYSQL_DATABASE" --execute="SELECT int_id, dmr_id, callsign, host, options, opt_rcvd, mode, logged_in, modified, psswd, last_seen FROM Clients LIMIT 0"'; then
    echo "Selfcare schema initialization failed; not starting RYSEN or proxies." >&2
    exit 1
fi

echo "Start RYSEN, monitor, proxies, dashboard and Nginx Proxy Manager..."
docker compose -f docker-compose.yml up -d --wait --wait-timeout 120 rysen ipsc-proxy proxy mariadb monitor dashboard npm
docker compose -f docker-compose.yml ps

echo "Setup complete! Installed compose file: /etc/rysen/docker-compose.yml"
echo "Selfcare is enabled; generated database credentials are stored in the configuration files."
echo "Dashboard HTTPS: configure your domain in Nginx Proxy Manager; see doc/install.md."
echo "NPM admin: localhost TCP 81 (use an SSH tunnel). Public web ports: TCP 80 and 443."
echo "Proxy your domain to dashboard:80 and /wss/ to monitor:9000 with WebSocket support."
echo "Open inbound UDP 62031 for hotspots and UDP 56002 for IPSC on the host firewall."
echo "CPS: Master UDP 56002, IPSC auth on, key must match AUTH_KEY in rysen.cfg [IPSC]."
echo "Hytera is optional and requires a source checkout; see doc/hytera.md."
echo "To update: cd /etc/rysen && docker compose -f docker-compose.yml pull --ignore-buildable && docker compose -f docker-compose.yml build --pull dashboard && docker compose -f docker-compose.yml up -d"
echo "Check out docs @ https://github.com/ShaYmez/RYSEN for extra functionality."
