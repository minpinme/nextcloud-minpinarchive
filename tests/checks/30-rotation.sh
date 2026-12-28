# SPDX-FileCopyrightText: 2026 MinPin
# SPDX-License-Identifier: AGPL-3.0-or-later
# Replacing the broker token: two hashes are accepted, anything malformed is refused.
. "$TESTS/lib.sh"
plan 21
fresh
OLD=$TOKEN; NEW=Synth-broker-token-2-cccccccccccccccc
sha() { printf %s "$1" | sha256sum | cut -d' ' -f1; }
hashes() { # hashes CURRENT NEXT ; "-" removes the key
	local key; for key in broker_token_sha256 broker_token_sha256_next; do
		if [ "$1" = - ]; then occ config:system:delete "minpinarchive.$key" >/dev/null; else occ config:system:set "minpinarchive.$key" --value="$1" >/dev/null; fi; shift
	done; unthrottle; }
try() { TOKEN=$1 code GET alice; }

hashes "$(sha "$OLD")" -
ok "current only: old token" 200 "$(try "$OLD")"; ok "current only: new token" 401 "$(try "$NEW")"
hashes "$(sha "$OLD")" "$(sha "$NEW")"
ok "both set: old token" 200 "$(try "$OLD")"; ok "both set: new token" 200 "$(try "$NEW")"; ok "both set: neither" 401 "$(try Synth-wrong-token-bbbbbbbbbbbbbbbbbbbb)"
hashes "$(sha "$NEW")" -
ok "rotated: new token" 200 "$(try "$NEW")"; ok "rotated: old token" 401 "$(try "$OLD")"
hashes - "$(sha "$NEW")"
ok "only next set: new token" 200 "$(try "$NEW")"
hashes - -
ok "no hash: token refused" 401 "$(try "$OLD")"
ok "no hash: empty token refused" 401 "$(curl -s -o /dev/null -w '%{http_code}' -H 'X-MinPin-Broker-Token;' "$APPS/minpinarchive/api/v1/accounts/alice")"
hashes "" ""
ok "empty hashes: token refused" 401 "$(try "$OLD")"
ok "empty hashes: empty token refused" 401 "$(curl -s -o /dev/null -w '%{http_code}' -H 'X-MinPin-Broker-Token;' "$APPS/minpinarchive/api/v1/accounts/alice")"
hashes "$(sha '')" "$(sha '')"
ok "hash of the empty string: empty token refused" 401 "$(curl -s -o /dev/null -w '%{http_code}' -H 'X-MinPin-Broker-Token;' "$APPS/minpinarchive/api/v1/accounts/alice")"
hashes "$(sha short-token)" -
ok "a short token is refused even with its hash set" 401 "$(try short-token)"
H=$(sha "$OLD")
hashes "${H:0:63}" -; ok "malformed: 63 characters" 401 "$(try "$OLD")"
hashes "$H " -; ok "malformed: trailing space" 401 "$(try "$OLD")"
hashes "$H"$'\n' -; ok "malformed: trailing newline" 401 "$(try "$OLD")"
hashes "${H^^}" -; ok "malformed: upper case" 401 "$(try "$OLD")"
hashes "$OLD" -; ok "malformed: the token itself instead of its hash" 401 "$(try "$OLD")"
hashes not-a-hash "$(sha "$NEW")"
ok "one malformed hash does not disable the other" 200 "$(try "$NEW")"
ok "and does not match" 401 "$(try "$OLD")"
fresh
finish
