#!/bin/sh
set -eu

PROJECT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
ENTRYPOINT=$PROJECT_DIR/entrypoint.sh
TEST_TMP=$(mktemp -d)
trap 'rm -rf "$TEST_TMP"' 0 1 2 15
mkdir -p "$TEST_TMP/bin"
TEST_PATH=$TEST_TMP/bin:$PATH
CAPTURE_DIR=$TEST_TMP/capture
export CAPTURE_DIR

cat > "$TEST_TMP/bin/lftp" <<'EOF'
#!/bin/sh
set -eu
[ "${1:-}" = -f ] || exit 90
cp "$2" "$CAPTURE_DIR/lftp-script"
printf '%s' "$LFTP_PASSWORD" > "$CAPTURE_DIR/password-seen"
EOF

cat > "$TEST_TMP/bin/supercronic" <<'EOF'
#!/bin/sh
set -eu
printf '%s\n' "$*" >> "$CAPTURE_DIR/supercronic-calls"
for last_argument do :; done
cp "$last_argument" "$CAPTURE_DIR/crontab"
EOF

chmod +x "$TEST_TMP/bin/lftp" "$TEST_TMP/bin/supercronic"

# shellcheck disable=SC2016 # Le dollar doit rester littéral dans le scénario de test.
base_env() {
    env -i \
        PATH="$TEST_PATH" \
        CAPTURE_DIR="$CAPTURE_DIR" \
        RUNTIME_DIR="$TEST_TMP/runtime" \
        LFTP_HOST=ftp.example.test \
        LFTP_USER='test user' \
        LFTP_PASSWORD='s3cr3t,"$`' \
        REMOTE_DIR='/dossier distant/$demo' \
        LOCAL_DIR="$TEST_TMP/local dir" \
        "$@"
}

reset_capture() {
    rm -rf "$CAPTURE_DIR" "$TEST_TMP/runtime" "$TEST_TMP/local dir"
    mkdir -p "$CAPTURE_DIR"
}

assert_contains() {
    if ! grep -F -- "$2" "$1" >/dev/null; then
        printf 'Échec : %s ne contient pas : %s\n' "$1" "$2" >&2
        cat "$1" >&2
        exit 1
    fi
}

printf 'Test 1/4 : synchronisation FTP et échappement des valeurs\n'
reset_capture
base_env sh "$ENTRYPOINT" --sync-now
assert_contains "$CAPTURE_DIR/lftp-script" 'open --user "test user" --env-password -p 21 "ftp://ftp.example.test"'
# shellcheck disable=SC2016 # On vérifie la présence du dollar échappé dans le script LFTP.
assert_contains "$CAPTURE_DIR/lftp-script" 'mirror --continue --parallel=2 --verbose=1 "/dossier distant/\$demo"'
if grep -F -- '--delete' "$CAPTURE_DIR/lftp-script" >/dev/null; then
    printf 'Échec : --delete ne doit pas être activé par défaut.\n' >&2
    exit 1
fi
if grep -F 's3cr3t' "$CAPTURE_DIR/lftp-script" >/dev/null; then
    printf 'Échec : le mot de passe ne doit pas être écrit dans le script LFTP.\n' >&2
    exit 1
fi
[ "$(cat "$CAPTURE_DIR/password-seen")" = 's3cr3t,"$`' ]

printf 'Test 2/4 : FTPS, suppression et parallélisme\n'
reset_capture
base_env \
    LFTP_PROTOCOL=ftps \
    LFTP_PORT=2121 \
    LFTP_SSL_VERIFY=false \
    MIRROR_DELETE=true \
    MIRROR_PARALLEL=4 \
    REMOTE_DIR=/archive \
    sh "$ENTRYPOINT" --sync-now
assert_contains "$CAPTURE_DIR/lftp-script" 'set ftp:ssl-force true'
assert_contains "$CAPTURE_DIR/lftp-script" 'set ftp:ssl-protect-data true'
assert_contains "$CAPTURE_DIR/lftp-script" 'set ssl:verify-certificate false'
assert_contains "$CAPTURE_DIR/lftp-script" '"ftp://ftp.example.test"'
assert_contains "$CAPTURE_DIR/lftp-script" 'mirror --continue --parallel=4 --verbose=1 --delete "/archive"'

printf 'Test 3/4 : génération et validation de la planification\n'
reset_capture
base_env CRON_SCHEDULE='15 2 * * *' sh "$ENTRYPOINT"
assert_contains "$CAPTURE_DIR/crontab" '15 2 * * * /app/entrypoint.sh --sync-now'
assert_contains "$CAPTURE_DIR/supercronic-calls" '-test'
assert_contains "$CAPTURE_DIR/supercronic-calls" '-split-logs'

printf 'Test 4/4 : validation des paramètres obligatoires\n'
reset_capture
if base_env LFTP_HOST= sh "$ENTRYPOINT" --sync-now >"$CAPTURE_DIR/output" 2>&1; then
    printf 'Échec : un LFTP_HOST vide devrait provoquer une erreur.\n' >&2
    exit 1
fi
assert_contains "$CAPTURE_DIR/output" 'LFTP_HOST est obligatoire'

printf 'Tous les tests ont réussi.\n'
