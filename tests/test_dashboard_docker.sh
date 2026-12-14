#!/bin/bash
set -euo pipefail

TEST_DIR=$(mktemp -d)
PREFIX="rysen-dashboard-test-$(basename "$TEST_DIR")"
DB="${PREFIX}-db"
WEB="${PREFIX}-web"
NPM="${PREFIX}-npm"
cleanup() {
    docker rm -fv "$WEB" "$NPM" "$DB" >/dev/null 2>&1 || true
    docker network rm "$PREFIX" >/dev/null 2>&1 || true
    rm -rf "$TEST_DIR"
}
trap cleanup EXIT

mkdir -p "$TEST_DIR/runtime/sessions" "$TEST_DIR/runtime/logs" \
    "$TEST_DIR/runtime/npm-data" "$TEST_DIR/runtime/npm-certs"
docker run --rm -v "$TEST_DIR/runtime:/runtime" --entrypoint sh rysen-dashboard:1.6.6 -c '
    chown 33:33 /runtime/sessions /runtime/logs &&
    chmod 700 /runtime/sessions /runtime/npm-data /runtime/npm-certs &&
    chmod 750 /runtime/logs
'
docker network create "$PREFIX" >/dev/null
docker run -d --name "$DB" --network "$PREFIX" --network-alias mariadb \
    -e MARIADB_ROOT_PASSWORD=test-only \
    -e MARIADB_DATABASE=selfcare -e MARIADB_USER=selfcare \
    -e MARIADB_PASSWORD=test-only mariadb:11.4 >/dev/null
DB_READY=false
for ((attempt = 0; attempt < 120; attempt++)); do
    if docker exec "$DB" mariadb -uselfcare -ptest-only selfcare -e 'SELECT 1' >/dev/null 2>&1; then
        DB_READY=true
        break
    fi
    sleep 1
done
if [[ "$DB_READY" != true ]]; then
    docker logs "$DB"
    exit 1
fi

docker run -d --name "$WEB" --network "$PREFIX" --network-alias dashboard \
    -p 127.0.0.1::80 \
    -v "$TEST_DIR/runtime/sessions:/var/lib/php/sessions" \
    -v "$TEST_DIR/runtime/logs:/var/log/rysen" rysen-dashboard:1.6.6 >/dev/null
cat > "$TEST_DIR/fdmr-mon.cfg" <<'EOF'
[SELF SERVICE]
DB_SERVER = mariadb
DB_USERNAME = selfcare
DB_PASSWORD = test-only
DB_NAME = selfcare
DB_PORT = 3306
EOF
docker cp "$TEST_DIR/fdmr-mon.cfg" "$WEB:/etc/rysen/fdmr-mon.cfg"
docker exec "$WEB" sh -c 'chown 54000:54000 /etc/rysen/fdmr-mon.cfg && chmod 640 /etc/rysen/fdmr-mon.cfg'
URL="http://$(docker port "$WEB" 80/tcp)"
wait_for_dashboard() {
    for ((attempt = 0; attempt < 30; attempt++)); do
        if curl --fail --silent "$URL/index.php" > "$TEST_DIR/page"; then
            return 0
        fi
        sleep 1
    done
    docker logs "$WEB"
    return 1
}

wait_for_dashboard
curl --fail --silent --show-error -c "$TEST_DIR/cookies" "$URL/index.php" > "$TEST_DIR/page"
grep -q 'dashboard-pane' "$TEST_DIR/page"
curl --fail --silent --show-error "$URL/scripts/monitor.js" > "$TEST_DIR/monitor.js"
grep -Fq 'window.location.host + "/wss/"' "$TEST_DIR/monitor.js"
! grep -Fq 'window.location.hostname + ":9000"' "$TEST_DIR/monitor.js"
[[ "$(curl --silent --output /dev/null --write-out '%{http_code}' "$URL/config/branding.php")" == 403 ]]
[[ "$(curl --silent --output /dev/null --write-out '%{http_code}' "$URL/cache/")" == 403 ]]
docker exec --user www-data "$WEB" php -r '
    require "/var/www/html/ssconfunc.php";
    $db = connectDatabase();
    if ($db->query("SELECT 1")->fetch_row()[0] != 1) { exit(1); }
    logSecurityEvent("deployment_test");
'
docker exec "$WEB" grep -q deployment_test /var/log/rysen/security-audit.log
SESSION=$(awk '$6 == "PHPSESSID" { print $7 }' "$TEST_DIR/cookies")
[[ -n "$SESSION" ]]
docker restart "$WEB" >/dev/null
URL="http://$(docker port "$WEB" 80/tcp)"
wait_for_dashboard
curl --fail --silent --show-error -b "$TEST_DIR/cookies" -c "$TEST_DIR/cookies" "$URL/index.php" >/dev/null
[[ "$(awk '$6 == "PHPSESSID" { print $7 }' "$TEST_DIR/cookies")" == "$SESSION" ]]
docker exec "$WEB" grep -q deployment_test /var/log/rysen/security-audit.log
echo "PASS: dashboard HTTP/PHP, private paths, same-origin WebSocket URL, group-readable DB config, persistent sessions/logs"

docker run -d --name "$NPM" --network "$PREFIX" --network-alias monitor \
    -p 127.0.0.1::81 -p 127.0.0.1::80 \
    -e INITIAL_ADMIN_EMAIL=dashboard-test@example.invalid \
    -e INITIAL_ADMIN_PASSWORD=test-only-password \
    -v "$TEST_DIR/runtime/npm-data:/data" \
    -v "$TEST_DIR/runtime/npm-certs:/etc/letsencrypt" \
    jc21/nginx-proxy-manager:2.17.1 >/dev/null
ADMIN_URL="http://$(docker port "$NPM" 81/tcp)"
NPM_READY=false
for ((attempt = 0; attempt < 120; attempt++)); do
    if curl --fail --silent "$ADMIN_URL/" > "$TEST_DIR/admin" \
        && curl --fail --silent "$ADMIN_URL/api/" > "$TEST_DIR/api" \
        && docker exec "$NPM" test -s /data/database.sqlite; then
        NPM_READY=true
        break
    fi
    sleep 1
done
if [[ "$NPM_READY" != true ]]; then
    docker logs "$NPM"
    exit 1
fi
grep -qi 'html' "$TEST_DIR/admin"
docker exec "$NPM" test -s /data/database.sqlite
echo "PASS: NPM admin HTTP endpoint and independent SQLite storage"

TOKEN=$(curl --fail --silent --show-error -H 'Content-Type: application/json' \
    --data '{"identity":"dashboard-test@example.invalid","secret":"test-only-password"}' \
    "$ADMIN_URL/api/tokens" | docker exec -i "$NPM" node -e '
        let data = "";
        process.stdin.on("data", chunk => data += chunk);
        process.stdin.on("end", () => {
            const token = JSON.parse(data).token;
            if (!token) { process.exit(1); }
            process.stdout.write(token);
        });
    ')
curl --fail --silent --show-error -H 'Content-Type: application/json' \
    -H "Authorization: Bearer $TOKEN" \
    --data '{"domain_names":["dashboard.test"],"forward_scheme":"http","forward_host":"dashboard","forward_port":80,"allow_websocket_upgrade":true,"locations":[{"path":"/wss/","forward_scheme":"http","forward_host":"monitor","forward_port":9000,"advanced_config":"proxy_read_timeout 3600s;"}]}' \
    "$ADMIN_URL/api/nginx/proxy-hosts" > "$TEST_DIR/proxy-response"
PROXY_URL="http://$(docker port "$NPM" 80/tcp)"
PROXY_READY=false
for ((attempt = 0; attempt < 30; attempt++)); do
    if curl --fail --silent -H 'Host: dashboard.test' "$PROXY_URL/" > "$TEST_DIR/proxied-page" \
        && grep -q 'dashboard-pane' "$TEST_DIR/proxied-page"; then
        PROXY_READY=true
        break
    fi
    sleep 1
done
if [[ "$PROXY_READY" != true ]]; then
    docker logs "$NPM"
    exit 1
fi

# A local fixture checks that NPM preserves /wss/ and forwards Upgrade headers.
docker exec -d "$NPM" node -e '
    const http = require("node:http");
    const crypto = require("node:crypto");
    const server = http.createServer((request, response) => response.end("ready"));
    server.on("upgrade", (request, socket) => {
        if (request.url !== "/wss/") {
            socket.end("HTTP/1.1 400 Bad Request\r\n\r\n"); return;
        }
        const accept = crypto.createHash("sha1")
            .update(request.headers["sec-websocket-key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11")
            .digest("base64");
        socket.write("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: " + accept + "\r\n\r\n");
        socket.end(Buffer.from([0x81, 0x02, 0x6f, 0x6b]));
    });
    server.listen(9000, "0.0.0.0");
'
FIXTURE_READY=false
for ((attempt = 0; attempt < 30; attempt++)); do
    if curl --fail --silent -H 'Host: dashboard.test' "$PROXY_URL/wss/" > "$TEST_DIR/fixture"; then
        FIXTURE_READY=true
        break
    fi
    sleep 1
done
[[ "$FIXTURE_READY" == true ]]
grep -q ready "$TEST_DIR/fixture"
curl --silent --show-error --http1.1 --max-time 5 \
    -H 'Host: dashboard.test' -H 'Connection: Upgrade' -H 'Upgrade: websocket' \
    -H 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==' -H 'Sec-WebSocket-Version: 13' \
    --dump-header "$TEST_DIR/ws-headers" --output "$TEST_DIR/ws-frame" "$PROXY_URL/wss/"
grep -q '101 Switching Protocols' "$TEST_DIR/ws-headers"
grep -qi 'Sec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=' "$TEST_DIR/ws-headers"
echo "PASS: NPM forwards dashboard HTTP and /wss/ WebSocket upgrades"
