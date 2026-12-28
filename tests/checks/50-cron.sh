# SPDX-FileCopyrightText: 2026 MinPin
# SPDX-License-Identifier: AGPL-3.0-or-later
# The server's real cron.php, with every job due and an archive account present.
. "$TESTS/lib.sh"
plan 11
fresh
A=$(account alice)
code PUT bob -d "$BOB" >/dev/null; B=$(account bob)
cron() { # runs everything once; sets RC and ERRORS (log entries of level error or worse)
	sql 'update oc_jobs set last_run=0, last_checked=0, reserved_at=0'
	local from; from=$(podman exec "${PREFIX}nc" sh -c 'wc -l < data/nextcloud.log')
	podman exec -u www-data "${PREFIX}nc" php -f cron.php > "$OUT/cron.out" 2>&1; RC=$?
	podman exec "${PREFIX}nc" tail -n "+$((from + 1))" data/nextcloud.log > "$OUT/cron.log"
	ERRORS=$(python3 -c 'import json,sys
for line in open(sys.argv[1]):
    e = json.loads(line)
    if e["level"] >= 3: print(e["app"], e["message"][:150])' "$OUT/cron.log")
	if [ -n "$ERRORS" ]; then echo "$ERRORS" | sed 's/^/INFO /'; fi
}
job_ran() { sql "select count(*) from oc_jobs where class='OCA\\Mail\\BackgroundJob\\SyncJob' and argument::json->>'accountId'='$1' and last_run>0"; }
ok "bob has never been synchronized" 0 "$(inbox_count "$B")"
cron
ok "cron.php ends normally" 0 "$RC"
ok "and prints nothing" 0 "$(wc -c < "$OUT/cron.out")"
ok "no error in the log" "" "$ERRORS"
ok "Mail's job ran for alice" 1 "$(job_ran "$A")"
ok "Mail's job ran for bob" 1 "$(job_ran "$B")"
ok "and fetched the mail" 33 "$(inbox_count "$B")"
ok "Mail's table holds only the placeholder" "managed-by-minpinarchive managed-by-minpinarchive " "$(probe stored bob "$B" | cut -d= -f2 | tr '\n' ' ' | sed 's/ $//')"

echo "-- controls"
addon disable
occ mail:account:create dave Dave dave@example.test archive-imap 31993 ssl bob@example.test Synth-bob-pw-2 smtp.invalid 25 none none none >/dev/null; D=$(account dave)
ok "control: for a stock account the same reading shows the password" yes "$(yesno grep -qx 'inbound_password=Synth-bob-pw-2' <<<"$(probe stored dave "$D")")"
sql "delete from oc_mail_accounts where id=$D"; addon enable
sql "create function mpa_fail() returns trigger language plpgsql as 'begin raise exception ''test''; end'; create trigger mpa_fail before insert or update on oc_mail_mailboxes for each row when (new.account_id=$B) execute function mpa_fail()"
cron
ok "control: a synchronization that fails is noticed" yes "$([ -n "$ERRORS" ] && echo yes || echo no)"
sql "drop trigger mpa_fail on oc_mail_mailboxes; drop function mpa_fail()"
ok "the archive still works" true "$(broker GET 'alice?verify=1' | json login)"
finish
