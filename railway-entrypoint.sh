#!/bin/sh
# Railway entrypoint for Windshift. It checks the variables, waits for Postgres, sizes
# Windshift's memory budget to the service's limit, starts Windshift on an internal port,
# creates the administrator from variables on the first boot (Windshift's own setup call,
# made from inside the container before the public port opens, so nobody can claim the
# empty site's setup page), and only then opens $PORT through Caddy. Anything that would
# crash-loop or leave the site unprotected shows a notice page instead.
set -u

export PORT="${PORT:-8080}"
log() { echo "railway: $*"; }
esc() { printf '%s' "$1" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g'; }

notice() {
	title=$1 body=$2
	log "$title. $(printf '%s' "$body" | sed 's/<[^>]*>//g')"
	[ -n "${ws_pid:-}" ] && kill -TERM "$ws_pid" 2>/dev/null && wait "$ws_pid" 2>/dev/null
	mkdir -p /tmp/notice
	cat >/tmp/notice/index.html <<PAGE
<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width">
<title>Windshift: ${title}</title>
<body style="font:16px/1.5 system-ui,sans-serif;max-width:40em;margin:4em auto;padding:0 1em">
<h1>${title}</h1>
<p>${body}</p>
<p>Windshift was not started, and your data is untouched. After fixing it, redeploy the service.</p>
</body>
PAGE
	chmod -R a+rX /tmp/notice
	exec su-exec nobody caddy run --config /etc/caddy/notice.Caddyfile --adapter caddyfile
}

case "$PORT" in '' | *[!0-9]*) export PORT=8080
	notice "PORT is not a number" "Set the service variable <b>PORT</b> back to <code>8080</code>." ;;
esac
WINDSHIFT_INTERNAL_PORT=8081
[ "$PORT" = 8081 ] && WINDSHIFT_INTERNAL_PORT=8082
export WINDSHIFT_INTERNAL_PORT

# Session signing key. It also encrypts stored SSO and integration credentials, so it must
# stay the same for the life of the install.
secret="${SSO_SECRET:-}"
[ "${#secret}" -ge 32 ] || notice "SSO_SECRET is too short" "The service variable <b>SSO_SECRET</b> signs sessions and encrypts stored credentials; it must be at least 32 characters. Set it back to a long random value, for example <code>\${{secret(64)}}</code>. Keep the same value afterwards: changing it signs everyone out and makes saved SSO and integration secrets unreadable."

case "${BASE_URL:-}" in
	https://?* | http://?*) BASE_URL="${BASE_URL%/}" ;;
	*) notice "BASE_URL is not an address" "The service variable <b>BASE_URL</b> must be the address people open Windshift at, starting with https://, for example <code>https://\${{RAILWAY_PUBLIC_DOMAIN}}</code>. It is <code>$(esc "${BASE_URL:-}")</code>." ;;
esac
case "$BASE_URL" in *://*/*) notice "BASE_URL has a path" "<b>BASE_URL</b> must be just the scheme and host, like <code>https://windshift.example.com</code>, with nothing after the host. It is <code>$(esc "$BASE_URL")</code>." ;; esac
export BASE_URL

# Postgres over the private network.
export DB_TYPE=postgres
[ -n "${POSTGRES_HOST:-}" ] && [ -n "${POSTGRES_PASSWORD:-}" ] || notice "The database is not set" "<b>POSTGRES_HOST</b> and <b>POSTGRES_PASSWORD</b> must point at the Postgres service. The template sets them to <code>\${{Postgres.RAILWAY_PRIVATE_DOMAIN}}</code> and <code>\${{Postgres.POSTGRES_PASSWORD}}</code>."
export POSTGRES_PORT="${POSTGRES_PORT:-5432}" POSTGRES_USER="${POSTGRES_USER:-windshift}" POSTGRES_DB="${POSTGRES_DB:-windshift}"

# Attachments, plugins and prompt overrides live on the volume. Without one, every
# redeploy would delete the files people attached.
storage="${STORAGE_BACKEND:-local}"
if [ "$storage" != s3 ] && [ -z "${RAILWAY_VOLUME_MOUNT_PATH:-}" ]; then
	notice "Windshift needs a volume" "Attachments are kept on disk at <code>/data</code>, and this service has no volume there, so every redeploy would delete them. Add a volume mounted at <code>/data</code> (right-click the service, then <b>Attach volume</b>), or set <b>STORAGE_BACKEND</b> to <code>s3</code> with a bucket."
fi
if [ -n "${RAILWAY_VOLUME_MOUNT_PATH:-}" ] && [ "${RAILWAY_VOLUME_MOUNT_PATH%/}" != /data ]; then
	notice "The volume is in the wrong place" "The volume is mounted at <code>$(esc "$RAILWAY_VOLUME_MOUNT_PATH")</code>, but Windshift keeps its files in <code>/data</code>. Change the volume's mount path to <code>/data</code>."
fi
mkdir -p /data/attachments /data/plugins /data/prompts
chown 65534:65534 /data /data/attachments /data/plugins /data/prompts
mkdir -p /tmp && chmod 1777 /tmp

# Memory: Windshift sizes its caches and Go's memory limit from WINDSHIFT_MEMORY_LIMIT_MB
# (upstream default 2048, minimum 512). Fit it to the service's limit, leaving room for
# Caddy, unless the variable is set by hand.
if [ -z "${WINDSHIFT_MEMORY_LIMIT_MB:-}" ]; then
	limit=$(cat /sys/fs/cgroup/memory.max 2>/dev/null || echo max)
	case "$limit" in '' | max | *[!0-9]*) mb=2048 ;; *) mb=$((limit / 1048576 - 64)) ;; esac
	[ "$mb" -gt 2048 ] && mb=2048
	[ "$mb" -lt 512 ] && mb=512
	export WINDSHIFT_MEMORY_LIMIT_MB=$mb
fi
case "$WINDSHIFT_MEMORY_LIMIT_MB" in *[!0-9]* | '') notice "WINDSHIFT_MEMORY_LIMIT_MB is not a number" "Set <b>WINDSHIFT_MEMORY_LIMIT_MB</b> to a whole number of MiB (at least 512), or delete it to size it from the service's memory limit." ;; esac
[ "$WINDSHIFT_MEMORY_LIMIT_MB" -ge 512 ] || notice "WINDSHIFT_MEMORY_LIMIT_MB is too small" "Windshift needs a memory budget of at least 512 MiB; <b>WINDSHIFT_MEMORY_LIMIT_MB</b> is $(esc "$WINDSHIFT_MEMORY_LIMIT_MB"). Raise it or delete it."

session_binding="${SESSION_IP_BINDING:-log}"
case "$session_binding" in log | strict | off) ;; *) notice "SESSION_IP_BINDING is not valid" "<b>SESSION_IP_BINDING</b> must be <code>log</code>, <code>strict</code> or <code>off</code>; it is <code>$(esc "$session_binding")</code>." ;; esac

# Behind Caddy on loopback: Windshift trusts only loopback (strict) and gets the visitor's
# address from it. The SSH TUI and the coding-agent runner stay off: neither is wired up here.
export USE_PROXY=true PROXY_TRUST_MODE=strict ADDITIONAL_PROXIES=""
unset SSH_PORT SSH_HOST
export CODING_AGENT_ENABLED=false
export LOG_FORMAT="${LOG_FORMAT:-text}"

# Wait for Postgres (it may still be starting on the first deploy).
export PGPASSWORD="$POSTGRES_PASSWORD" PGCONNECT_TIMEOUT=5
err=""
i=0
while [ $i -lt 60 ]; do
	err=$(psql -h "$POSTGRES_HOST" -p "$POSTGRES_PORT" -U "$POSTGRES_USER" -d "$POSTGRES_DB" -XAtqc 'select 1' 2>&1 >/dev/null) && { err=""; break; }
	case "$err" in *authentication* | *"does not exist"* | *"no pg_hba"*) break ;; esac
	i=$((i + 1))
	sleep 3
done
[ -z "$err" ] || notice "Windshift can't reach its database" "$(esc "$(printf '%s' "$err" | head -n 1)"). Check the POSTGRES_* variables and that the Postgres service is running."
unset PGPASSWORD

log "starting Windshift with a ${WINDSHIFT_MEMORY_LIMIT_MB} MiB memory budget"
PORT="$WINDSHIFT_INTERNAL_PORT" su-exec 65534:65534 windshift &
ws_pid=$!
internal="http://127.0.0.1:${WINDSHIFT_INTERNAL_PORT}"

# Wait for readiness (migrations run on the first boot).
i=0
until curl -fsS -o /dev/null "$internal/readyz" 2>/dev/null; do
	kill -0 "$ws_pid" 2>/dev/null || { ws_pid=""; notice "Windshift stopped while starting" "The deploy logs show why, just above this message."; }
	i=$((i + 1))
	[ $i -ge 300 ] && notice "Windshift did not start" "It was not ready after 10 minutes; the deploy logs show what it was doing."
	sleep 2
done

status=$(curl -fsS "$internal/api/setup/status") || notice "Windshift's setup status could not be read" "The deploy logs show why."
if [ "$(printf '%s' "$status" | jq -r .setup_completed)" != true ]; then
	# First boot: create the administrator before anyone else can reach the setup page.
	email=$(printf '%s' "${ADMIN_EMAIL:-}" | tr -d '[:space:]')
	case "$email" in ?*@?*.?*) ;; *) notice "ADMIN_EMAIL is not an email address" "The administrator is created on the first boot from <b>ADMIN_EMAIL</b>, which is <code>$(esc "$email")</code>. Set it to your email address." ;; esac
	[ "$email" = admin@example.com ] && log "ADMIN_EMAIL is still admin@example.com; change it under your profile after signing in"
	pw="${ADMIN_PASSWORD:-}"
	[ "${#pw}" -ge 12 ] || notice "ADMIN_PASSWORD is too short" "The administrator's password comes from <b>ADMIN_PASSWORD</b> and must be at least 12 characters. The template generates one; set it back to a long password."
	[ "${#pw}" -le 72 ] || notice "ADMIN_PASSWORD is too long" "Windshift accepts passwords up to 72 bytes; <b>ADMIN_PASSWORD</b> is longer."
	user=$(printf '%s' "${ADMIN_USERNAME:-admin}" | tr -d '[:space:]')
	case "$user" in '' | *[!A-Za-z0-9._-]*) notice "ADMIN_USERNAME is not valid" "<b>ADMIN_USERNAME</b> may use letters, digits, dots, dashes and underscores; it is <code>$(esc "$user")</code>." ;; esac
	body=$(jq -n --arg e "$email" --arg u "$user" --arg p "$pw" \
		--arg f "${ADMIN_FIRST_NAME:-Admin}" --arg l "${ADMIN_LAST_NAME:-User}" \
		--argjson tm "$([ "${TEST_MANAGEMENT_ENABLED:-false}" = true ] && echo true || echo false)" \
		'{admin_user:{email:$e,username:$u,first_name:$f,last_name:$l,language:"en",password:$p},module_settings:{test_management_enabled:$tm}}')
	code=$(printf '%s' "$body" | curl -sS -o /tmp/setup.out -w '%{http_code}' -X POST "$internal/api/setup/complete" \
		-H 'Content-Type: application/json' -H "Origin: $BASE_URL" --data-binary @-)
	case "$code" in
		2??) log "created the administrator $user ($email); sign in at $BASE_URL with that email or username and ADMIN_PASSWORD" ;;
		*) notice "Creating the administrator failed" "Windshift answered $code: $(esc "$(head -c 300 /tmp/setup.out)")" ;;
	esac
	rm -f /tmp/setup.out
	[ "$(curl -fsS "$internal/api/setup/status" | jq -r .setup_completed)" = true ] || notice "Setup did not complete" "Windshift still reports setup as unfinished; the deploy logs show why."
fi

log "Windshift is ready; opening port $PORT"
su-exec nobody caddy run --config /etc/caddy/Caddyfile --adapter caddyfile &
caddy_pid=$!

stop() {
	trap - TERM INT
	kill -TERM "$caddy_pid" "$ws_pid" 2>/dev/null
	wait "$ws_pid" 2>/dev/null
	exit 0
}
trap stop TERM INT
# Either process exiting restarts the container.
while kill -0 "$ws_pid" 2>/dev/null && kill -0 "$caddy_pid" 2>/dev/null; do
	sleep 5 &
	wait $!
done
log "a process exited; stopping"
kill -TERM "$caddy_pid" "$ws_pid" 2>/dev/null
wait "$ws_pid" 2>/dev/null
exit 1
