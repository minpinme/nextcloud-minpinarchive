# SPDX-FileCopyrightText: 2026 MinPin
# SPDX-License-Identifier: AGPL-3.0-or-later
# Erasing one customer leaves nothing of them in any Mail table, and everything of the other.
. "$TESTS/lib.sh"
plan 67
fresh
# Every table Mail 6.0.0 has. When Mail has a new one, find out what it holds, have MailCache purge it, seed it below,
# and add it here. Tables that Mail's migrations drop again (mail_classifiers, mail_collected_addresses) do not exist.
PURGED='mail_accounts mail_action_step mail_actions mail_aliases mail_attachments mail_blocks_shares mail_cc_tasks mail_coll_addresses
	mail_delegations mail_internal_address mail_local_messages mail_mailboxes mail_message_tags mail_messages mail_messages_retention
	mail_messages_snoozed mail_recipients mail_smime_certificates mail_tags mail_text_blocks mail_trusted_senders'
# An administrator's settings, for a domain and not for a person.
KEPT='mail_oidc_providers mail_provisionings'
# Every line of a data dump of all Mail tables that names the customer: subjects, previews, recipients, Message-IDs, tags.
lines() { local d; d=$(podman exec "${PREFIX}pg" pg_dump -U nc -d nc --data-only -t 'oc_mail_*'); grep -q 'dump complete' <<<"$d" || { echo "$1: FAILED DUMP"; return; }; grep -i "$1" <<<"$d"; }
count() { lines "$1" | wc -l; }
digest() { lines "$1" | sed 's/\t[0-9]*$//' | sort | sha256sum; }
rows() { # by ID, for rows that carry no name; needs the table made by remember
	sql "select (select count(*) from oc_mail_mailboxes where id in (select id from mpa_boxes)) + (select count(*) from oc_mail_messages where mailbox_id in (select id from mpa_boxes))
		+ (select count(*) from oc_mail_recipients where message_id in (select id from mpa_messages)) + (select count(*) from oc_mail_message_tags where tag_id in (select id from mpa_tags))
		+ (select count(*) from oc_mail_messages_retention where mailbox_id in (select id from mpa_boxes)) + (select count(*) from oc_mail_messages_snoozed where mailbox_id in (select id from mpa_boxes))
		+ (select count(*) from oc_mail_cc_tasks where mailbox_id in (select id from mpa_boxes)) + (select count(*) from oc_mail_blocks_shares where text_block_id in (select id from mpa_blocks))
		+ (select count(*) from oc_mail_actions where account_id = $1) + (select count(*) from oc_mail_action_step where action_id in (select id from mpa_actions))
		+ (select count(*) from oc_mail_aliases where account_id = $1) + (select count(*) from oc_mail_delegations where account_id = $1)
		+ (select count(*) from oc_mail_attachments where local_message_id in (select id from mpa_drafts)) + (select count(*) from oc_mail_recipients where local_message_id in (select id from mpa_drafts))
		+ (select count(*) from oc_mail_local_messages where account_id = $1) + (select count(*) from oc_mail_accounts where id = $1)"; }
remember() { sql "set client_min_messages=warning; drop table if exists mpa_boxes, mpa_messages, mpa_tags, mpa_blocks, mpa_actions, mpa_drafts;
	create table mpa_blocks as select id from oc_mail_text_blocks where owner='$2'; create table mpa_actions as select id from oc_mail_actions where account_id=$1; create table mpa_drafts as select id from oc_mail_local_messages where account_id=$1;
	create table mpa_boxes as select id from oc_mail_mailboxes where account_id=$1;
	create table mpa_messages as select id from oc_mail_messages where mailbox_id in (select id from mpa_boxes); create table mpa_tags as select id from oc_mail_tags where user_id='$2'"; }
# Things Mail stores only after some use. A label links by Message-ID, so give both customers the same one.
use() { # use USER ACCOUNT: a row in every table Mail can fill for them
	local b; b=$(mailbox "$2")
	sql "update oc_mail_messages set message_id='<shared@example.test>' where mailbox_id=$b and subject='Quarterly pangolin report';
		insert into oc_mail_message_tags (imap_message_id, tag_id) select '<shared@example.test>', id from oc_mail_tags where user_id='$1' and imap_label='\$label1';
		insert into oc_mail_trusted_senders (email, user_id, type) values ('$1-friend@example.test', '$1', 'individual');
		insert into oc_mail_internal_address (address, user_id, type) values ('$1-colleague@example.test', '$1', 'individual');
		insert into oc_mail_coll_addresses (user_id, email, display_name) values ('$1', '$1-friend@example.test', 'Friend');
		insert into oc_mail_messages_retention (mailbox_id, uid, known_since) values ($b, 1, 1);
		insert into oc_mail_messages_snoozed (mailbox_id, uid, snoozed_until) values ($b, 1, 2000000000);
		insert into oc_mail_cc_tasks (mailbox_id, last_message_id) values ($b, 1);
		insert into oc_mail_aliases (account_id, name, alias) values ($2, '$1', '$1-alias@example.test');
		insert into oc_mail_delegations (account_id, user_id) values ($2, 'dave');
		insert into oc_mail_smime_certificates (user_id, email_address, certificate, private_key) values ('$1', '$1@example.test', 'synthetic', 'synthetic key of $1');
		with block as (insert into oc_mail_text_blocks (owner, title, content, preview) values ('$1', 'Greeting', 'Regards, $1', 'Regards') returning id)
			insert into oc_mail_blocks_shares (type, share_with, text_block_id) select 'user', 'dave', id from block;
		with action as (insert into oc_mail_actions (name, account_id) values ('$1 action', $2) returning id)
			insert into oc_mail_action_step (name, \"order\", action_id, mailbox_id) select 'markAsRead', 1, id, $b from action;
		with message as (insert into oc_mail_local_messages (type, account_id, subject, body_plain, html) values (0, $2, 'Draft of $1', 'Synthetic', false) returning id),
			file as (insert into oc_mail_attachments (user_id, file_name, created_at, local_message_id) select '$1', '$1.txt', 1, id from message)
			insert into oc_mail_recipients (type, label, email, local_message_id) select 1, 'Friend', '$1-friend@example.test', id from message" || echo "FAIL could not seed $1"
}
code PUT bob -d "$BOB" >/dev/null; B=$(account bob); occ mail:account:sync "$B" >/dev/null; A=$(account alice)
use alice "$A"; use bob "$B"; remember "$A" alice
# What names alice in things of bob goes with alice.
sql "insert into oc_mail_blocks_shares (type, share_with, text_block_id) select 'user', 'alice', id from oc_mail_text_blocks where owner='bob'; insert into oc_mail_delegations (account_id, user_id) values ($B, 'alice')"
BOB_LINES=$(count bob); BOB_DIGEST=$(digest bob)
SHARED="select count(*) from oc_mail_message_tags where imap_message_id='<shared@example.test>'"

echo "-- 0. every table of Mail is accounted for"
ok "Mail has exactly the tables this check knows" "$(printf 'oc_%s\n' $PURGED $KEPT | sort | xargs)" "$(sql "select tablename from pg_tables where tablename like 'oc\_mail\_%'" | sort | xargs)"
for t in $PURGED; do ok "$t has a row to erase" yes "$([ "$(sql "select count(*) from oc_$t")" -gt 0 ] && echo yes || echo no)"; done

echo "-- 1. control: what Mail's own deletion leaves"
ok "the dump names the customer" yes "$([ "$(count alice)" -gt 100 ] && echo yes || echo no)"
ok "the dump names the other customer" yes "$([ "$BOB_LINES" -gt 100 ] && echo yes || echo no)"
ok "both labelled a message with the same Message-ID" 2 "$(sql "$SHARED")"
addon disable
code_=$(mail alice DELETE "/api/accounts/$A")
ok "control: stock Mail deletes the account" 200 "$code_"
ok "control: subjects and previews are still there" yes "$([ "$(count alice)" -gt 100 ] && echo yes || echo no)"
ok "control: so are the rows" yes "$([ "$(rows "$A")" -gt 100 ] && echo yes || echo no)"
addon enable

echo "-- 2. erase finishes even if Mail has lost the account"
ok "erase" 200 "$(code DELETE alice)"
ok "no row left" 0 "$(rows "$A")"
ok "no line names the customer" 0 "$(count alice)"
ok "the other customer's rows are the same" "$BOB_DIGEST" "$(digest bob)"
ok "the other customer keeps the shared label" 1 "$(sql "$SHARED")"

echo "-- 3. the account is made again after Mail lost it"
again() { [ "$(code PUT alice -d "$ALICE")" = 201 ] || echo "FAIL could not create alice"; A=$(account alice); occ mail:account:sync "$A" >/dev/null; }
again; remember "$A" alice; sql "delete from oc_mail_accounts where id=$A"
ok "control: the old copy is there" yes "$([ "$(rows "$A")" -gt 100 ] && echo yes || echo no)"
OLD=$A; again
ok "the new account has another ID" yes "$([ "$OLD" != "$A" ] && echo yes || echo no)"
ok "the old copy is gone" 0 "$(sql "select count(*) from oc_mail_mailboxes where account_id=$OLD")"
ok "and the new one is complete" 33 "$(inbox_count "$A")"

echo "-- 4. a failure half-way, then a retry"
use alice "$A"; remember "$A" alice
sql "create function mpa_fail() returns trigger language plpgsql as 'begin raise exception ''test''; end'; create trigger mpa_fail before delete on oc_mail_mailboxes for each row when (old.account_id=$A) execute function mpa_fail()"
ok "erase reports the failure" 500 "$(code DELETE alice)"
ok "something is left" yes "$([ "$(rows "$A")" -gt 0 ] && echo yes || echo no)"
ok "the broker still knows the account" 200 "$(code GET alice)"
sql "drop trigger mpa_fail on oc_mail_mailboxes; drop function mpa_fail()"
ok "the retry" true "$(broker DELETE alice | json removed)"
ok "no row left" 0 "$(rows "$A")"
ok "no line names the customer" 0 "$(count alice)"
ok "the broker knows nothing" 404 "$(code GET alice)"
ok "a third call has nothing to do" false "$(broker DELETE alice | json removed)"
ok "the other customer's rows are the same" "$BOB_DIGEST" "$(digest bob)"

echo "-- 5. Nextcloud deletes the user"
new_user() { podman exec -u www-data -e OC_PASS='Nc-Synth-carol-Pw!7x' "${PREFIX}nc" php occ user:add --password-from-env carol >/dev/null
	code PUT carol -d "$ALICE" >/dev/null; A=$(account carol); occ mail:account:sync "$A" >/dev/null; use carol "$A"; remember "$A" carol; }
new_user
ok "control: the rows are there" yes "$([ "$(rows "$A")" -gt 100 ] && echo yes || echo no)"
occ user:delete carol >/dev/null
ok "no row left" 0 "$(rows "$A")"
ok "no line names the customer" 0 "$(($(count alice) + $(count carol)))"
ok "the password is gone too" 0 "$(sql "select count(*) from oc_minpinarchive_vault where uid='carol'")"

echo "-- 6. the user is deleted while the add-on is off, then the broker erases"
new_user; addon disable; occ user:delete carol >/dev/null; addon enable
ok "control: the rows are still there" yes "$([ "$(rows "$A")" -gt 100 ] && echo yes || echo no)"
ok "erase works without the user" true "$(broker DELETE carol | json removed)"
ok "no row left" 0 "$(rows "$A")"
ok "no line names the customer" 0 "$(($(count alice) + $(count carol)))"
ok "the other customer's rows are the same" "$BOB_DIGEST" "$(digest bob)"
ok "and as many" "$BOB_LINES" "$(count bob)"

echo "-- 7. another Mail account of the same user, on the same mailbox"
person() { sql "select (select count(*) from oc_mail_trusted_senders where user_id='$1')||'|'||(select count(*) from oc_mail_smime_certificates where user_id='$1')||'|'||(select count(*) from oc_mail_text_blocks where owner='$1')||'|'||(select count(*) from oc_mail_tags where user_id='$1' and imap_label='\$label1')||'|'||(select count(*) from oc_mail_coll_addresses where user_id='$1' and email like 'carol-friend%')"; }
link() { sql "select count(*) from oc_mail_message_tags l join oc_mail_tags t on t.id=l.tag_id where t.user_id='carol' and l.imap_message_id='<$1@example.test>'"; }
both() { # carol with the archive account A and a second account O
	new_user
	occ mail:account:create carol Other carol@example.test archive-imap 31993 ssl alice@example.test Synth-alice-pw-1 smtp.invalid 25 none none none >/dev/null
	O=$(sql "select id from oc_mail_accounts where user_id='carol' and id<>$A"); occ mail:account:sync "$O" >/dev/null
	sql "update oc_mail_messages set message_id='<shared@example.test>' where mailbox_id=$(mailbox "$O") and subject='Quarterly pangolin report';
		update oc_mail_messages set message_id='<archive-only@example.test>' where mailbox_id=$(mailbox "$A") and subject='Ordinary subject alpha';
		insert into oc_mail_message_tags (imap_message_id, tag_id) select '<archive-only@example.test>', id from oc_mail_tags where user_id='carol' and imap_label='\$label1'"
	remember "$A" carol; sql 'delete from mpa_tags; delete from mpa_blocks'; } # those stay
both
ok "control: the other account is complete" 33 "$(inbox_count "$O")"
ok "control: both messages have the label" "1 1" "$(link shared) $(link archive-only)"
ok "erase the archive account" true "$(broker DELETE carol | json removed)"
ok "no row of it is left" 0 "$(rows "$A")"
ok "the label on a message only the archive had is gone" 0 "$(link archive-only)"
ok "the label on a message the other account has too stays" 1 "$(link shared)"
ok "so do trusted senders, certificates, text blocks, tags and addresses" "1|1|1|1|1" "$(person carol)"
ok "and the other account's mail" 33 "$(inbox_count "$O")"
occ user:delete carol >/dev/null
ok "a deleted user without an archive account loses all of it" "0|0|0|0|0" "$(person carol)"
both; occ user:delete carol >/dev/null
ok "so does one with both accounts" "0|0|0|0|0 0 0" "$(person carol) $(link shared) $(rows "$A")"
occ mail:clean-up >/dev/null # for the other account's messages, which are Mail's to remove
ok "after Mail's own clean-up no line names the customer" 0 "$(($(count alice) + $(count carol)))"
sql 'drop table mpa_boxes, mpa_messages, mpa_tags, mpa_blocks, mpa_actions, mpa_drafts'
finish
