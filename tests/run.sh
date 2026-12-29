#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 MinPin
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# One command: boot, install, seed, check, tear down. Exits non-zero on ANY failure,
# including a check that stopped early or did not run.
#
#   tests/run.sh                   full run from a clean start
#   tests/run.sh --keep            the same, but leave the stack up (to look around or repeat a check)
#   tests/run.sh --check NAME...   run the named checks (e.g. 20-routes) on a kept stack
#   tests/run.sh --down            remove a kept stack
#
# Environment:
#   MPA_PREFIX    prefix of every container, volume and network (default minpinarchive-test-)
#   MPA_PULL      podman pull policy (default missing; use never to forbid downloads)
#   MPA_APP_DIR   test this copy of the add-on instead of ../minpinarchive
#   MPA_WEB_PORT  local port of the test server (default: a free one)
#   MPA_NC_IMAGE  test this Nextcloud image instead of the pinned one
set -euo pipefail

TESTS=$(cd "$(dirname "$0")" && pwd)
PREFIX=${MPA_PREFIX:-minpinarchive-test-}
OUT=$TESTS/.out/${PREFIX%-} # one per prefix, so runs with different prefixes can go side by side
PULL=${MPA_PULL:-missing}
APP_DIR=${MPA_APP_DIR:-$TESTS/../minpinarchive}
CACHE=${XDG_CACHE_HOME:-$HOME/.cache}/minpinarchive-tests

NC_IMAGE=${MPA_NC_IMAGE:-docker.io/library/nextcloud@sha256:8c1f902eaa3790823facb734357a6697d606ef483a19a9db2b4999635085cfe1} # 35.0.4 apache
DOVECOT_IMAGE=docker.io/dovecot/dovecot@sha256:9d18926dae1304cc7daff288c62bb85dbb438375bfa52ee025c47d6eed1863bd # 2.4.5
# Has the browsers but not Playwright itself, which comes from the Python wheel: that holds Node and the library.
BROWSER_IMAGE=mcr.microsoft.com/playwright/python@sha256:3bf4f79ee1a783259b966e0b6f5ec2275c50090afdcb08b12bb4cc03d53396d0 # v1.66.0-noble
PLAYWRIGHT_URL=https://files.pythonhosted.org/packages/ac/30/4b038b65230a3a1775469c45b8329fff12edd1732b31a3af5af4a38ca6ab/playwright-1.66.0-py3-none-manylinux1_x86_64.whl
PLAYWRIGHT_SHA256=1c761e39d5b665e38d99abf939781ea41d4d23a18c161683816c353d9726a143
PG_IMAGE=docker.io/library/postgres:18
MAIL_VERSION=6.0.0
MAIL_URL=https://github.com/nextcloud-releases/mail/releases/download/v$MAIL_VERSION/mail-v$MAIL_VERSION.tar.gz
MAIL_SHA256=d4ecd74ad21c975cbb4a38dedee2be9b3188198d0660646935c202441235235c

CONTAINERS=(nc dovecot pg sink browser)
VOLUMES=(nc mail pg)

say() { echo "== $(date +%T) $*"; }
die() { echo "ERROR: $*" >&2; exit 1; }

leftovers() {
	local n
	for n in "${CONTAINERS[@]}"; do if podman container exists "$PREFIX$n"; then echo "container $PREFIX$n"; fi; done
	for n in "${VOLUMES[@]}"; do if podman volume exists "$PREFIX$n"; then echo "volume $PREFIX$n"; fi; done
	if podman network exists "${PREFIX}net"; then echo "network ${PREFIX}net"; fi
}

# Removes only the exact names this script creates.
down() {
	local n
	for n in "${CONTAINERS[@]}"; do podman rm -f -v -t 2 --ignore "$PREFIX$n" >/dev/null 2>&1 || true; done
	for n in "${VOLUMES[@]}"; do podman volume rm -f "$PREFIX$n" >/dev/null 2>&1 || true; done
	podman network rm -f "${PREFIX}net" >/dev/null 2>&1 || true
	rm -rf "$OUT/tls" "$OUT/env" "$OUT/playwright"
	[ -z "$(leftovers)" ] || { echo "ERROR: could not remove:"; leftovers; return 1; }
}

# until_ok SECONDS WHAT COMMAND... : poll until COMMAND succeeds
until_ok() {
	local end=$((SECONDS + $1)) what=$2; shift 2
	until "$@" >/dev/null 2>&1; do
		[ $SECONDS -lt $end ] || die "timed out waiting for $what"
		sleep 0.5
	done
}

# Logs go to a file: journald drops lines above its rate limit, and some checks count on every line.
run() { podman run --log-driver=k8s-file --pull="$PULL" -d --name "$PREFIX$1" --network "${PREFIX}net" "${@:2}" >/dev/null; }
occ() { podman exec -u www-data "${PREFIX}nc" php occ "$@"; }
port() { podman port "${PREFIX}$1" "$2/tcp" | head -1 | sed 's/.*://'; }

make_tls() {
	# A throwaway CA and server certificate, so that certificate checks stay on in the tests.
	mkdir -p "$OUT/tls"; cd "$OUT/tls"
	openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj '/CN=Throwaway test CA' -keyout ca.key -out ca.crt 2>/dev/null
	openssl req -newkey rsa:2048 -nodes -subj '/CN=archive-imap' -keyout key.pem -out server.csr 2>/dev/null
	openssl x509 -req -in server.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 2 \
		-extfile <(echo 'subjectAltName=DNS:archive-imap') -out cert.pem 2>/dev/null
	chmod 644 key.pem # the Dovecot image does not run as root
	cd - >/dev/null
}

start_dovecot() { # arguments: extra podman options
	local f mounts=()
	for f in dovecot.conf users masters; do mounts+=(-v "$TESTS/dovecot/$f:/etc/dovecot/$f:ro,z"); done
	for f in cert.pem key.pem; do mounts+=(-v "$OUT/tls/$f:/etc/dovecot/$f:ro,z"); done
	# The second name is not in the certificate; a check uses it to prove names are verified.
	run dovecot --network-alias archive-imap --network-alias wrong-name-imap "${mounts[@]}" "$@" \
		-v "${PREFIX}mail:/srv/vmail" -p 127.0.0.1::31143 "$DOVECOT_IMAGE"
	until_ok 60 Dovecot python3 "$TESTS/seed.py" ping "$(port dovecot 31143)"
}

download() { # download URL SHA256 FILE: keeps the file in the cache
	mkdir -p "$CACHE"
	if ! echo "$2  $3" | sha256sum -c --status 2>/dev/null; then
		curl -fsSL --retry 3 -m 300 -o "$3.part" "$1"
		echo "$2  $3.part" | sha256sum -c --status || die "checksum mismatch: $1"
		mv "$3.part" "$3"
	fi
}

fetch_playwright() {
	local wheel=$CACHE/playwright-${PLAYWRIGHT_SHA256:0:12}.whl
	download "$PLAYWRIGHT_URL" "$PLAYWRIGHT_SHA256" "$wheel"
	mkdir -p "$OUT/playwright"
	python3 -I -m zipfile -e "$wheel" "$OUT/playwright"
	chmod 755 "$OUT/playwright/playwright/driver/node"
}

fetch_mail() {
	local tar=$CACHE/mail-v$MAIL_VERSION.tar.gz
	download "$MAIL_URL" "$MAIL_SHA256" "$tar"
	podman cp "$tar" "${PREFIX}nc:/tmp/mail.tar.gz"
	podman exec "${PREFIX}nc" sh -ec 'mkdir -p custom_apps && tar -xzf /tmp/mail.tar.gz -C custom_apps && rm /tmp/mail.tar.gz'
}

up() {
	[ -z "$(leftovers)" ] || { leftovers; die "already exists; remove with: MPA_PREFIX=$PREFIX $0 --down"; }
	trap 'rc=$?; if ! down; then rc=1; fi; exit $rc' EXIT
	trap 'exit 130' INT TERM HUP
	rm -rf "$OUT"; mkdir -p "$OUT"
	fetch_playwright
	say "starting containers"
	make_tls
	podman network create "${PREFIX}net" >/dev/null
	local v; for v in "${VOLUMES[@]}"; do podman volume create "$PREFIX$v" >/dev/null; done
	start_dovecot # without the ACL: seeding needs the append right customers do not have
	run pg --network-alias db -v "${PREFIX}pg:/var/lib/postgresql" \
		-e POSTGRES_USER=nc -e POSTGRES_PASSWORD=synthetic-db-password -e POSTGRES_DB=nc "$PG_IMAGE"
	run sink --network-alias sink -v "$TESTS/sink.php:/sink.php:ro,z" --entrypoint php "$NC_IMAGE" /sink.php
	python3 "$TESTS/seed.py" seed "$(port dovecot 31143)"
	podman rm -f -t 2 "${PREFIX}dovecot" >/dev/null
	start_dovecot -v "$TESTS/dovecot/acl.conf:/etc/dovecot/acl.conf:ro,z"
	# Over TCP: the image's first-boot server listens on the socket only, then restarts.
	until_ok 90 PostgreSQL podman exec "${PREFIX}pg" pg_isready -h 127.0.0.1 -U nc -d nc

	say "installing Nextcloud"
	run nc --network-alias nextcloud -v "${PREFIX}nc:/var/www/html" -p "127.0.0.1:${MPA_WEB_PORT:-}:80" \
		-v "$TESTS/test.ini:/usr/local/etc/php/conf.d/zz-test.ini:ro,z" \
		-v "$OUT/tls/ca.crt:/usr/local/share/ca-certificates/throwaway-test-ca.crt:ro,z" \
		-e POSTGRES_HOST=db -e POSTGRES_USER=nc -e POSTGRES_PASSWORD=synthetic-db-password -e POSTGRES_DB=nc \
		-e NEXTCLOUD_ADMIN_USER=admin -e NEXTCLOUD_ADMIN_PASSWORD='Nc-Synth-admin-Pw!7x' \
		-e NEXTCLOUD_TRUSTED_DOMAINS='127.0.0.1 nextcloud' "$NC_IMAGE"
	local web; web=http://127.0.0.1:$(port nc 80)
	until_ok 300 Nextcloud sh -c "curl -sf -m 5 $web/status.php | grep -q '\"installed\":true'"
	podman exec "${PREFIX}nc" update-ca-certificates >/dev/null 2>&1

	say "installing Mail $MAIL_VERSION and the add-on"
	fetch_mail
	# Stand-ins for routes a later Mail version might add; see 20-routes.py.
	podman cp "$TESTS/probe/ArchiveProbeController.php" "${PREFIX}nc:/var/www/html/custom_apps/mail/lib/Controller/"
	podman exec -i "${PREFIX}nc" php < "$TESTS/probe/add-method.php"
	podman cp "$APP_DIR" "${PREFIX}nc:/var/www/html/custom_apps/minpinarchive"
	podman cp "$TESTS/signin" "${PREFIX}nc:/var/www/html/custom_apps/mpasignin" # off until 46-outage.sh
	podman exec "${PREFIX}nc" chown -R www-data: custom_apps
	{
		occ background:cron
		occ app:disable firstrunwizard # its dialog would cover the page in browser checks
		occ config:system:set has_internet_connection --type=boolean --value=false # else cron.php waits for update servers
		occ config:system:set allow_local_remote_servers --type=boolean --value=true # the test servers have private addresses
		occ config:app:set core mail_providers_enabled --type=boolean --value=false # see the README
		occ config:system:set minpinarchive.imap_host --value=archive-imap
		occ config:system:set minpinarchive.imap_port --type=integer --value=31993
		occ config:system:set minpinarchive.imap_ssl --value=ssl
		occ config:system:set minpinarchive.broker_token_sha256 --value="$(printf %s 'Synth-broker-token-1-aaaaaaaaaaaaaaaa' | sha256sum | cut -d' ' -f1)"
		occ app:enable mail
		occ config:app:set mail allow_new_mail_accounts --type=boolean --value=false # see the README
		occ app:enable minpinarchive
		local u; for u in alice bob dave; do
			podman exec -u www-data -e OC_PASS="Nc-Synth-$u-Pw!7x" "${PREFIX}nc" php occ user:add --password-from-env "$u"
		done
	} > "$OUT/install.log" 2>&1 || { tail -20 "$OUT/install.log"; die "installation failed"; }
	occ router:list mail --output=json > "$OUT/routes.json" 2>/dev/null

	printf '%s=%q\n' PREFIX "$PREFIX" OUT "$OUT" TESTS "$TESTS" WEB "$web" \
		IMAP_PORT "$(port dovecot 31143)" APP_DIR "$APP_DIR" PULL "$PULL" BROWSER_IMAGE "$BROWSER_IMAGE" > "$OUT/env"
}

# A check prints "PLAN n", then one PASS or FAIL line for each assertion. It counts as
# passed only if it exits 0, prints no FAIL and exactly n PASS lines.
checks() {
	local name f log plan pass fail rc started bad=0 total=0 failed=0
	set -a; . "$OUT/env"; set +a
	for name in "$@"; do
		f=$(find "$TESTS/checks" -name "$name.*" ! -name '*.pyc'); [ -f "$f" ] || die "no single check named $name"
		log=$OUT/$name.log; started=$SECONDS; rc=0
		case $f in *.py) python3 -B "$f" ;; *) bash "$f" ;; esac > "$log" 2>&1 || rc=$?
		plan=$(sed -n 's/^PLAN //p' "$log" | head -1); pass=$(grep -c '^PASS ' "$log" || true); fail=$(grep -c '^FAIL ' "$log" || true)
		total=$((total + pass)); failed=$((failed + fail))
		if [ $rc -eq 0 ] && [ "$fail" -eq 0 ] && [ -n "$plan" ] && [ "$pass" -eq "$plan" ]; then
			echo "ok      $name: $pass passed ($((SECONDS - started)) s)"
		else
			bad=$((bad + 1))
			echo "NOT OK  $name: exit $rc, planned ${plan:-none}, passed $pass, failed $fail; see $log"
			grep '^FAIL ' "$log" | head -20 || true
		fi
	done
	[ $# -gt 0 ] || bad=1
	echo "SUMMARY checks=$# not-ok=$bad pass=$total fail=$failed"
	[ $bad -eq 0 ]
}

case ${1:-} in
	--down) down ;;
	--check)
		shift; [ -f "$OUT/env" ] || die "no kept stack; start one with $0 --keep"
		[ $# -gt 0 ] || die "name at least one check"
		checks "$@" ;;
	--keep | '')
		for tool in podman curl openssl python3 sha256sum; do command -v $tool >/dev/null || die "$tool is needed"; done
		up
		mapfile -t all < <(cd "$TESTS/checks" && ls [0-9]* | sed 's/\.[^.]*$//')
		say "running ${#all[@]} checks"
		rc=0; checks "${all[@]}" || rc=1
		if [ "${1:-}" = --keep ]; then
			trap - EXIT; . "$OUT/env"
			say "stack kept at $WEB (users alice, bob, dave, admin; password Nc-Synth-<user>-Pw!7x)"
			say "remove it with: MPA_PREFIX=$PREFIX $0 --down"
		else
			down || rc=1; trap - EXIT
			say "removed containers, volumes and network"
		fi
		[ $rc -eq 0 ] && echo "RESULT: PASS" || echo "RESULT: FAIL"
		exit $rc ;;
	*) sed -n '5,21p' "$0"; exit 2 ;;
esac
