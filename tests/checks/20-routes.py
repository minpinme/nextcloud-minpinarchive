# SPDX-FileCopyrightText: 2026 MinPin
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Walks EVERY route Nextcloud registers for Mail, as a customer and as an administrator.

Whatever is not in EXPECT_OPEN must be refused by the add-on. The test server's Mail carries
two extra routes that the add-on has never heard of; they stand for routes a later version adds.
"""
import base64
import json
import os
import re
import subprocess
import sys
import urllib.error
import urllib.request

OUT, PREFIX, WEB, TESTS = (os.environ[k] for k in ("OUT", "PREFIX", "WEB", "TESTS"))
ROUTES = 190  # 188 in Mail 6.0.0, plus the two probes. A change here means: review the new routes.
PROBES = ("/apps/mail/api/archive-probe/controller", "/apps/mail/api/archive-probe/method")
EXPECT_OPEN = {n.lower().replace("_", "") for n in """
accountapi.list accounts.index accounts.show accounts.getquota accounts.testaccountconnection aliases.index
aliases.show autocomplete.index avatars.url avatars.image contactintegration.match contactintegration.autocomplete
deep_link.open internal_address.list mailboxesapi.list mailboxesapi.listmessages mailboxes.index mailboxes.show
mailboxes.stats mailboxes.sync mailboxes.clearcache mailboxes.repair mailboxes.markallasread messageapi.get
messageapi.getraw messageapi.getattachment messages.index messages.show messages.getbody messages.gethtmlbody
messages.getitineraries messages.getdkim messages.getsendertrust messages.getthread messages.getsource
messages.export messages.downloadattachment messages.downloadattachments messages.setflags messages.settag
messages.removetag page.index page.setup page.mailbox page.mailboxstarred page.thread page.filteredthread
preferences.show preferences.update proxy.proxy quickactions.index tags.create tags.update tags.delete
textblock.index textblockshares.index trusted_senders.list trusted_senders.settrusted trusted_senders.removetrust
""".split()}
failed = False


def ok(name, good, detail=""):
    global failed
    failed |= not good
    print(f"{'PASS' if good else 'FAIL'} {name}{f' [{detail}]' if detail else ''}", flush=True)


def lib(command):
    """Runs a function from lib.sh, so both languages share one definition of a fresh start."""
    r = subprocess.run(["bash", "-c", f'. "$TESTS/lib.sh"; {command}'], capture_output=True, text=True)
    if r.returncode:
        sys.exit(f"FAIL {command}: {r.stdout}{r.stderr}")
    return r.stdout.strip()


def sql(query):
    return subprocess.run(["podman", "exec", f"{PREFIX}pg", "psql", "-U", "nc", "-d", "nc", "-Atqc", query],
                          capture_output=True, text=True, check=True).stdout.strip()


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None


opener = urllib.request.build_opener(NoRedirect)


def call(user, verb, path, body):
    url = WEB + (path if path.startswith("/ocs") else "/index.php" + path)
    auth = base64.b64encode(f"{user}:Nc-Synth-{user}-Pw!7x".encode()).decode()
    request = urllib.request.Request(url, method=verb, data=None if verb == "GET" else json.dumps(body).encode(), headers={
        "Authorization": "Basic " + auth, "OCS-APIRequest": "true",
        "Content-Type": "application/json", "Accept": "application/json"})
    try:
        r = opener.open(request, timeout=60)
    except urllib.error.HTTPError as e:
        r = e
    return r.status, r.read(3000).decode(errors="replace"), r.headers


print("PLAN 9")
lib("fresh")
acct = sql("select id from oc_mail_accounts where user_id='alice'")
box = sql(f"select id from oc_mail_mailboxes where account_id={acct} and name='INBOX'")
msg = sql(f"select id from oc_mail_messages where mailbox_id={box} and subject='With attachment'")
SNAPSHOT = """select md5(string_agg(t::text,'|')) from (select id,email,inbound_host,inbound_port,inbound_ssl_mode,
 inbound_user,inbound_password,outbound_host,outbound_user,outbound_password,sieve_enabled,sieve_host,signature,name,
 trash_mailbox_id,drafts_mailbox_id,sent_mailbox_id,auth_method,protocol from oc_mail_accounts order by id) t"""
# A body that would do harm if any of these routes were reached.
body = {"accountName": "x", "emailAddress": "alice@example.test", "imapHost": "sink", "imapPort": 2143, "imapSslMode": "none",
        "imapUser": "x", "smtpHost": "sink", "smtpPort": 2143, "smtpSslMode": "none", "smtpUser": "x", "signature": "hacked",
        "sieveEnabled": True, "sieveHost": "sink", "sievePort": 2143, "sieveUser": "", "sievePassword": "",
        "sieveSslMode": "none", "userId": "bob", "trashMailboxId": int(box), "accountId": int(acct), "name": "hacked",
        "alias": "h@example.test", "aliasName": "h", "destFolderId": int(box), "destMailboxId": int(box), "flags": {"seen": True}}
MAIN = {"accounts": acct, "mailboxes": box, "messages": msg, "messageapi": msg, "thread": msg, "sieve": acct, "filter": acct}
PARAMS = {"accountId": acct, "mailboxId": box, "messageId": msg, "userId": "bob", "imapLabel": "$label1",
          "email": "x@example.test", "mail": "x@example.test", "address": "x@example.test", "attachmentId": "2",
          "term": "x", "filter": "starred"}

routes = json.load(open(f"{OUT}/routes.json"))
# Allowed routes that empty Mail's cache go last, so that the others still find their message.
routes.sort(key=lambda r: any(x in r["route"] for x in ("clearcache", "repair", "tags.delete")))
ok("route list is complete", len(routes) == ROUTES, f"{len(routes)} of {ROUTES}")
ok("both unknown routes are registered", {r["path"] for r in routes} >= set(PROBES))
unused = EXPECT_OPEN - {r["route"].split(".", 1)[1].lower().replace("_", "") for r in routes}
ok("every expected-open route exists", not unused, ", ".join(sorted(unused)))
# Mail registers a few routes whose method does not exist. They answer an error before any app code runs.
controllers = json.loads(subprocess.run(["podman", "exec", "-i", f"{PREFIX}nc", "php"], text=True, capture_output=True, check=True, input=r"""<?php
$o = []; foreach (glob('/var/www/html/custom_apps/mail/lib/Controller/*Controller.php') as $f) {
 preg_match_all('/public function (\w+)/', file_get_contents($f), $m); $o[strtolower(basename($f, 'Controller.php'))] = array_map('strtolower', $m[1]); }
echo json_encode($o);""").stdout)

before = sql(SNAPSHOT)
report = open(f"{OUT}/routes-result.txt", "w")
for user in ("alice", "admin"):
    wrong = refused = opened = 0
    for r in routes:
        name = r["route"].split(".", 1)[1]
        controller, method = name.lower().replace("_", "").split(".")
        want_open = f"{controller}.{method}" in EXPECT_OPEN
        if want_open and user == "admin":
            continue  # alice's IDs mean nothing to the administrator; only refusals are of interest
        verb = r["request"].split("|")[0]
        path = re.sub(r"\{(\w+)\}", lambda m: MAIN.get(controller, "1") if m[1] == "id" else PARAMS.get(m[1], "1"), r["path"])
        status, text, headers = call(user, verb, path, body)
        locked = (status == 403 and "mail archive is read-only" in text) or (
            controller == "page" and status == 303 and headers.get("Location", "").rstrip("/").endswith("/apps/mail"))
        # Nextcloud's own administrator check runs before the add-on's.
        admin_only = user != "admin" and status == 403 and not locked and "admin" in text.lower()
        no_method = status == 500 and method not in controllers.get(controller, [])
        # Mail answers 501 for the few it registers without an implementation, and for quota without server support.
        good = (not locked and status != 403 and (status < 500 or status == 501)) if want_open else (locked or admin_only or no_method)
        opened += want_open
        refused += not want_open
        wrong += not good
        line = f"{'good ' if good else 'WRONG'} {user} {verb} {r['path']} {name} -> {status} {'locked' if locked else ''}"
        print(line, file=report)
        if not good:
            print(line, text[:150].replace("\n", " "))
    ok(f"every Mail route as {user}", not wrong and refused > 100, f"{refused} refused, {opened} open, {wrong} wrong")
report.close()
ok("account rows unchanged by all of it", sql(SNAPSHOT) == before)
# Control: the unknown routes do answer without the add-on, so their refusal above came from it.
lib("addon disable")
for path in PROBES:
    status, text, _ = call("alice", "POST", path, {})
    ok(f"control: {path.rsplit('/', 1)[1]} probe answers without the add-on", status == 200 and "reached" in text, str(status))
lib("addon enable")
ok("add-on back on", "read-only" in call("alice", "POST", PROBES[0], {})[1])
sys.exit(failed)
