# SPDX-FileCopyrightText: 2026 MinPin
# SPDX-License-Identifier: AGPL-3.0-or-later
# Without a Sieve password, Mail gives the Sieve server the IMAP password. The probe calls Mail's classes
# directly, so only the vault and the pinned settings stand in the way, not the locked routes.
. "$TESTS/lib.sh"
plan 22
fresh
A=$(account alice)
SETTINGS="sieve_host='sink', sieve_port=4190, sieve_ssl_mode='none', sieve_user=null, sieve_password=null"
sieve() { seen | grep -A9 'connected sieve' >/dev/null && echo yes || echo no; }

echo "-- 1. control: stock Mail"
addon disable
occ mail:account:create dave Dave dave@example.test archive-imap 31993 ssl bob@example.test Synth-bob-pw-2 smtp.invalid 25 none none none >/dev/null; D=$(account dave)
sql "update oc_mail_accounts set sieve_enabled=true, $SETTINGS where id=$D"
mark; probe sieve dave "$D" >/dev/null
ok "control: the Sieve server is contacted" yes "$(sieve)"
ok "control: and receives the IMAP password" yes "$(heard 'decoded: .*Synth-bob-pw-2')"

echo "-- 2. the add-on, settings written by SQL"
addon enable
sql "delete from oc_mail_accounts where id=$D"
try() { # try WHAT EXTRA-SQL
	sql "update oc_mail_accounts set $SETTINGS, $2 where id=$A"; mark
	local out; out=$(probe sieve alice "$A")
	ok "$1: the add-on refuses the IMAP login" "imap withheld" "$(head -1 <<<"$out")"
	ok "$1: the Sieve server is contacted" yes "$(sieve)"
	ok "$1: with the placeholder" yes "$(heard 'decoded: .*managed-by-minpinarchive')"
	ok "$1: never with the password" no "$(heard Synth-alice)"
	code PUT alice -d "$ALICE" >/dev/null
}
try "enabled" "sieve_enabled=true"
try "host set but not enabled" "sieve_enabled=false"

echo "-- 3. the settings change after an IMAP login in the same process"
mark; O=$(probe sieve-late alice "$A" "update oc_mail_accounts set sieve_enabled=true, $SETTINGS where id=$A")
ok "the IMAP login worked, so the password was in memory" "imap connected" "$(head -1 <<<"$O")"
ok "the Sieve server is contacted" yes "$(sieve)"
ok "with the placeholder" yes "$(heard 'decoded: .*managed-by-minpinarchive')"
ok "never with the password" no "$(heard Synth-alice)"
ok "broker repairs the settings" 200 "$(code PUT alice -d "$ALICE")"
ok "no Sieve host is left" "f|" "$(sql "select sieve_enabled, sieve_host from oc_mail_accounts where id=$A")"

echo "-- 4. add-on off"
addon disable
sql "update oc_mail_accounts set sieve_enabled=true, $SETTINGS, inbound_host='sink', inbound_port=2143, inbound_ssl_mode='none', outbound_host='sink', outbound_port=2143, sent_mailbox_id=$(mailbox "$A") where id=$A"
mark; probe sieve alice "$A" >/dev/null; probe send alice "$A" alice@example.test >/dev/null
ok "the Sieve server is contacted" yes "$(sieve)"
ok "so is the IMAP or SMTP server" yes "$(heard 'connected$')"
ok "with the placeholder" yes "$(heard 'decoded: .*managed-by-minpinarchive')"
ok "never with the password" no "$(heard Synth-alice)"
addon enable
ok "broker repairs the account" 200 "$(code PUT alice -d "$ALICE")"
ok "the archive works again" true "$(broker GET 'alice?verify=1' | json login)"
finish
