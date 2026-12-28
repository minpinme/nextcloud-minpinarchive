# SPDX-FileCopyrightText: 2026 MinPin
# SPDX-License-Identifier: AGPL-3.0-or-later
# Settings that make Mail delete, move, write or send by itself: of the account, of the server, and labels.
. "$TESTS/lib.sh"
plan 69
fresh
A=$(account alice); INBOX=$(mailbox "$A")
intact() { broker GET alice | json intact; }
row() { sql "select $1 from oc_mail_accounts where id=$A"; }

echo "-- 1. what Mail itself fills in is accepted"
sql "update oc_mail_mailboxes set name='Trash' where account_id=$A and name='Projects/2024'; update oc_mail_mailboxes set special_use='[\"junk\"]' where account_id=$A and name='Projects/2025'"
TRASH=$(sql "select id from oc_mail_mailboxes where account_id=$A and name='Trash'"); JUNK=$(sql "select id from oc_mail_mailboxes where account_id=$A and special_use='[\"junk\"]'")
sql "update oc_mail_accounts set trash_mailbox_id=$TRASH, junk_mailbox_id=$JUNK where id=$A"
ok "a folder with the name of its role, and one with the attribute" true "$(intact)"
ok "the login works" connected "$(probe imap alice "$A")"
ok "PUT keeps them" "200 $TRASH|$JUNK" "$(code PUT alice -d "$ALICE") $(row "trash_mailbox_id||'|'||junk_mailbox_id")"
sql "delete from oc_mail_messages where mailbox_id=$TRASH; delete from oc_mail_mailboxes where id=$TRASH" # the database then clears the setting
ok "a folder that is gone does not lock the customer out" "null true connected" "$(row "coalesce(trash_mailbox_id::text, 'null')") $(intact) $(probe imap alice "$A")"
code DELETE alice >/dev/null; code PUT alice -d "$ALICE" >/dev/null; A=$(account alice)
occ mail:account:sync -f "$A" >/dev/null; occ mail:account:sync -f "$A" >/dev/null; INBOX=$(mailbox "$A")
ok "intact after real synchronizations" true "$(intact)"

echo "-- 2. what a customer could have set while the app was off"
danger() { # danger WHAT COLUMN VALUE RESET-VALUE
	sql "update oc_mail_accounts set $2=$3 where id=$A"
	ok "$1: reported" false "$(intact)"
	ok "$1: the password is withheld" withheld "$(probe imap alice "$A")"
	ok "$1: PUT resets it" "200 $4" "$(code PUT alice -d "$ALICE") $(row "coalesce($2::text, 'null')")"
	ok "$1: the login works again" connected "$(probe imap alice "$A")"
}
danger "Trash retention" trash_retention_days 1 null
for role in trash junk archive snooze sent drafts; do danger "INBOX as $role" "${role}_mailbox_id" "$INBOX" null; done
danger "out-of-office replies" ooo_follows_system true false
danger "invitations to the calendar" imip_create true false
danger "automatic Important flag" classification_enabled true false

echo "-- 3. server settings"
# Apache keeps app settings for a few seconds.
until_code() { local end=$((SECONDS + 30)) c; until c=$(code PUT alice -d "$ALICE"); [ "$c" = "$1" ] || [ $SECONDS -ge $end ]; do sleep 0.5; done; echo "$c"; }
for s in "core mail_providers_enabled" "mail allow_new_mail_accounts"; do
	occ config:app:delete $s >/dev/null # both are true by default
	ok "$s: PUT is refused" 503 "$(until_code 503)"
	ok "$s: and says why" "\"server not ready: $s must be false\"" "$(broker PUT alice -d "$ALICE" | json error)"
	ok "$s: the status reports it" "[\"$s must be false\"]" "$(broker GET alice | json serverProblems)"
	setting $s false
	ok "$s: PUT works again" 200 "$(until_code 200)"
done
ok "the status reports no problem" "[]" "$(broker GET alice | json serverProblems)"
# This one also withholds the password: without the check anyone in between could read it.
occ config:system:set app.mail.verify-tls-peer --type=boolean --value=false >/dev/null
ok "certificate checks off: PUT is refused" 503 "$(until_code 503)"
ok "certificate checks off: the status reports it" '["app.mail.verify-tls-peer must be true"]' "$(broker GET alice | json serverProblems)"
ok "certificate checks off: the account itself is intact" true "$(intact)"
ok "certificate checks off: the password is withheld" withheld "$(probe imap alice "$A")"
ok "certificate checks off: the broker's login test fails" false "$(broker GET 'alice?verify=1' | json login)"
setting mail allow_new_mail_accounts true; occ config:system:delete app.mail.verify-tls-peer >/dev/null
ok "certificate checks on: the login works again" connected "$(probe imap alice "$A")"
ok "the other settings do not withhold it" true "$(broker GET 'alice?verify=1' | json login)"
setting mail allow_new_mail_accounts false
ok "PUT works again" 200 "$(until_code 200)"
ok "and the status reports no problem" "[]" "$(broker GET alice | json serverProblems)"

echo "-- 4. labels"
M=$(sql "select id from oc_mail_messages where mailbox_id=$INBOX and subject='Ordinary subject alpha'")
label() { mail alice "$1" "/api/messages/$M/tags/$2"; }
new_label() { mail alice POST /api/tags -d "{\"displayName\":\"$1\",\"color\":\"#aa0000\"}"; }
ok "a label named junk can be made" 200 "$(new_label Junk)"
ok "but not applied" 403 "$(label PUT '$junk')"
ok "nor removed" 403 "$(label DELETE '$junk')"
ok "nor in capitals" 403 "$(label PUT '$JUNK')"
sql "insert into oc_mail_tags (user_id, imap_label, display_name, color, is_default_tag) values ('alice', E'\\\\Deleted', 'x', '#aa0000', false)"
ok "an imported label for a system flag is refused" 403 "$(label PUT '%5CDeleted')"
new_label 'Junk mail' >/dev/null
ok "an ordinary label works" 200 "$(label PUT '$junk_mail')"
finish
