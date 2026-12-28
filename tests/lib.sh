# SPDX-FileCopyrightText: 2026 MinPin
# SPDX-License-Identifier: AGPL-3.0-or-later
# Sourced by the shell checks. run.sh exports PREFIX, OUT, TESTS, WEB, IMAP_PORT and APP_DIR.
set -u
APPS=$WEB/index.php/apps
TOKEN=Synth-broker-token-1-aaaaaaaaaaaaaaaa
FAILED=0
ALICE='{"email":"alice@example.test","imapUser":"alice@example.test","password":"Synth-alice-pw-1"}'
BOB='{"email":"bob@example.test","imapUser":"bob@example.test","password":"Synth-bob-pw-2"}'

plan() { echo "PLAN $1"; }
ok() { if [ "$2" = "$3" ]; then echo "PASS $1 [$3]"; else echo "FAIL $1: want=$2 got=$3"; FAILED=1; fi; }
finish() { exit "$FAILED"; }
yesno() { if "$@" >/dev/null 2>&1; then echo yes; else echo no; fi; }

occ() { podman exec -u www-data "${PREFIX}nc" php occ "$@"; }
sql() { podman exec "${PREFIX}pg" psql -U nc -d nc -Atqc "$1"; }
# probe ACTION USER ACCOUNT-ID [more]: see probe/cli.php
probe() { podman exec -i -u www-data "${PREFIX}nc" php -- "$@" < "$TESTS/probe/cli.php"; }
# Wrong tokens are throttled for a day; without this the checks would slow each other down.
unthrottle() { sql 'delete from oc_bruteforce_attempts'; }

# broker METHOD PATH [curl options]: body, then the status code on the last line
broker() { local m=$1 p=$2; shift 2; curl -s -m 60 -w '\n%{http_code}' -H "X-MinPin-Broker-Token: $TOKEN" -H 'Content-Type: application/json' -X "$m" "$APPS/minpinarchive/api/v1/accounts/$p" "$@"; }
# The accounts whose user Nextcloud cannot find: "COUNT-OF-ALL uid uid ..."
unknown() { curl -s -m 60 -H "X-MinPin-Broker-Token: $TOKEN" "$APPS/minpinarchive/api/v1/unknown-users" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d["managed"], *[a["uid"] for a in d["unknownToNextcloudNow"]])'; }
code() { broker "$@" | tail -1; }
json() { python3 -c 'import json,sys; print(json.dumps(json.loads(sys.stdin.readline())[sys.argv[1]]))' "$1"; } # first line of stdin
# mail USER METHOD PATH [curl options]: status code; the body goes to $OUT/body
mail() { local u=$1 m=$2 p=$3; shift 3; curl -s -m 60 -o "$OUT/body" -w '%{http_code}' -u "$u:Nc-Synth-$u-Pw!7x" -H 'OCS-APIRequest: true' -H 'Content-Type: application/json' -X "$m" "$APPS/mail$p" "$@"; }

# What the fake server heard since the last mark
mark() { N=$(podman logs "${PREFIX}sink" 2>&1 | grep -c SINK); }
seen() { podman logs "${PREFIX}sink" 2>&1 | grep SINK | tail -n "+$((N + 1))"; }
heard() { if seen | grep "$1" >/dev/null; then echo yes; else echo no; fi; }

account() { sql "select id from oc_mail_accounts where user_id='$1'"; }
mailbox() { sql "select id from oc_mail_mailboxes where account_id=$1 and name='INBOX'"; }
inbox_count() { sql "select count(*) from oc_mail_messages m join oc_mail_mailboxes b on b.id=m.mailbox_id where b.account_id=$1 and b.name='INBOX'"; }

lock_is_on() { broker GET no-such-user | grep -q 'no managed account'; }
lock_is_off() { ! lock_is_on; }
# Apache keeps the old list of enabled apps for a few seconds.
wait_for() { local end=$((SECONDS + 60)); until "$1"; do [ $SECONDS -lt $end ] || { echo "FAIL timed out waiting for $1"; exit 1; }; sleep 0.3; done; }
addon() { occ "app:$1" minpinarchive >/dev/null; if [ "$1" = enable ]; then wait_for lock_is_on; else wait_for lock_is_off; fi; }

setting() { occ config:app:set "$1" "$2" --type=boolean --value="$3" >/dev/null; }

# A known starting point, whatever ran before: add-on on, alice new and synced, no other account.
fresh() {
	occ config:system:set minpinarchive.imap_host --value=archive-imap >/dev/null
	occ config:system:set minpinarchive.broker_token_sha256 --value="$(printf %s "$TOKEN" | sha256sum | cut -d' ' -f1)" >/dev/null
	occ config:system:delete minpinarchive.broker_token_sha256_next >/dev/null
	occ config:system:delete app.mail.verify-tls-peer >/dev/null
	setting core mail_providers_enabled false; setting mail allow_new_mail_accounts false
	unthrottle; addon enable
	local u; for u in alice bob erin; do broker DELETE $u >/dev/null; done
	sql 'delete from oc_mail_accounts'
	occ mail:clean-up >/dev/null
	[ "$(code PUT alice -d "$ALICE")" = 201 ] || { echo "FAIL could not set up alice"; exit 1; }
	occ mail:account:sync "$(account alice)" >/dev/null || { echo "FAIL could not sync alice"; exit 1; }
}

# browser SCRIPT: runs tests/browser/SCRIPT and prints its PASS and FAIL lines
browser() {
	timeout 300 podman run --rm --replace --init --pull="$PULL" --name "${PREFIX}browser" --network "${PREFIX}net" --shm-size 1g \
		-v "$OUT/playwright/playwright/driver:/playwright:ro,z" -v "$TESTS/browser:/browser:ro,z" \
		"$BROWSER_IMAGE" /playwright/node /browser/run.js "$1" http://nextcloud || FAILED=1
}

# imap COMMAND: as alice, on the mail server itself, about the message "Quarterly pangolin report"
imap() { python3 - "$IMAP_PORT" "$@" <<'PY'
import imaplib, sys
c = imaplib.IMAP4("127.0.0.1", int(sys.argv[1])); c.login("alice@example.test", "Synth-alice-pw-1"); c.select("INBOX")
uid = c.search(None, "SUBJECT", "pangolin")[1][0].split()[0]
flags = imaplib.ParseFlags(c.fetch(uid, "(FLAGS)")[1][0])
if sys.argv[2] == "clear":
    if flags := [f for f in flags if f != rb"\Recent"]:
        c.store(uid, "-FLAGS", "(" + b" ".join(flags).decode() + ")")
else:
    print("yes" if sys.argv[2].encode() in flags else "no")
PY
}
