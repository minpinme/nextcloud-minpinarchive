# SPDX-FileCopyrightText: 2026 MinPin
# SPDX-License-Identifier: AGPL-3.0-or-later
# With every debug option on, neither the mailbox password nor the broker token is written or answered anywhere.
. "$TESTS/lib.sh"
plan 24
fresh
SECRET=Synth-alice-pw-1 WRONG=Synth-wrong-pw-8 BAD_TOKEN=Synth-broker-token-9-bbbbbbbbbbbbbbbb
PLANT=Synth-planted-value-5
TRACE=$OUT/secrets; rm -rf "$TRACE"; mkdir -p "$TRACE"
debug() { occ config:system:set loglevel --type=integer --value="$1" >/dev/null
	for k in debug app.mail.debug; do occ config:system:set $k --type=boolean --value="$2" >/dev/null; done; }
collect() { # copies of everything written since the check started
	podman exec "${PREFIX}nc" tail -n "+$((FROM + 1))" data/nextcloud.log > "$TRACE/nextcloud.log"
	podman logs --since "$SINCE" "${PREFIX}nc" > "$TRACE/web.log" 2>&1
	podman exec "${PREFIX}nc" sh -c 'cat data/mail-*.log' > "$TRACE/mail-debug.log" 2>/dev/null
}
# found VALUE FILE: as it is, URL-encoded, in base64, or in a base64 SASL answer (user NUL user NUL password)
found() { python3 - "$1" "$TRACE/$2" <<'PY'
import base64, re, sys
value, data = sys.argv[1].encode(), open(sys.argv[2], "rb").read()
hit = value in data
for text in set(re.findall(rb"[A-Za-z0-9+/]{16,}={0,2}", data)):
    for skip in range(4):
        part = text[skip:]
        hit = hit or value in base64.b64decode(part[: len(part) // 4 * 4] or b"", validate=False)
print("yes" if hit else "no")
PY
}
call() { curl -s -i -m 60 -H 'Content-Type: application/json' -H 'Accept: application/json' "$@" >> "$TRACE/responses"; }
api() { call -H "X-MinPin-Broker-Token: $TOKEN" "$@"; }
B=$APPS/minpinarchive/api/v1/accounts/alice
as_alice() { call -u 'alice:Nc-Synth-alice-Pw!7x' -H 'OCS-APIRequest: true' "$APPS/mail$1" "${@:2}"; }

code DELETE alice >/dev/null
podman exec "${PREFIX}nc" sh -c 'rm -f data/mail-*.log'
debug 0 true; sleep 3
FROM=$(podman exec "${PREFIX}nc" sh -c 'wc -l < data/nextcloud.log'); SINCE=$(date +%s)
api -X PUT "$B" -d "$ALICE"; A=$(account alice)                              # provisioning
api -X PUT "$B" -d '{"email":"alice@example.test","password":"'$SECRET'"}'   # refused: no user
occ mail:account:sync -f "$A" > "$TRACE/occ" 2>&1                            # synchronization
as_alice "/api/mailboxes/$(mailbox "$A")/sync" -X POST -d '{"ids":[]}'
as_alice "/api/accounts/$A"; as_alice /api/accounts; as_alice /; as_alice "/api/accounts/$A/test"
api "$B?verify=1"
call "$B" -H "X-MinPin-Broker-Token: $BAD_TOKEN"; unthrottle                 # wrong token
api -X PUT "$B/password" -d '{"password":"'$WRONG'"}'; api "$B?verify=1"      # wrong password
occ mail:account:sync -f "$A" >> "$TRACE/occ" 2>&1
as_alice "/api/mailboxes/$(mailbox "$A")/sync" -X POST -d '{"ids":[]}'
api -X PUT "$B/password" -d '{"password":"'$SECRET'"}'
sql "update oc_mail_accounts set inbound_host='sink' where id=$A"            # altered account
as_alice "/api/mailboxes/$(mailbox "$A")/sync" -X POST -d '{"ids":[]}'; occ mail:account:sync -f "$A" >> "$TRACE/occ" 2>&1
sql "alter table oc_minpinarchive_vault rename to mpa_away"                  # database errors with the password at hand
api -X PUT "$B" -d "$ALICE"; api -X PUT "$B/password" -d '{"password":"'$SECRET'"}'
sql "alter table mpa_away rename to oc_minpinarchive_vault"
api -X PUT "$B" -d "$ALICE"; api -X DELETE "$B"                              # erase
collect

ok "debug lines were logged" yes "$(yesno grep -q '"level":0' "$TRACE/nextcloud.log")"
ok "Mail's connection log was written" yes "$(yesno grep -q 'alice@example.test' "$TRACE/mail-debug.log")"
ok "the failed login was logged" yes "$(yesno grep -q AUTHENTICATIONFAILED "$TRACE/mail-debug.log")"
ok "the database errors were logged" 2 "$(grep -c 'Archive broker call failed' "$TRACE/nextcloud.log")"
ok "the web server logged the calls" yes "$(yesno grep -q 'PUT /index.php/apps/minpinarchive' "$TRACE/web.log")"
for f in nextcloud.log web.log mail-debug.log responses occ; do
	ok "$f: no password" no "$(found $SECRET $f)"
	ok "$f: no wrong password" no "$(found $WRONG $f)"
	ok "$f: no token" no "$(found "$TOKEN" $f)$(found $BAD_TOKEN $f | sed 's/no//')"
done

echo "-- control: the same search finds a planted value"
probe log alice "a $(printf 'x\0x\0%s' $PLANT | base64) b"
curl -s -o /dev/null "$WEB/index.php/login?planted=$PLANT"
api -X PUT "$B" -d "{\"email\":\"$PLANT@example.test\",\"imapUser\":\"alice@example.test\",\"password\":\"$SECRET\"}"
occ mail:account:sync -f "$(account alice)" >/dev/null 2>&1
podman exec -u www-data "${PREFIX}nc" sh -c "echo $PLANT >> data/mail-alice-$(account alice)-imap.log"
collect
for f in nextcloud.log web.log mail-debug.log responses; do ok "control: $f" yes "$(found $PLANT $f)"; done
debug 2 false
podman exec "${PREFIX}nc" sh -c 'rm -f data/mail-*.log'
finish
