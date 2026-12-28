# SPDX-FileCopyrightText: 2026 MinPin
# SPDX-License-Identifier: AGPL-3.0-or-later
# What reaches the browser, and what a customer may still do to a message. Browser behaviour itself is in 80-ui and 85-labels.
. "$TESTS/lib.sh"
plan 17
fresh
SOURCE=$(python3 -c 'import sys,xml.etree.ElementTree as e; print(e.parse(sys.argv[1]).findtext("repository"))' "$APP_DIR/appinfo/info.xml")
page() { curl -s -m 60 -u "alice:Nc-Synth-alice-Pw!7x" -H 'OCS-APIRequest: true' "$APPS/$1"; }
P=$(page mail/)
ok "page loads the stylesheet" yes "$(yesno grep -q 'minpinarchive/css/archive.css' <<<"$P")"
ok "page loads the script" yes "$(yesno grep -q 'minpinarchive/js/archive.js' <<<"$P")"
ok "page carries the source-code URL" "$SOURCE" "$(python3 -c 'import base64,json,re,sys; print(json.loads(base64.b64decode(re.search(r"initial-state-minpinarchive-source\" value=\"([^\"]*)", sys.stdin.read())[1])))' <<<"$P")"
ok "other pages are left alone" no "$(yesno grep -q 'minpinarchive/js' <<<"$(page files/)")"
JS=$(curl -s "$WEB/custom_apps/minpinarchive/js/archive.js")
ok "script replaces the welcome text" yes "$(yesno grep -q 'This is your read-only mail archive' <<<"$JS")"
ok "Mail still has the element it replaces" yes "$(yesno podman exec "${PREFIX}nc" grep -rq 'no-message-selected__text' custom_apps/mail/js --include='*.js')"

A=$(account alice); M=$(sql "select m.id from oc_mail_messages m where mailbox_id=$(mailbox "$A") and subject='Quarterly pangolin report'")
flag() { mail alice PUT "/api/messages/$M/flags" -d "$1"; }
stored() { sql "select flag_$1 from oc_mail_messages where id=$M"; }
ok "read the message" 200 "$(mail alice GET "/api/messages/$M/body")"
ok "the body is there" yes "$(yesno grep -q 'Nothing special in here' "$OUT/body")"
ok "star it" 200 "$(flag '{"flags":{"flagged":true}}')"
ok "tag it" 200 "$(mail alice PUT "/api/messages/$M/tags/\$label1")"
ok "deleted flag refused" 403 "$(flag '{"flags":{"deleted":true}}')"
ok "a refused flag next to an allowed one" 403 "$(flag '{"flags":{"seen":true,"\\Deleted":true}}')"
ok "flags that are not a list refused" 403 "$(flag '{"flags":"deleted"}')"
imap15() { python3 - "$IMAP_PORT" "$@" <<'PY'
import imaplib, sys
c = imaplib.IMAP4("127.0.0.1", int(sys.argv[1])); c.login("alice@example.test", "Synth-alice-pw-1"); c.select("INBOX")
if sys.argv[2] == "append":
    print(c.append("INBOX", None, None, b"Subject: x\r\n\r\nx\r\n")[0])
elif sys.argv[2] == "delete":
    c.store("1", "+FLAGS", r"(\Deleted)"); c.expunge(); print(len(c.search(None, "ALL")[1][0].split()))
else:
    found = c.search(None, "SUBJECT", "pangolin", sys.argv[2], *sys.argv[3:]); print(len(found[1][0].split()))
PY
}
ok "the star reached the mail server" 1 "$(imap15 FLAGGED)"
ok "the tag reached the mail server" 1 "$(imap15 KEYWORD '$label1')"
# The lock's second line: the mail server itself refuses, even with the real password.
ok "mail server refuses to append" NO "$(imap15 append)"
ok "mail server refuses to delete" 33 "$(imap15 delete)"
finish
