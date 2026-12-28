# SPDX-FileCopyrightText: 2026 MinPin
# SPDX-License-Identifier: AGPL-3.0-or-later
# Stars and labels set in a real browser survive a reload and reach the mail server.
. "$TESTS/lib.sh"
plan 11
unthrottle; imap clear
fresh
ok "start: no star on the mail server" no "$(imap '\Flagged')"
ok "start: no label on the mail server" no "$(imap '$label2')"
browser labels.js
ok "the mail server has the star" yes "$(imap '\Flagged')"
ok "the mail server has the label" yes "$(imap '$label2')"
imap clear
ok "control: the same question answers no after clearing" no "$(imap '\Flagged')"
finish
