# SPDX-FileCopyrightText: 2026 MinPin
# SPDX-License-Identifier: AGPL-3.0-or-later
# The broker API: authentication, validation, create, update, status, erase, and where the password may appear.
. "$TESTS/lib.sh"
plan 79
fresh
A=$(account alice)

echo "-- authentication"
unauth() { curl -s -o /dev/null -w '%{http_code}' -X "$1" "$APPS/minpinarchive/api/v1/accounts/$2" "${@:3}"; }
ok "no token" 401 "$(unauth GET alice)"
ok "a refusal counts towards throttling" yes "$([ "$(sql "select count(*) from oc_bruteforce_attempts where action='minpinarchive'")" -gt 0 ] && echo yes || echo no)"
ok "empty token" 401 "$(unauth GET alice -H 'X-MinPin-Broker-Token;')"
ok "wrong token" 401 "$(unauth PUT alice -H 'X-MinPin-Broker-Token: Synth-wrong-token-bbbbbbbbbbbbbbbbbbbb' -H 'Content-Type: application/json' -d "$ALICE")"
unthrottle
ok "password change without token" 401 "$(unauth PUT alice/password)"
ok "customer login instead of token" 401 "$(unauth DELETE alice -u 'alice:Nc-Synth-alice-Pw!7x')"
ok "administrator login instead of token" 401 "$(unauth DELETE alice -u 'admin:Nc-Synth-admin-Pw!7x')"
ok "account survived the refused calls" "$A" "$(account alice)"
unthrottle
ok "token is not a Nextcloud login" 401 "$(curl -s -o /dev/null -w '%{http_code}' -H "X-MinPin-Broker-Token: $TOKEN" -H 'OCS-APIRequest: true' "$WEB/ocs/v2.php/cloud/users")"

echo "-- validation"
bad() { ok "refused: $1" 422 "$(code "$2" "$3" "${@:4}")"; }
bad "user ID with a space" PUT 'al%20ice' -d "$ALICE"
bad "blank user ID" GET '%20'
bad "user ID with a newline" DELETE 'alice%0A'
bad "user ID with a quote mark" GET 'alice%22'
bad "user ID of 65 characters" GET "$(printf 'x%.0s' $(seq 65))"
bad "non-ASCII user ID" GET 'alic%C3%A9'
ok "user ID with a null byte is refused by Apache" 404 "$(code GET 'alice%00')"
ok "empty user ID reaches no account" no "$(c=$(code DELETE '' -d '{}'); [ "$c" -lt 400 ] && echo yes || echo no)"
# body FIELD JSON-VALUE: alice's request with one field replaced
body() { python3 -c 'import json,sys; d=json.loads(sys.argv[1]); d[sys.argv[2]]=json.loads(sys.argv[3]); print(json.dumps(d))' "$ALICE" "$1" "$2"; }
for v in '""' null '"no-at-sign"' '"a@example.test\n"' '["a@example.test"]' '5'; do bad "email $v" PUT alice -d "$(body email "$v")"; done
for v in '""' null '" "' '"alice@example.test*archmaster"' '"alice@example.test\r\nA1 X"' '{"a":1}' '"-x"'; do bad "imapUser $v" PUT alice -d "$(body imapUser "$v")"; done
bad "imapUser of 256 characters" PUT alice -d "$(body imapUser "\"$(printf 'x%.0s' $(seq 256))\"")"
for v in '""' null '"line\nbreak"' '["x"]'; do bad "password $v" PUT alice -d "$(body password "$v")"; done
bad "password of 1025 characters" PUT alice -d "$(body password "\"$(printf 'x%.0s' $(seq 1025))\"")"
for v in '""' '"tab\there"'; do bad "name $v" PUT alice -d "$(body name "$v")"; done
bad "password change to an empty one" PUT alice/password -d '{"password":""}'
bad "password change without one" PUT alice/password -d '{}'
bad "body that is not JSON" PUT alice -d 'not json'
ok "alice untouched by refused calls" true "$(broker GET 'alice?verify=1' | json login)"

echo "-- create, update, status"
ok "repeat is an update" 200 "$(code PUT alice -d "$ALICE")"
ok "still one Mail account" 1 "$(sql "select count(*) from oc_mail_accounts where user_id='alice'")"
ok "still the same account" "$A" "$(account alice)"
ok "create bob" 201 "$(code PUT bob -d "$BOB")"
ok "unknown user" 404 "$(code PUT nobody -d "$ALICE")"
ok "password change without an account" 404 "$(code PUT dave/password -d '{"password":"Synth-x"}')"
ok "status without an account" 404 "$(code GET dave)"
ok "change to a wrong password" 200 "$(code PUT alice/password -d '{"password":"Wrong-SECRET-marker"}')"
ok "status reports the login failure" false "$(broker GET 'alice?verify=1' | json login)"
ok "change it back" 200 "$(code PUT alice/password -d '{"password":"Synth-alice-pw-1"}')"
ok "login works again" true "$(broker GET 'alice?verify=1' | json login)"
ok "status never carries a password" no "$(yesno grep -qi 'pass\|Synth-' <(broker GET 'alice?verify=1'))"

echo "-- a failure half way changes nothing"
sql "alter table oc_minpinarchive_vault add constraint test_refuse check (email <> 'crash@example.test')"
CRASH='{"email":"crash@example.test","imapUser":"crash@example.test","password":"Crash-SECRET-marker"}'
ok "database error answers 500" 500 "$(code PUT bob -d "$CRASH")"
ok "existing account rolled back" true "$(broker GET 'bob?verify=1' | json login)"
ok "the same for a new account" 500 "$(code PUT dave -d "$CRASH")"
ok "no orphan in Mail" "" "$(account dave)"
sql "alter table oc_minpinarchive_vault drop constraint test_refuse"
# If Mail cannot delete, our record must stay, or nobody would know that something is left.
B=$(account bob)
sql "create function test_refuse() returns trigger language plpgsql as 'begin raise exception ''no''; end'; create trigger test_refuse before delete on oc_mail_accounts for each row execute function test_refuse()"
ok "erase fails while Mail cannot delete" 500 "$(code DELETE bob)"
sql "drop trigger test_refuse on oc_mail_accounts; drop function test_refuse()"
ok "and can be repeated" '{"removed":true}' "$(broker DELETE bob | head -1)"

echo "-- erase"
ok "erase again" '{"removed":false}' "$(broker DELETE bob | head -1)"
ok "bob is gone from Mail and vault" "0|0" "$(sql "select (select count(*) from oc_mail_accounts where user_id='bob'),(select count(*) from oc_minpinarchive_vault where uid='bob')")"
for call in "PUT ALICE -d $ALICE" 'PUT ALICE/password -d {"password":"Synth-x"}' 'GET ALICE' 'DELETE ALICE'; do
	read -r m p d body <<<"$call"
	ok "another letter case is refused: $m $p" 409 "$(code "$m" "$p" ${d:+"$d" "$body"})"
done
ok "and changes nothing" true "$(broker GET 'alice?verify=1' | json login)"
# As if another sign-in app had an ALICE too, with an account of her own.
sql "insert into oc_minpinarchive_vault (uid, account_id, email, imap_user, password_enc) select 'ALICE', 999999999, email, imap_user, password_enc from oc_minpinarchive_vault where uid='alice'"
ok "two users whose IDs differ in case: the one named is erased" '{"removed":true}' "$(broker DELETE ALICE | head -1)"
ok "a repeated call does not erase the other" "409 true" "$(code DELETE ALICE) $(broker GET 'alice?verify=1' | json login)"
ok "erase alice" '{"removed":true}' "$(broker DELETE alice | head -1)"
ok "alice is gone from Mail and vault" "0|0" "$(sql "select (select count(*) from oc_mail_accounts where user_id='alice'),(select count(*) from oc_minpinarchive_vault where uid='alice')")"
occ mail:clean-up >/dev/null
ok "Mail's clean-up removes the cached messages" 0 "$(sql "select count(*) from oc_mail_messages m where not exists (select 1 from oc_mail_mailboxes b join oc_mail_accounts a on a.id=b.account_id where b.id=m.mailbox_id)")"
podman exec -u www-data -e OC_PASS='Nc-Synth-erin-Pw!7x' "${PREFIX}nc" php occ user:add --password-from-env erin >/dev/null 2>&1
ok "create erin" 201 "$(code PUT erin -d "$BOB")"
occ user:delete erin >/dev/null
ok "deleting the user clears Mail and vault" "0|0" "$(sql "select (select count(*) from oc_mail_accounts where user_id='erin'),(select count(*) from oc_minpinarchive_vault where uid='erin')")"

echo "-- where the password is"
fresh; mail alice GET "/api/accounts/$(account alice)/test" >/dev/null
stored() { podman exec -i -u www-data "${PREFIX}nc" php -r 'require "/var/www/html/lib/base.php"; $c=\OCP\Server::get(\OCP\Security\ICrypto::class); $q=\OCP\Server::get(\OCP\IDBConnection::class)->getQueryBuilder(); $r=$q->select("inbound_password","outbound_password")->from("mail_accounts")->executeQuery(); while($a=$r->fetch()) echo $c->decrypt($a["inbound_password"]),"|",$c->decrypt($a["outbound_password"]),"\n";'; }
ok "Mail's table holds only the placeholder after a sync" "managed-by-minpinarchive|managed-by-minpinarchive" "$(stored)"
podman exec "${PREFIX}pg" pg_dump -U nc nc > "$OUT/dump.sql"
ok "the database dump is complete and has the account" "1 yes" "$(grep -c '^-- PostgreSQL database dump complete' "$OUT/dump.sql") $(yesno grep -q alice@example.test "$OUT/dump.sql")"
ok "no readable secret in the database" 0 "$(grep -cE 'Synth-(alice|bob)-pw|SECRET-marker|Synth-broker-token' "$OUT/dump.sql")"; rm -f "$OUT/dump.sql"
ok "no secret in any log" 0 "$( (podman exec "${PREFIX}nc" cat /var/www/html/data/nextcloud.log; podman logs "${PREFIX}nc" 2>&1) | grep -cE 'SECRET-marker|Synth-(alice|bob)-pw|Synth-broker-token')"
ok "the log is real" yes "$(yesno podman exec "${PREFIX}nc" grep -q 'Archive broker call failed' /var/www/html/data/nextcloud.log)"
finish
