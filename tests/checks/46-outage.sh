# SPDX-FileCopyrightText: 2026 MinPin
# SPDX-License-Identifier: AGPL-3.0-or-later
# While the sign-in app is off its users look deleted. Nothing may be erased for that; the broker can list and erase them.
. "$TESTS/lib.sh"
plan 23
fresh
ERIN='{"email":"erin@example.test","imapUser":"bob@example.test","password":"Synth-bob-pw-2"}'
signin() { occ "app:$1" mpasignin >/dev/null; }
known() { [ "$(unknown)" = "2" ]; }
gone() { [ "$(unknown)" = "2 erin" ]; }
can_put() { case $(code PUT erin -d "$ERIN") in 20[01]) ;; *) false ;; esac; }
# Everything of erin's, without the times Mail's jobs change
state() { sql "select (select md5(v::text) from oc_minpinarchive_vault v where uid='erin')||' '||(select count(*) from oc_mail_accounts where user_id='erin')||' '||(select count(*) from oc_mail_messages m join oc_mail_mailboxes b on b.id=m.mailbox_id where b.account_id=$E)
	||' '||(select md5(string_agg(t::text, ',' order by id)) from oc_mail_tags t where user_id='erin')||' '||(select count(*) from oc_mail_trusted_senders where user_id='erin')
	||' '||(select count(*) from oc_mail_smime_certificates where user_id='erin')||' '||(select count(*) from oc_mail_message_tags l join oc_mail_tags t on t.id=l.tag_id where t.user_id='erin')"; }

echo "-- 1. a user of the sign-in app"
signin enable; wait_for can_put; E=$(account erin); occ mail:account:sync "$E" >/dev/null
sql "insert into oc_mail_trusted_senders (email, user_id, type) values ('friend@example.test', 'erin', 'individual'); insert into oc_mail_smime_certificates (user_id, email_address, certificate, private_key) values ('erin', 'erin@example.test', 'synthetic', 'synthetic');
	update oc_mail_messages set message_id='<erin@example.test>' where mailbox_id=$(mailbox "$E") and subject='Quarterly pangolin report';
	insert into oc_mail_message_tags (imap_message_id, tag_id) select '<erin@example.test>', id from oc_mail_tags where user_id='erin' and imap_label='\$label1'"
# Nextcloud adds this row when it first stores a profile and removes it when it deletes the user. Mail's daily job takes the tags of users without one.
sql "insert into oc_accounts (uid, data) select 'erin', '{}' where not exists (select 1 from oc_accounts where uid='erin')"
occ mail:clean-up >/dev/null
BEFORE=$(state)
ok "control: the mail is there" 33 "$(inbox_count "$E")"
ok "control: so is the rest" "1 1" "$(cut -d' ' -f5,6 <<<"$BEFORE")"
ok "two accounts, no user unknown" 2 "$(unknown)"

echo "-- 2. the sign-in app is off"
signin disable; wait_for gone
ok "Nextcloud does not know the user" 404 "$(code PUT erin -d "$ERIN")"
ok "the list names that user only" "2 erin" "$(unknown)"
LIST=$APPS/minpinarchive/api/v1/unknown-users
ok "with account and address" "{\"managed\":2,\"unknownToNextcloudNow\":[{\"uid\":\"erin\",\"accountId\":$E,\"email\":\"erin@example.test\"}]}" "$(curl -s -H "X-MinPin-Broker-Token: $TOKEN" "$LIST")"
ok "not without the token" 401 "$(curl -s -o /dev/null -w '%{http_code}' "$LIST")"
unthrottle
ok "nor by another method" 405 "$(curl -s -o /dev/null -w '%{http_code}' -X DELETE -H "X-MinPin-Broker-Token: $TOKEN" "$LIST")"
ok "no job of this app is registered" 0 "$(sql "select count(*) from oc_jobs where class like 'OCA\\\\MinpinArchive%'")"
for i in 1 2; do
	sql 'update oc_jobs set last_run=0, last_checked=0, reserved_at=0'
	podman exec -u www-data "${PREFIX}nc" php -f cron.php >/dev/null 2>&1; ok "cron.php ends normally, run $i" 0 $?
	ok "and has erased nothing, run $i" "$BEFORE" "$(state)"
done
ok "the status still answers" true "$(broker GET erin | json intact)"

echo "-- 3. it is back"
signin enable; wait_for known
ok "no user is unknown" 2 "$(unknown)"
ok "everything is as before" "$BEFORE" "$(state)"
ok "the login works" true "$(broker GET 'erin?verify=1' | json login)"

echo "-- 4. off again, and the broker knows that this user was deleted"
signin disable; wait_for gone
ok "DELETE works without the user" true "$(broker DELETE erin | json removed)"
ok "no password left" 0 "$(sql "select count(*) from oc_minpinarchive_vault where uid='erin'")"
ok "no folder or message left" "0 0" "$(sql "select count(*) from oc_mail_mailboxes where account_id=$E") $(sql "select count(*) from oc_mail_messages m where not exists (select 1 from oc_mail_mailboxes b where b.id=m.mailbox_id)")"
D=$(podman exec "${PREFIX}pg" pg_dump -U nc -d nc --data-only -t 'oc_mail_*' -t 'oc_minpinarchive_*')
ok "no line of Mail's tables or ours names the user" "1 0" "$(grep -c 'dump complete' <<<"$D") $(grep -ci erin <<<"$D")"
ok "the list is empty" 1 "$(unknown)"
ok "the other account works" true "$(broker GET 'alice?verify=1' | json login)"
finish
