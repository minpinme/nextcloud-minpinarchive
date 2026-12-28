# SPDX-FileCopyrightText: 2026 MinPin
# SPDX-License-Identifier: AGPL-3.0-or-later
# Many broker calls for one user at the same time, and a user deleted during them or while the app was off.
. "$TESTS/lib.sh"
plan 23
fresh
PAIRS=30
T=$OUT/overlap; rm -rf "$T"; mkdir -p "$T"
code DELETE alice >/dev/null
count() { cat "$T"/$1.* 2>/dev/null | tr -d '\n' | grep -oE "$2" | wc -l; }
rows() { sql "select (select count(*) from oc_mail_accounts where user_id='$1')||'|'||(select count(*) from oc_minpinarchive_vault where uid='$1')"; }

echo "-- 1. $PAIRS pairs of PUT and DELETE, twelve calls at a time"
export -f broker; export APPS TOKEN ALICE T
seq $PAIRS | sed 's/.*/put &\ndel &/' | xargs -P 12 -L 1 bash -c 'case $0 in put) broker PUT alice -d "$ALICE" > "$T/put.$1";; del) broker DELETE alice > "$T/del.$1";; esac'
MADE=$(count put '}201') UPDATED=$(count put '}200') REMOVED=$(count del '"removed":true}200') NOTHING=$(count del '"removed":false}200')
ok "every PUT answered 200 or 201" $PAIRS $((MADE + UPDATED))
ok "each with an account that was present and intact" $PAIRS "$(count put '"accountId":[0-9]+,"email":"alice@example.test","present":true,"intact":true')"
ok "every DELETE answered 200" $PAIRS $((REMOVED + NOTHING))
LEFT=$((MADE - REMOVED))
ok "the calls did overlap: some removed, some found nothing" yes "$([ "$REMOVED" -gt 0 ] && [ "$NOTHING" -gt 0 ] && echo yes || echo no)"
ok "accounts made minus accounts removed is what is left" "$LEFT|$LEFT" "$(rows alice)"
ok "nothing is half there" 0 "$(sql "select count(*) from oc_mail_accounts a full join oc_minpinarchive_vault v on v.account_id=a.id where a.id is null or v.uid is null")"
code PUT alice -d "$ALICE" >/dev/null
ok "the account works afterwards" true "$(broker GET 'alice?verify=1' | json login)"

echo "-- 2. repairing PUTs against DELETEs"
for i in $(seq 10); do
	code PUT alice -d "$ALICE" >/dev/null; sql "delete from oc_mail_accounts where user_id='alice'"
	broker PUT alice -d "$ALICE" > "$T/fix.$i" & broker DELETE alice > "$T/gone.$i" & wait
done
ok "every repair answered 201 with an account" 10 "$(count fix '"present":true,"intact":true[^}]*}201')"
ok "every DELETE removed something" 10 "$(count gone '"removed":true}200')"
code DELETE alice >/dev/null
ok "after a last DELETE nothing is left" "0|0" "$(rows alice)"

echo "-- 3. the user is deleted during PUTs"
new_user() { podman exec -u www-data -e OC_PASS='Nc-Synth-carol-Pw!7x' "${PREFIX}nc" php occ user:add --password-from-env carol >/dev/null; }
BAD=0 LATE=0 EARLY=0
for i in $(seq 4); do
	new_user; rm -f "$T"/late.*
	occ user:delete carol >/dev/null & D=$!
	n=0; while kill -0 $D 2>/dev/null; do n=$((n + 1)); for k in 1 2 3; do broker PUT carol -d "$ALICE" > "$T/late.$n.$k" & P[k]=$!; done; wait "${P[@]}"; done
	EARLY=$((EARLY + $(count late '}20[01]'))); LATE=$((LATE + $(count late '}404')))
	[ "$(count late '}[0-9]{3}')" = "$(count late '}(200|201|404)')" ] && [ "$(rows carol)" = "0|0" ] || BAD=$((BAD + 1))
done
ok "PUTs came before the deletion" yes "$([ $EARLY -gt 0 ] && echo yes || echo no)"
code PUT carol -d "$ALICE" > "$T/after"
ok "a PUT after it finds no user" 404 "$(cat "$T/after")"
ok "no answer was an error and nothing was left, each time" 0 $BAD

# The narrow case: the user existed when the call came in, and is gone when its turn comes. Hold the lock meanwhile.
new_user; code PUT carol -d "$ALICE" >/dev/null
ROW=$(python3 -c 'import zlib; print(zlib.crc32(b"carol") % 64)')
sql "begin; update oc_minpinarchive_locks set turn=turn where id=$ROW; select pg_sleep(8); commit" >/dev/null & sleep 1
code PUT carol -d "$ALICE" > "$T/waited" & sleep 2
occ user:delete carol >/dev/null & wait
ok "a PUT that waited looks for the user again" 404 "$(cat "$T/waited")"
ok "nothing is left" "0|0" "$(rows carol)"

echo "-- 4. the user is deleted while the app is off"
new_user
ok "control: carol has an account" 201 "$(code PUT carol -d "$ALICE")"
ok "alice too" 201 "$(code PUT alice -d "$ALICE")"
addon disable; occ user:delete carol >/dev/null; addon enable
ok "control: carol's password is still there" "0|1" "$(rows carol)"
ok "the list names carol" "2 carol" "$(unknown)"
ok "DELETE removes it" true "$(broker DELETE carol | json removed)"
ok "nothing is left" "0|0" "$(rows carol)"
ok "and leaves alice" "1|1" "$(rows alice)"
ok "whose login works" true "$(broker GET 'alice?verify=1' | json login)"
finish
