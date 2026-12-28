#!/bin/sh
# SPDX-FileCopyrightText: 2026 MinPin
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# install-apps [DIR]: put the image's apps into DIR (default /custom_apps), replacing each as a whole.
# Writes only inside DIR. Working names start with a dot, which Nextcloud skips when it lists apps.
set -eu

src=/apps
# Mail without the add-on is not locked, so this script never leaves mail/ there without minpinarchive/, even if it is
# killed: mail/ moves out first and back in last. The add-on comes first in this list for the same reason.
apps='minpinarchive mail'
dest=${1:-/custom_apps}

die() { echo "ERROR: $*" >&2; exit 1; }
present() { [ -e "$1" ] || [ -L "$1" ]; }

warn() { echo "WARNING: $*" >&2; }

# Rename to a free trash name. A trash copy may be partly deleted, so it is never put back.
discard() {
	present "$1" || return 0
	n=1
	while present ".mpa-trash.$n"; do n=$((n + 1)); done
	mv "$1" ".mpa-trash.$n" || warn "cannot rename $1 in $dest"
}

# Put back what an interrupted swap moved aside (the add-on first, Mail only beside it), then delete the working
# copies. A copy that cannot be deleted stays, under a name that is in nobody's way.
tidy() {
	for app in $apps; do
		if present ".mpa-old.$app" && ! present "$app" && { [ "$app" != mail ] || [ -d minpinarchive ]; }; then
			mv ".mpa-old.$app" "$app" || warn "cannot put $app back in $dest"
		fi
		discard ".mpa-new.$app"
		# Without the app in place, its old copy is the only one.
		if present "$app"; then discard ".mpa-old.$app"; fi
	done
	for old in .mpa-trash.*; do
		present "$old" || continue
		rm -rf "$old" 2>/dev/null || warn "cannot delete $old in $dest"
	done
}

current() { [ -d "$1" ] && [ ! -L "$1" ] && diff -rq "$src/$1" "$1" >/dev/null 2>&1; }

cd "$dest" || die "cannot enter $dest"
# One installer at a time on a shared volume. The kernel drops the lock when the process ends.
# The signal traps come first: PID 1 ignores a signal that it does not trap. The shell runs a trap during "wait",
# but not while a foreground command runs.
trap 'exit 129' HUP INT TERM
exec 9>>.mpa-lock || die "cannot write to $dest"
flock 9 &
wait $! || die "cannot lock $dest"
trap tidy EXIT
tidy

# Copy everything that changes before replacing anything, so that a full volume changes nothing.
changed=
for app in $apps; do
	if current "$app"; then
		echo "$app: up to date"
	else
		! present ".mpa-new.$app" || die "$dest/.mpa-new.$app is in the way"
		cp -R "$src/$app" ".mpa-new.$app" || die "cannot copy $app to $dest"
		changed="$changed $app"
	fi
done
[ -n "$changed" ] || exit 0
sync

# Move the current version aside, unless it is not there.
aside() {
	present "$1" || return 0
	! present ".mpa-old.$1" || die "$dest/.mpa-old.$1 is in the way"
	mv "$1" ".mpa-old.$1"
}

# The order matters; see "apps" above.
aside mail
case " $changed " in
*' minpinarchive '*)
	aside minpinarchive
	mv .mpa-new.minpinarchive minpinarchive
	echo "minpinarchive: installed"
	;;
esac
case " $changed " in
*' mail '*)
	mv .mpa-new.mail mail
	echo "mail: installed"
	;;
*) mv .mpa-old.mail mail ;;
esac
