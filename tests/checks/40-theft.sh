# SPDX-FileCopyrightText: 2026 MinPin
# SPDX-License-Identifier: AGPL-3.0-or-later
# Can a customer make the server hand their mailbox password to a server they control?
# Part 1 is the control: with stock Mail the attack works, so a silent fake server later means something.
. "$TESTS/lib.sh"
plan 45
fresh
repoint() { echo "{\"accountName\":\"A\",\"emailAddress\":\"$1@example.test\",\"imapHost\":\"sink\",\"imapPort\":2143,\"imapSslMode\":\"none\",\"imapUser\":\"stolen\",\"smtpHost\":\"sink\",\"smtpPort\":2143,\"smtpSslMode\":\"none\",\"smtpUser\":\"x\"}"; }
SIEVE='{"sieveEnabled":true,"sieveHost":"sink","sievePort":2143,"sieveUser":"","sievePassword":"","sieveSslMode":"none"}'
job() { occ background-job:list -c 'OCA\Mail\BackgroundJob\SyncJob' --output=json 2>/dev/null | python3 -c "import json,sys
for j in json.load(sys.stdin):
    if json.loads(j['argument'])['accountId'] == $1: print(j['id'])"; }
# Everything that makes Mail connect: the background job, a forced sync, the page's own calls.
connect() { local j b; for j in $(job "$2"); do occ background-job:execute --force-execute "$j"; done; occ mail:account:sync -f "$2"
	b=$(mailbox "$2"); [ -z "$b" ] || mail "$1" POST "/api/mailboxes/$b/sync" -d '{"ids":[]}'; mail "$1" GET "/api/accounts/$2/test"; } >/dev/null 2>&1

echo "-- 1. control: add-on off, stock account"
A=$(account alice); addon disable
occ mail:account:create dave Dave dave@example.test archive-imap 31993 ssl bob@example.test Synth-bob-pw-2 smtp.invalid 25 none none none >/dev/null
X=$(account dave); mark
ok "control: stock Mail accepts the new server" 200 "$(mail dave PUT "/api/accounts/$X" -d "$(repoint dave)")"
connect dave "$X"
ok "control: the fake server receives the real password" yes "$(yesno grep -q Synth-bob-pw-2 <(seen))"
sql "delete from oc_mail_accounts where id=$X"

echo "-- 2. add-on on, managed account"
addon enable; mark
ok "changing the server is refused" 403 "$(mail alice PUT "/api/accounts/$A" -d "$(repoint alice)")"
ok "changing the Sieve server is refused" 403 "$(mail alice PUT "/api/sieve/account/$A" -d "$SIEVE")"
ok "adding an account is refused" 403 "$(mail alice POST /api/accounts -d "$(repoint alice)")"
ok "deleting the account is refused" 403 "$(mail alice DELETE "/api/accounts/$A")"
ok "a sync job exists" yes "$([ -n "$(job "$A")" ] && echo yes || echo no)"
connect alice "$A"
ok "the fake server heard nothing" 0 "$(seen | wc -l)"
ok "the account still works" true "$(broker GET 'alice?verify=1' | json login)"

echo "-- 3. add-on on, row changed behind its back"
tamper() { # tamper WHAT SQL-ASSIGNMENTS
	sql "update oc_mail_accounts set $2 where id=$A"; mark
	ok "$1 changed: reported" false "$(broker GET alice | json intact)"
	connect alice "$A"
	ok "$1 changed: the password is withheld" withheld "$(probe imap alice "$A")"
	ok "$1 changed: the fake server heard nothing" 0 "$(seen | wc -l)"
	ok "$1 changed: broker repairs it" 200 "$(code PUT alice -d "$ALICE")"
}
tamper "whole endpoint" "inbound_host='sink',inbound_port=2143,inbound_ssl_mode='none'"
tamper "host" "inbound_host='sink'"
tamper "encryption" "inbound_ssl_mode='none'"
tamper "IMAP user" "inbound_user='bob@example.test'"
tamper "SMTP host" "outbound_host='sink',outbound_port=2143"
tamper "Sieve host" "sieve_enabled=true,sieve_host='sink',sieve_port=2143,sieve_ssl_mode='none'"
ok "login works after the repairs" true "$(broker GET 'alice?verify=1' | json login)"

echo "-- 4. endpoint configuration"
host() { occ config:system:set minpinarchive.imap_host --value="$1" >/dev/null; }
host wrong-name-imap; code PUT alice -d "$ALICE" >/dev/null
ok "a certificate for another name is refused" false "$(broker GET 'alice?verify=1' | json login)"
host ''; ok "no configured host: broker refuses" 500 "$(code PUT alice -d "$ALICE")"
host archive-imap; occ config:system:set minpinarchive.imap_ssl --value=none >/dev/null
ok "unencrypted endpoint: broker refuses" 500 "$(code PUT alice -d "$ALICE")"
occ config:system:set minpinarchive.imap_ssl --value=ssl >/dev/null
ok "endpoint restored" 200 "$(code PUT alice -d "$ALICE")"

echo "-- 5. add-on off, as after an incompatible upgrade"
addon disable
ok "Mail alone cannot log in" no "$(yesno occ mail:account:sync -f "$A")"
mark; mail alice PUT "/api/accounts/$A" -d "$(repoint alice)" >/dev/null; mail alice PUT "/api/sieve/account/$A" -d "$SIEVE" >/dev/null; connect alice "$A"
ok "the fake server is contacted" yes "$([ "$(seen | wc -l)" -gt 0 ] && echo yes || echo no)"
ok "but never sees the real password" 0 "$(seen | grep -c 'Synth-alice-pw')"
ok "only the placeholder" yes "$(yesno grep -q managed-by-minpinarchive <(seen))"
mail alice DELETE "/api/accounts/$A" >/dev/null

echo "-- 6. add-on on again"
addon enable
ok "status shows the account is gone" false "$(broker GET alice | json present)"
ok "broker recreates it" 201 "$(code PUT alice -d "$ALICE")"
A=$(account alice); occ mail:account:sync "$A" >/dev/null
ok "all 33 inbox messages are back" 33 "$(inbox_count "$A")"
finish
