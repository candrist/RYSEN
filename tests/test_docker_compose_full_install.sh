#!/bin/bash
set -euo pipefail

REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd)
INSTALLER="$REPO_ROOT/docker-configs/docker-compose_full_install.sh"
TEST_DIR=$(mktemp -d)
trap 'rm -rf "$TEST_DIR"' EXIT
mkdir -p "$TEST_DIR/etc/rysen"

extract_block() {
    awk -v start="$1" -v stop="$2" '
        index($0, start) == 1 { printing = 1 }
        printing { print }
        printing && index($0, stop) == 1 { exit }
    ' "$INSTALLER" | command sed "s|/etc/rysen|$TEST_DIR/etc/rysen|g"
}

# The installer targets GNU sed on Debian; adapt only in-place syntax on macOS.
sed() {
    if [[ "$1" == -i && "$(uname -s)" == Darwin ]]; then
        shift
        command sed -i '' "$@"
    else
        command sed "$@"
    fi
}

cp "$REPO_ROOT/docker-configs/config/rysen.cfg" "$TEST_DIR/etc/rysen/rysen.cfg"
cp "$REPO_ROOT/docker-configs/config/proxy-SAMPLE.cfg" "$TEST_DIR/etc/rysen/proxy.cfg"
cp "$REPO_ROOT/docker-configs/docker-compose-stack.yml" "$TEST_DIR/etc/rysen/docker-compose.yml"
cat > "$TEST_DIR/etc/rysen/fdmr-mon.cfg" <<'EOF'
[SELF SERVICE]
DB_SERVER = localhost
DB_USERNAME = root
DB_PASSWORD =
DB_NAME = test
DB_PORT = 3306
[FDMR CONNECTION]
FDMR_IP = 127.0.0.1
[FILES]
SUBSCRIBER_FILE = user.csv
PEER_URL = old
SUBSCRIBER_URL = old
TGID_URL = old
EOF

extract_block 'DB_ROOT_PASSWORD=' 'unset DB_ROOT_PASSWORD' > "$TEST_DIR/credentials.sh"
. "$TEST_DIR/credentials.sh"
root_password=$(command sed -n 's/.*MYSQL_ROOT_PASSWORD=//p' "$TEST_DIR/etc/rysen/docker-compose.yml")
selfcare_password=$(command sed -n 's/.*MYSQL_PASSWORD=//p' "$TEST_DIR/etc/rysen/docker-compose.yml")
[[ ${#root_password} == 48 && ${#selfcare_password} == 48 ]]
[[ "$root_password" != "$selfcare_password" ]]
! grep -q CHANGE_ME_ "$TEST_DIR/etc/rysen/docker-compose.yml"
grep -q "DB_PASS: $selfcare_password" "$TEST_DIR/etc/rysen/rysen.cfg"
grep -q "PASSWORD = $selfcare_password" "$TEST_DIR/etc/rysen/proxy.cfg"
grep -q "DB_PASSWORD = $selfcare_password" "$TEST_DIR/etc/rysen/fdmr-mon.cfg"
grep -q "DB_PASS=$selfcare_password" "$TEST_DIR/etc/rysen/docker-compose.yml"
grep -q '^FDMR_IP = rysen$' "$TEST_DIR/etc/rysen/fdmr-mon.cfg"
grep -q '^SUBSCRIBER_FILE = subscriber_ids.json$' "$TEST_DIR/etc/rysen/fdmr-mon.cfg"
grep -q '^USE_SELFSERVICE = True$' "$TEST_DIR/etc/rysen/proxy.cfg"
grep -q '^SERVER = mariadb$' "$TEST_DIR/etc/rysen/proxy.cfg"
grep -q '^USERNAME = selfcare$' "$TEST_DIR/etc/rysen/proxy.cfg"
grep -q '^DB_NAME = selfcare$' "$TEST_DIR/etc/rysen/fdmr-mon.cfg"
awk '
    /^\[/ { selfcare = ($0 == "[SELF SERVICE]") }
    selfcare && /^ENABLED: True$/ { enabled = 1 }
    END { exit !enabled }
' "$TEST_DIR/etc/rysen/rysen.cfg"
original_enabled=$(grep -c '^ENABLED: True$' "$REPO_ROOT/docker-configs/config/rysen.cfg")
updated_enabled=$(grep -c '^ENABLED: True$' "$TEST_DIR/etc/rysen/rysen.cfg")
[[ "$updated_enabled" == "$((original_enabled + 1))" ]]
if command -v docker >/dev/null 2>&1; then
    docker compose -f "$TEST_DIR/etc/rysen/docker-compose.yml" config --quiet
fi
echo "PASS: credentials aligned, selfcare enabled, unrelated sections preserved"

RYSEN_REPO_BASE=https://example.invalid/rysen
MONITOR_REPO_BASE=https://example.invalid/monitor
curl() { printf '%s\n' "$*" >> "$TEST_DIR/downloads.log"; }
extract_block 'curl -fsSL "${RYSEN_REPO_BASE}/docker-configs/config/rysen.cfg"' \
    'curl -fsSL "${RYSEN_REPO_BASE}/docker-configs/docker-compose-stack.yml"' > "$TEST_DIR/downloads.sh"
. "$TEST_DIR/downloads.sh"
grep -q "docker-compose-stack.yml -o $TEST_DIR/etc/rysen/docker-compose.yml$" "$TEST_DIR/downloads.log"
grep -q "fdmr-mon_SAMPLE.cfg -o $TEST_DIR/etc/rysen/fdmr-mon.cfg$" "$TEST_DIR/downloads.log"
echo "PASS: full-stack template installed as docker-compose.yml with monitor configuration"

extract_block 'for file in Dockerfile' 'done' > "$TEST_DIR/dashboard-downloads.sh"
. "$TEST_DIR/dashboard-downloads.sh"
for file in Dockerfile apache.conf php.ini .dockerignore; do
    grep -q "docker-configs/dashboard/$file -o $TEST_DIR/etc/rysen/dashboard/$file$" "$TEST_DIR/downloads.log"
done
echo "PASS: dashboard build context downloaded separately from database and credentials"

extract_block 'for path in ' 'done' > "$TEST_DIR/existing.sh"
if bash "$TEST_DIR/existing.sh" > "$TEST_DIR/existing.log" 2>&1; then
    echo "FAIL: existing configuration was accepted"
    exit 1
fi
grep -q 'refusing to overwrite' "$TEST_DIR/existing.log"
mkdir -p "$TEST_DIR/empty"
command sed "s|$TEST_DIR/etc/rysen|$TEST_DIR/empty|g" "$TEST_DIR/existing.sh" > "$TEST_DIR/empty.sh"
bash "$TEST_DIR/empty.sh"
ln -s "$TEST_DIR/missing" "$TEST_DIR/empty/compose.yaml"
if bash "$TEST_DIR/empty.sh" > "$TEST_DIR/existing.log" 2>&1; then
    echo "FAIL: conflicting dangling compose symlink was accepted"
    exit 1
fi
grep -q 'refusing to overwrite' "$TEST_DIR/existing.log"
echo "PASS: existing installation and conflicting compose symlinks rejected"
rm "$TEST_DIR/empty/compose.yaml"
mkdir -p "$TEST_DIR/empty/dashboard"
if bash "$TEST_DIR/empty.sh" > "$TEST_DIR/existing.log" 2>&1; then
    echo "FAIL: existing dashboard build directory was accepted"
    exit 1
fi
grep -q 'refusing to overwrite' "$TEST_DIR/existing.log"
echo "PASS: existing dashboard build directory preserved"

extract_block 'DB_READY=false' 'echo "Initialize selfcare' > "$TEST_DIR/readiness.sh"
docker() {
    case " $* " in
        *" exec "*)
            DB_ATTEMPTS=$((DB_ATTEMPTS + 1))
            [[ "$DB_ATTEMPTS" -ge "$DB_READY_AFTER" ]]
            ;;
        *" logs "*) echo "Database startup diagnostics" ;;
        *) echo "Unexpected Docker invocation: $*" >&2; return 1 ;;
    esac
}
sleep() { :; }
DB_ATTEMPTS=0
DB_READY_AFTER=3
. "$TEST_DIR/readiness.sh" > "$TEST_DIR/readiness.log"
[[ "$DB_READY" == true && "$DB_ATTEMPTS" == 3 ]]
if (
    DB_ATTEMPTS=0
    DB_READY_AFTER=121
    . "$TEST_DIR/readiness.sh"
) > "$TEST_DIR/timeout.log" 2>&1; then
    echo "FAIL: database timeout reported success"
    exit 1
fi
grep -q 'MariaDB did not become ready' "$TEST_DIR/timeout.log"
grep -q 'Database startup diagnostics' "$TEST_DIR/timeout.log"
echo "PASS: database readiness retries and timeout diagnostics"

extract_block 'echo "Initialize selfcare' 'echo "Start RYSEN' > "$TEST_DIR/schema.sh"
docker() {
    case " $* " in
        *" run --rm --no-deps -T --entrypoint python monitor mon_db.py --create "*)
            SCHEMA_CREATED=true
            return "$SCHEMA_COMMAND_STATUS"
            ;;
        *" exec -T mariadb sh -c "*)
            [[ "$SCHEMA_CREATED" == true ]]
            [[ "$*" == *'FROM Clients LIMIT 0'* ]]
            if [[ "$SCHEMA_TABLE_EXISTS" != true ]]; then
                echo "Table 'selfcare.Clients' doesn't exist" >&2
                return 1
            fi
            ;;
        *) echo "Unexpected Docker invocation: $*" >&2; return 1 ;;
    esac
}
SCHEMA_CREATED=false
SCHEMA_COMMAND_STATUS=0
SCHEMA_TABLE_EXISTS=true
. "$TEST_DIR/schema.sh" > "$TEST_DIR/schema.log"
[[ "$SCHEMA_CREATED" == true ]]
for failure in command missing-table; do
    if (
        set -e
        SCHEMA_CREATED=false
        if [[ "$failure" == command ]]; then
            SCHEMA_COMMAND_STATUS=1
        else
            SCHEMA_TABLE_EXISTS=false
        fi
        . "$TEST_DIR/schema.sh"
        echo "Unexpected startup"
    ) > "$TEST_DIR/schema-failure.log" 2>&1; then
        echo "FAIL: schema failure permitted startup ($failure)"
        exit 1
    fi
    ! grep -q 'Unexpected startup' "$TEST_DIR/schema-failure.log"
    ! grep -q 'Start RYSEN' "$TEST_DIR/schema-failure.log"
    if [[ "$failure" == missing-table ]]; then
        grep -q "Table 'selfcare.Clients' doesn't exist" "$TEST_DIR/schema-failure.log"
        grep -q 'Selfcare schema initialization failed' "$TEST_DIR/schema-failure.log"
    fi
done
echo "PASS: schema created before table verification; command and SQL failures block startup"

docker() { printf '%s\n' "$*" >> "$TEST_DIR/startup.log"; }
extract_block 'echo "Pull full-stack' 'echo "Initialize MariaDB' > "$TEST_DIR/build.sh"
. "$TEST_DIR/build.sh" > /dev/null
extract_block 'echo "Start RYSEN' 'docker compose -f docker-compose.yml ps' > "$TEST_DIR/start.sh"
. "$TEST_DIR/start.sh" > /dev/null
grep -q 'pull rysen ipsc-proxy proxy mariadb monitor npm$' "$TEST_DIR/startup.log"
grep -q 'build dashboard$' "$TEST_DIR/startup.log"
grep -q 'up -d --wait --wait-timeout 120 rysen ipsc-proxy proxy mariadb monitor dashboard npm$' "$TEST_DIR/startup.log"
echo "PASS: dashboard built before full stack startup including NPM"
