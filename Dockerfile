# Windshift for Railway: Windshift's own image, pinned to a release, plus a thin wrapper.
# The upstream image is FROM scratch (just the Go binary), so the binary is copied into
# Alpine to get a shell for the entrypoint. The wrapper checks the variables, waits for
# Postgres, creates the administrator from variables on the first boot (before the public
# port opens, so nobody can claim the setup page), sizes Windshift's memory budget to the
# service's limit, and shows a notice page instead of a crash loop when something is wrong.
# Caddy on $PORT passes Railway's real client address to Windshift, so login lockouts and
# rate limits apply per visitor instead of per Railway edge node.
FROM ghcr.io/windshiftapp/windshift:v1.0.0-rc1 AS windshift

# upgrade: skip
FROM caddy:2.11.9 AS caddy

# upgrade: skip
FROM alpine:3.25.0
RUN apk add --no-cache ca-certificates tzdata curl jq su-exec postgresql18-client
COPY --from=windshift /windshift /usr/local/bin/windshift
COPY --from=windshift /NOTICE /usr/share/doc/windshift/NOTICE
COPY --from=caddy /usr/bin/caddy /usr/local/bin/caddy
COPY Caddyfile notice.Caddyfile /etc/caddy/
COPY --chmod=0755 railway-entrypoint.sh /usr/local/bin/railway-entrypoint.sh
ENV PORT=8080 \
    ATTACHMENT_PATH=/data/attachments \
    PLUGIN_DIR=/data/plugins \
    AI_PROMPTS_DIR=/data/prompts \
    TMPDIR=/tmp \
    XDG_DATA_HOME=/tmp/caddy-data \
    XDG_CONFIG_HOME=/tmp/caddy-config
EXPOSE 8080
ENTRYPOINT ["/usr/local/bin/railway-entrypoint.sh"]
