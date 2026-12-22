# syntax=docker/dockerfile:1

FROM alpine:3.23 AS supercronic-downloader

ARG SUPERCRONIC_VERSION=v0.2.52
ARG TARGETARCH

RUN apk add --no-cache ca-certificates curl

RUN set -eux; \
    case "${TARGETARCH}" in \
      amd64) checksum="e618162b8c48b42027460defcfebf68349011c99c65e263a9965623a035be48f" ;; \
      arm64) checksum="24b5a952bd025cb4d49f900b9c68e3d7c525e155296b08457cb9bc6514be2a1d" ;; \
      *) echo "Architecture non prise en charge : ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    curl -fsSL \
      "https://github.com/aptible/supercronic/releases/download/${SUPERCRONIC_VERSION}/supercronic-linux-${TARGETARCH}" \
      -o /tmp/supercronic; \
    echo "${checksum}  /tmp/supercronic" | sha256sum -c -; \
    chmod 0755 /tmp/supercronic; \
    mv /tmp/supercronic /usr/local/bin/supercronic

FROM alpine:3.23

RUN apk add --no-cache ca-certificates lftp tzdata

COPY --from=supercronic-downloader /usr/local/bin/supercronic /usr/local/bin/supercronic
COPY entrypoint.sh /app/entrypoint.sh

RUN chmod 0555 /app/entrypoint.sh && mkdir -p /data

ENV LFTP_PROTOCOL=ftp \
    LFTP_PORT=21 \
    LOCAL_DIR=/data \
    CRON_SCHEDULE="0 * * * *" \
    TZ=Europe/Paris \
    MIRROR_DELETE=false \
    MIRROR_PARALLEL=2 \
    LFTP_SSL_VERIFY=true

VOLUME ["/data"]

ENTRYPOINT ["/app/entrypoint.sh"]
