#!/bin/sh
set -eu

LFTP_PROTOCOL=${LFTP_PROTOCOL:-ftp}
LFTP_PORT=${LFTP_PORT:-21}
LOCAL_DIR=${LOCAL_DIR:-/data}
CRON_SCHEDULE=${CRON_SCHEDULE:-0 * * * *}
TZ=${TZ:-Europe/Paris}
MIRROR_DELETE=${MIRROR_DELETE:-false}
MIRROR_PARALLEL=${MIRROR_PARALLEL:-2}
LFTP_SSL_VERIFY=${LFTP_SSL_VERIFY:-true}
RUNTIME_DIR=${RUNTIME_DIR:-/tmp/lftp-puller}

export TZ

log() {
    printf '%s %s\n' "$(date '+%Y-%m-%dT%H:%M:%S%z')" "$*"
}

fail() {
    log "ERREUR : $*" >&2
    exit 1
}

reject_newlines() {
    case $1 in
        *'
'*) fail "$2 ne doit pas contenir de saut de ligne." ;;
    esac
}

validate_config() {
    [ -n "${LFTP_HOST:-}" ] || fail "LFTP_HOST est obligatoire."
    [ -n "${LFTP_USER:-}" ] || fail "LFTP_USER est obligatoire."
    [ -n "${LFTP_PASSWORD:-}" ] || fail "LFTP_PASSWORD est obligatoire."
    [ -n "${REMOTE_DIR:-}" ] || fail "REMOTE_DIR est obligatoire."
    [ -n "$LOCAL_DIR" ] || fail "LOCAL_DIR ne peut pas être vide."
    [ -n "$CRON_SCHEDULE" ] || fail "CRON_SCHEDULE ne peut pas être vide."
    [ -n "$TZ" ] || fail "TZ ne peut pas être vide."

    reject_newlines "$LFTP_HOST" "LFTP_HOST"
    reject_newlines "$LFTP_USER" "LFTP_USER"
    reject_newlines "$LFTP_PASSWORD" "LFTP_PASSWORD"
    reject_newlines "$REMOTE_DIR" "REMOTE_DIR"
    reject_newlines "$LOCAL_DIR" "LOCAL_DIR"
    reject_newlines "$CRON_SCHEDULE" "CRON_SCHEDULE"

    case $LFTP_HOST in
        *://*|*/*) fail "LFTP_HOST doit contenir uniquement le nom d'hôte, sans protocole ni chemin." ;;
    esac
    case $LFTP_PROTOCOL in
        ftp|ftps) ;;
        *) fail "LFTP_PROTOCOL doit valoir ftp ou ftps." ;;
    esac
    case $LOCAL_DIR in
        /*) ;;
        *) fail "LOCAL_DIR doit être un chemin absolu dans le conteneur." ;;
    esac
    case $LFTP_PORT in
        ''|*[!0-9]*) fail "LFTP_PORT doit être un nombre entier." ;;
    esac
    [ "$LFTP_PORT" -ge 1 ] && [ "$LFTP_PORT" -le 65535 ] || \
        fail "LFTP_PORT doit être compris entre 1 et 65535."
    case $MIRROR_PARALLEL in
        ''|*[!0-9]*) fail "MIRROR_PARALLEL doit être un nombre entier." ;;
    esac
    [ "$MIRROR_PARALLEL" -ge 1 ] || fail "MIRROR_PARALLEL doit être supérieur ou égal à 1."
    case $MIRROR_DELETE in
        true|false) ;;
        *) fail "MIRROR_DELETE doit valoir true ou false." ;;
    esac
    case $LFTP_SSL_VERIFY in
        true|false) ;;
        *) fail "LFTP_SSL_VERIFY doit valoir true ou false." ;;
    esac
    if [ "$MIRROR_DELETE" = true ] && [ "$LOCAL_DIR" = / ]; then
        fail "MIRROR_DELETE=true est interdit lorsque LOCAL_DIR vaut /."
    fi
}

# Échappe une valeur placée entre guillemets doubles dans un script LFTP.
lftp_escape() {
    # shellcheck disable=SC2016 # Les expressions sed doivent rester littérales.
    printf '%s' "$1" | sed \
        -e 's/\\/\\\\/g' \
        -e 's/"/\\"/g' \
        -e 's/\$/\\$/g' \
        -e 's/`/\\`/g'
}

prepare_local_dir() {
    mkdir -p "$LOCAL_DIR" || fail "Impossible de créer LOCAL_DIR ($LOCAL_DIR)."
    [ -w "$LOCAL_DIR" ] || fail "Le dossier LOCAL_DIR ($LOCAL_DIR) n'est pas accessible en écriture."
}

cleanup_sync() {
    rm -f "$LFTP_SCRIPT"
    rmdir "$LOCK_DIR" 2>/dev/null || true
}

run_sync() {
    prepare_local_dir
    mkdir -p "$RUNTIME_DIR"
    chmod 0700 "$RUNTIME_DIR"

    LOCK_DIR=$RUNTIME_DIR/sync.lock
    if ! mkdir "$LOCK_DIR" 2>/dev/null; then
        log "Une synchronisation est déjà en cours ; cette exécution est ignorée."
        return 0
    fi

    LFTP_SCRIPT=$RUNTIME_DIR/sync.$$.lftp
    trap cleanup_sync 0
    trap 'exit 1' 1 2 15

    escaped_user=$(lftp_escape "$LFTP_USER")
    escaped_host=$(lftp_escape "$LFTP_HOST")
    escaped_remote=$(lftp_escape "$REMOTE_DIR")
    escaped_local=$(lftp_escape "$LOCAL_DIR")
    url_scheme=$LFTP_PROTOCOL
    if [ "$LFTP_PROTOCOL" = ftps ]; then
        # FTPS explicite : connexion FTP puis négociation AUTH TLS.
        url_scheme=ftp
    fi

    (
        umask 077
        {
            printf '%s\n' \
                'set cmd:fail-exit true' \
                'set cmd:move-background false' \
                'set cmd:save-cwd-history false' \
                'set cmd:save-rl-history false' \
                'set net:max-retries 2' \
                'set net:timeout 30' \
                'set net:reconnect-interval-base 5' \
                'set ftp:passive-mode true' \
                "set ssl:verify-certificate $LFTP_SSL_VERIFY"
            if [ "$LFTP_PROTOCOL" = ftps ]; then
                printf '%s\n' \
                    'set ftp:ssl-force true' \
                    'set ftp:ssl-protect-data true'
            fi
            printf 'open --user "%s" --env-password -p %s "%s://%s"\n' \
                "$escaped_user" "$LFTP_PORT" "$url_scheme" "$escaped_host"
            printf 'mirror --continue --parallel=%s --verbose=1' "$MIRROR_PARALLEL"
            if [ "$MIRROR_DELETE" = true ]; then
                printf ' --delete'
            fi
            printf ' "%s" "%s"\n' "$escaped_remote" "$escaped_local"
            printf 'exit\n'
        } > "$LFTP_SCRIPT"
    )

    log "Début de la synchronisation de $REMOTE_DIR vers $LOCAL_DIR ($LFTP_PROTOCOL)."
    if lftp -f "$LFTP_SCRIPT"; then
        status=0
        log "Synchronisation terminée avec succès."
    else
        status=$?
        log "ERREUR : la synchronisation a échoué (code $status)." >&2
    fi

    cleanup_sync
    trap - 0 1 2 15
    return "$status"
}

validate_config

if [ "${1:-}" = --sync-now ]; then
    run_sync
    exit $?
fi
[ "$#" -eq 0 ] || fail "Argument inconnu : $1"

prepare_local_dir
mkdir -p "$RUNTIME_DIR"
chmod 0700 "$RUNTIME_DIR"
CRONTAB_FILE=$RUNTIME_DIR/crontab
(
    umask 077
    printf '%s /app/entrypoint.sh --sync-now\n' "$CRON_SCHEDULE" > "$CRONTAB_FILE"
)

if ! supercronic -test "$CRONTAB_FILE"; then
    fail "CRON_SCHEDULE est invalide : $CRON_SCHEDULE"
fi

if [ "$LFTP_PROTOCOL" = ftps ] && [ "$LFTP_SSL_VERIFY" = false ]; then
    log "ATTENTION : la vérification du certificat FTPS est désactivée." >&2
fi
log "Planification activée : $CRON_SCHEDULE ($TZ). Aucune synchronisation immédiate au démarrage."
exec supercronic -split-logs "$CRONTAB_FILE"
