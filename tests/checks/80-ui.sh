# SPDX-FileCopyrightText: 2026 MinPin
# SPDX-License-Identifier: AGPL-3.0-or-later
# The interface in a real browser: refused actions are hidden, the others are there.
. "$TESTS/lib.sh"
plan 16
fresh
browser ui.js
addon disable
ok "control: without the add-on the same script finds refused actions" yes "$(yesno grep -q '^FAIL list: no refused action visible' <<<"$(browser ui.js)")"
addon enable
finish
