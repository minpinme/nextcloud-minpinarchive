# SPDX-FileCopyrightText: 2026 MinPin
# SPDX-License-Identifier: AGPL-3.0-or-later
# Mail offers its accounts to other apps for sending. Nextcloud uses that for calendar invitations, unless
# mail_providers_enabled is off. Part 1 saves a real event over CalDAV, which the Calendar app does too.
# Part 2 calls the interface directly, as another app might.
. "$TESTS/lib.sh"
plan 17
fresh
A=$(account alice)
DAV=$WEB/remote.php/dav/calendars/alice
providers() { occ config:app:set core mail_providers_enabled --type=boolean --value="$1" >/dev/null; }
outbox() { sql "select count(*) from oc_mail_local_messages where account_id=$1"; }
dav() { curl -s -m 60 -u 'alice:Nc-Synth-alice-Pw!7x' "$@"; }
invite() { # invite NAME: saves an event with one guest from outside; sets HTTP and STATUS
	HTTP=$(dav -o /dev/null -w '%{http_code}' -X PUT -H 'Content-Type: text/calendar' --data-binary @- "$DAV/mpa/$1.ics" <<ICS
BEGIN:VCALENDAR
VERSION:2.0
PRODID:-//test//test//EN
BEGIN:VEVENT
UID:$1
DTSTAMP:20260101T000000Z
DTSTART:20400101T100000Z
DTEND:20400101T110000Z
SUMMARY:Synthetic meeting
ORGANIZER;CN=Alice:mailto:alice@example.test
ATTENDEE;RSVP=TRUE;PARTSTAT=NEEDS-ACTION:mailto:outsider@example.test
END:VEVENT
END:VCALENDAR
ICS
)
	STATUS=$(dav "$DAV/mpa/$1.ics" | tr -d '\r\n ' | grep -o 'SCHEDULE-STATUS="\?[0-9.]*' | grep -o '[0-9.]*$'); }
occ user:setting alice settings email alice@example.test >/dev/null
dav -X DELETE "$DAV/mpa" -o /dev/null; dav -X MKCALENDAR "$DAV/mpa" -o /dev/null

echo "-- 1. calendar invitations"
ok "the test server has the setting off" false "$(occ config:app:get core mail_providers_enabled | sed 's/^0*$/false/')"
invite "off-$RANDOM$RANDOM"
ok "event saved" 201 "$HTTP"
ok "no outbox row" 0 "$(outbox "$A")"
ok "the event says that the invitation failed" 5.0 "$STATUS"
occ config:app:delete core mail_providers_enabled >/dev/null; sleep 5 # Apache keeps app settings for a few seconds
invite "on-$RANDOM$RANDOM"
ok "control: default setting, event saved" 201 "$HTTP"
ok "control: Mail was used, there is an outbox row" 1 "$(outbox "$A")"
ok "control: and the event says sent, although nothing was" 1.1 "$STATUS"
providers false
sql "delete from oc_mail_local_messages where account_id=$A"

echo "-- 2. another app calls the interface"
# With no Sent folder Mail gives up before it connects, so point it at one to test the pinned server.
send() { sql "update oc_mail_mailboxes set special_use='[\"sent\"]' where id=$3; update oc_mail_accounts set sent_mailbox_id=${3} where id=$2"; mark; probe send "$1" "$2" "$1@example.test" >/dev/null; }
send alice "$A" "$(mailbox "$A")"
ok "nothing reached the fake server" 0 "$(seen | wc -l)"
ok "the message stays unsent in the outbox" 1 "$(outbox "$A")"
ok "marked as failed" yes "$([ "$(sql "select status from oc_mail_local_messages where account_id=$A")" != 0 ] && echo yes || echo no)"
ok "the customer cannot list the outbox" 403 "$(mail alice GET /api/outbox)"
ok "nor send from it" 403 "$(mail alice POST "/api/outbox/$(sql "select id from oc_mail_local_messages where account_id=$A")")"
sql 'update oc_jobs set last_run=0, last_checked=0, reserved_at=0'
podman exec -u www-data "${PREFIX}nc" php -f cron.php >/dev/null 2>&1
ok "cron does not send it either" 1 "$(outbox "$A")"
ok "erase" 200 "$(code DELETE alice)"
ok "erase clears the outbox" 0 "$(outbox "$A")"
addon disable
occ mail:account:create dave Dave dave@example.test archive-imap 31993 ssl bob@example.test Synth-bob-pw-2 sink 2143 none dave Synth-smtp-pw-3 >/dev/null; D=$(account dave)
occ mail:account:sync "$D" >/dev/null
send dave "$D" "$(mailbox "$D")"
ok "control: a stock account does connect to its SMTP server" yes "$(heard connected)"
sql "delete from oc_mail_local_messages where account_id=$D; delete from oc_mail_accounts where id=$D"
addon enable
ok "the setting is off again" false "$(occ config:app:get core mail_providers_enabled | sed 's/^0*$/false/')"
finish
