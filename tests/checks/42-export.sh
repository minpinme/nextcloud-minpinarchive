# SPDX-FileCopyrightText: 2026 MinPin
# SPDX-License-Identifier: AGPL-3.0-or-later
# cron.php runs many jobs in one process, and Mail keeps the account objects it has loaded. A job that connected
# must not leave the real password where a later export of the user's data finds it.
. "$TESTS/lib.sh"
plan 5
fresh
O=$(probe export alice "$(account alice)")
line() { sed -n "s/^$1 //p" <<<"$O"; }
ok "both jobs share one cached account object" yes "$(line cached)"
ok "the first job logs in with the real password" connected "$(line imap)"
ok "the second exports the placeholder" managed-by-minpinarchive "$(line exported)"

echo "-- control: the export does carry the password of an account the app does not manage"
occ mail:account:create dave Dave dave@example.test archive-imap 31993 ssl bob@example.test Synth-bob-pw-2 smtp.invalid 25 none none none >/dev/null; D=$(account dave)
O=$(probe export dave "$D")
ok "control: connected" connected "$(line imap)"
ok "control: the real password" Synth-bob-pw-2 "$(line exported)"
sql "delete from oc_mail_accounts where id=$D"
finish
