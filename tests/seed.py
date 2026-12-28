# SPDX-FileCopyrightText: 2026 MinPin
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Synthetic mail. Usage: seed.py ping PORT | seed.py seed PORT"""
import email.utils
import imaplib
import sys
import time
from email.message import EmailMessage

USERS = (("alice@example.test", "Synth-alice-pw-1"), ("bob@example.test", "Synth-bob-pw-2"))


def message(subject, body, to, i, attach=False):
    m = EmailMessage()
    m["From"] = f"Sender {i % 7} <sender{i % 7}@example.test>"
    m["To"] = to
    m["Subject"] = subject
    when = time.time() - 86400 * 30 + i * 60
    m["Date"] = email.utils.formatdate(when)
    m["Message-ID"] = f"<{to.split('@')[0]}-{subject.replace(' ', '-').replace('/', '-')}-{i}@example.test>"
    m.set_content(body)
    if attach:
        m.add_attachment(b"synthetic,attachment\n1,2\n", maintype="text", subtype="csv", filename="ledger-synthetic.csv")
    return m.as_bytes(), imaplib.Time2Internaldate(when)


def main():
    action, port = sys.argv[1], int(sys.argv[2])
    if action == "ping":
        imaplib.IMAP4("127.0.0.1", port, timeout=3).logout()
        return
    for user, password in USERS:
        c = imaplib.IMAP4("127.0.0.1", port, timeout=30)
        c.login(user, password)

        def put(box, raw, when):
            status, detail = c.append(f'"{box}"', None, when, raw)
            assert status == "OK", detail

        for box in ("Projects", "Projects/2024", "Projects/2025"):
            c.create(f'"{box}"')
        for box, count in (("INBOX", 30), ("Projects/2024", 8), ("Projects/2025", 8)):
            for i in range(count):
                put(box, *message(f"{box} note {i}", f"Synthetic body {i} in {box} for {user}.\n", user, i))
        put("INBOX", *message("Quarterly pangolin report", "Nothing special in here.\n", user, 101))
        put("INBOX", *message("Ordinary subject alpha", "The hidden word is zyzzyvaquartz.\n", user, 102))
        put("INBOX", *message("With attachment", "See the attached file.\n", user, 103, attach=True))
        c.logout()


main()
