#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 MinPin
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Builds the container image from the committed tree and checks what its installer does to a volume.
# Prints PASS and FAIL lines and exits non-zero on any failure.
#
# Environment:
#   MPA_PREFIX  prefix of every container, volume and image tag (default minpinarchive-image-test-);
#               each run adds its own random part, so that runs never share an object
#   MPA_PULL    podman pull policy (default missing)
set -euo pipefail
export LC_ALL=C

TESTS=$(cd "$(dirname "$0")" && pwd)
ROOT=$(dirname "$TESTS")
PREFIX=${MPA_PREFIX:-minpinarchive-image-test-}
PULL=${MPA_PULL:-missing}
OUT=$TESTS/.out/${PREFIX%-}
PREFIX=$PREFIX$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n')-
CACHE=${XDG_CACHE_HOME:-$HOME/.cache}/minpinarchive-tests
IMAGE=localhost/${PREFIX}image:test
VOLUMES=(empty old ro pair kill stuck)
CONTAINERS=(run a b hold)

die() { echo "ERROR: $*" >&2; exit 1; }
pin() { sed -n "s/^$1=//p" "$TESTS/run.sh"; }
info() { sed -n "s:.*<$1>\(.*\)</$1>.*:\1:p" "$TMP/src/minpinarchive/appinfo/info.xml"; }

passed=0 failed=0
check() { # check WHAT COMMAND...
	local what=$1; shift
	if "$@" >> "$OUT/checks.log" 2>&1; then passed=$((passed + 1)); echo "PASS $what"
	else failed=$((failed + 1)); echo "FAIL $what"; fi
}

for tool in podman curl git sha256sum tar; do command -v $tool >/dev/null || die "$tool is needed"; done
mkdir -p "$OUT" "$CACHE"
: > "$OUT/checks.log"
TMP=$(mktemp -d)
cleanup() {
	local n
	for n in "${CONTAINERS[@]}"; do podman rm -f -t 0 --ignore "$PREFIX$n" >/dev/null 2>&1 || true; done
	for n in "${VOLUMES[@]}"; do podman volume rm -f "$PREFIX$n" >/dev/null 2>&1 || true; done
	podman rmi --ignore "$IMAGE" >/dev/null 2>&1 || true
	rm -rf "$TMP"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# A scratch clone with untracked files in it, built the way the README says.
git clone -q "$ROOT" "$TMP/clone"
echo '<?php // stray' > "$TMP/clone/minpinarchive/lib/Stray.php"
echo stray > "$TMP/clone/minpinarchive/.env"
mkdir "$TMP/src"
git -C "$TMP/clone" archive HEAD minpinarchive LICENSE | tar -x -C "$TMP/src"
build() { # build TAG [VERSION]
	git -C "$TMP/clone" archive HEAD |
		podman build --pull="$PULL" --layers=false -t "$1" ${2+--build-arg VERSION="$2"} -f Containerfile -
}

echo "== building $IMAGE"
build "$IMAGE" "$(info version)" > "$OUT/build.log" 2>&1 ||
	{ tail -20 "$OUT/build.log"; die "build failed; see $OUT/build.log"; }
# A build that goes through by mistake is removed at once.
# The reason counts: a failed download must not pass for a refusal.
rejects() {
	if build "$IMAGE-bad" "$@" > "$OUT/bad.log" 2>&1; then podman rmi "$IMAGE-bad"; return 1; fi
	grep -q "^ERROR: build with --build-arg VERSION=$(info version)" "$OUT/bad.log"
}
check "build without VERSION fails" rejects
check "build with a VERSION other than info.xml's fails" rejects 0.0.0

# The expected files come from this checkout and from the official tarball, not from the image.
MAIL_VERSION=$(pin MAIL_VERSION) MAIL_SHA256=$(pin MAIL_SHA256)
tarball=$CACHE/mail-v$MAIL_VERSION.tar.gz
if ! echo "$MAIL_SHA256  $tarball" | sha256sum -c --status 2>/dev/null; then
	curl -fsSL --retry 3 -o "$tarball.part" \
		"https://github.com/nextcloud-releases/mail/releases/download/v$MAIL_VERSION/mail-v$MAIL_VERSION.tar.gz"
	echo "$MAIL_SHA256  $tarball.part" | sha256sum -c --status || die "checksum mismatch for Mail"
	mv "$tarball.part" "$tarball"
fi
tar -xzf "$tarball" -C "$TMP/src"
mv "$TMP/src/LICENSE" "$TMP/src/minpinarchive/LICENSE"

# Every entry with its type, and every file with its checksum. Runs here and in the container.
LIST='cd "$1" && { find minpinarchive mail ! -type f -exec stat -c "%F %n" {} + ; find minpinarchive mail -type f -exec sha256sum {} + ; } | sort'
sh -c "$LIST" sh "$TMP/src" > "$TMP/want"

# As a cluster would run it: UID 33, read-only root, no capabilities, no network.
# Logs go to a file: the listings below are tens of thousands of lines, and journald, the default on some systems,
# drops lines above its rate limit, also the one that hold() waits for.
HARD=(--log-driver=k8s-file --pull=never --network=none --user=33:33 --read-only --read-only-tmpfs=false --cap-drop=all --security-opt=no-new-privileges)
install() { podman run --rm --name "$PREFIX${2:-run}" "${HARD[@]}" -v "$PREFIX$1:/custom_apps" "$IMAGE"; }
in_volume() { podman run --rm --name "${PREFIX}run" "${HARD[@]}" -v "$PREFIX$1:/custom_apps" --entrypoint sh "$IMAGE" -ec "$2" sh "${@:3}"; }
matches() { in_volume "$1" "$LIST" /custom_apps > "$TMP/got" && diff "$TMP/want" "$TMP/got"; }
only() { [ "$(in_volume "$1" 'ls -A /custom_apps | sort | tr "\n" " "')" = "$2 " ]; }
snapshot() { in_volume "$1" 'cd /custom_apps && find . ! -name .mpa-lock -exec stat -c "%i %F %s %Y %n" {} + | sort'; }
refuses() { local rc=0; "$@" || rc=$?; echo "exit $rc"; [ $rc -ne 0 ] && [ $rc -lt 125 ]; }

for n in "${VOLUMES[@]}"; do podman volume create "$PREFIX$n" >/dev/null; done
# The volume takes the owner of the image's directory only if that exists, so hand it to UID 33 here.
for n in "${VOLUMES[@]}"; do
	podman run --rm --name "${PREFIX}run" --pull=never --network=none --user=0 -v "$PREFIX$n:/custom_apps" \
		--entrypoint chown "$IMAGE" 33:33 /custom_apps
done

label() { podman image inspect -f "{{index .Config.Labels \"org.opencontainers.image.$1\"}}" "$IMAGE"; }
arg() { sed -n "s/^ARG $1=//p" "$ROOT/Containerfile"; }
check "Mail version and checksum equal tests/run.sh" test "$(arg MAIL_VERSION) $(arg MAIL_SHA256)" = "$MAIL_VERSION $MAIL_SHA256"
check "version label equals info.xml" test "$(label version)" = "$(info version)"
check "source label equals info.xml" test "$(label source)" = "$(info repository)"
check "licence label is set" test "$(label licenses)" = AGPL-3.0-or-later
check "image runs as UID 33" test "$(podman image inspect -f '{{.Config.User}}' "$IMAGE")" = 33:33

check "installs into an empty volume" install empty
check "empty volume: files equal the sources" matches empty
check "empty volume: no working copies left" only empty ".mpa-lock mail minpinarchive"
before=$(snapshot empty)
check "second run succeeds" install empty
check "second run changes nothing" test "$(snapshot empty)" = "$before"

# An older add-on, a half-copied Mail, leftovers of a killed run, and things that are not ours.
in_volume old 'cd /custom_apps
	cp -R /apps/minpinarchive . && echo old >> minpinarchive/appinfo/info.xml && echo gone > minpinarchive/removed.php
	mkdir -p mail/appinfo && echo half > mail/appinfo/info.xml
	mkdir -p .mpa-new.mail/lib .mpa-old.minpinarchive other/appinfo .hidden
	echo partial > .mpa-new.mail/lib/x && echo unrelated > other/appinfo/info.xml && echo keep > .hidden/file'
others='cd /custom_apps && find other .hidden -exec stat -c "%i %F %s %Y %n" {} + | sort'
before=$(in_volume old "$others")
check "installs over an older and half-copied version" install old
check "upgrade: files equal the sources, removed files gone" matches old
check "upgrade: leftovers cleaned up" only old ".hidden .mpa-lock mail minpinarchive other"
check "upgrade: unrelated entries untouched" test "$(in_volume old "$others")" = "$before"

# Killed between the two renames: the old copy is aside and nothing has the app's name.
in_volume old 'cd /custom_apps && mv mail .mpa-old.mail'
check "recovers from a run killed between renames" install old
check "recovery: files equal the sources" matches old
check "recovery: leftovers cleaned up" only old ".hidden .mpa-lock mail minpinarchive other"

in_volume ro 'cd /custom_apps && mkdir -p mail/appinfo minpinarchive && echo old > mail/appinfo/info.xml && echo old > minpinarchive/f'
before=$(snapshot ro)
check "read-only destination: exits non-zero" refuses podman run --rm --name "${PREFIX}run" "${HARD[@]}" -v "${PREFIX}ro:/custom_apps:ro" "$IMAGE"
check "read-only destination: old version unchanged" test "$(snapshot ro)" = "$before"

# A volume too small for the new copy, seeded with an old version and then filled to the last block.
full='cd /custom_apps
	mkdir -p mail/appinfo minpinarchive && echo old > mail/appinfo/info.xml && echo old > minpinarchive/f
	old() { find mail minpinarchive -type f -exec sha256sum {} + | sort; }
	before=$(old)
	dd if=/dev/zero of=filler bs=1M count=$1 2>/dev/null || true
	rc=0; install-apps /custom_apps || rc=$?
	echo "exit $rc"
	[ $rc -ne 0 ] && [ "$(old)" = "$before" ] && [ "$(ls -A | sort | tr "\n" " ")" = ".mpa-lock filler mail minpinarchive " ]'
on_tmpfs() { podman run --rm --name "${PREFIX}run" "${HARD[@]}" --tmpfs /custom_apps:rw,size=16m,mode=1777 --entrypoint sh "$IMAGE" -ec "$full" sh "$1"; }
check "full destination: exits non-zero, old version kept" on_tmpfs 16
check "destination filling up during the copy: exits non-zero, old version kept" on_tmpfs 8

# Kills the installer (SIGKILL) after its Nth rename, for every N until it gets to the end, and then does the same
# to the run that repairs it, for every M. A "mv" on PATH does the killing. Each time, mail/ must not be there without
# minpinarchive/, and a run that is left alone must finish the job. Small stand-ins over /apps keep the many runs quick.
sweep='mkdir /tmp/shim
	printf "%s\n" "#!/bin/sh" "/bin/mv \"\$@\" || exit" "echo >> /tmp/renames" \
		"[ \$(wc -l < /tmp/renames) -ne \$KILL_AT ] || kill -9 \$PPID" > /tmp/shim/mv
	chmod 755 /tmp/shim/mv
	for app in minpinarchive mail; do mkdir -p /apps/$app/appinfo && echo $app > /apps/$app/appinfo/info.xml; done
	cd /custom_apps
	fail() { echo "$scenario, killed after renames $n and $m: $*"; ls -A; exit 1; }
	stale() { echo stale >> "$1/appinfo/info.xml"; }
	seed() {
		rm -rf ./* ./.mpa-*
		[ $scenario = new ] && return
		cp -R /apps/minpinarchive /apps/mail .
		case $scenario in both) stale minpinarchive; stale mail ;; addon) stale minpinarchive ;; mail) stale mail ;; esac
	}
	killed() { # killed N: true if the run was killed, false if it finished
		rm -f /tmp/renames
		rc=0; KILL_AT=$1 PATH=/tmp/shim:$PATH install-apps /custom_apps >/dev/null || rc=$?
		[ $rc -eq 0 ] && return 1
		[ $rc -eq 137 ] || fail "exit $rc"
		if [ -e mail ] && [ ! -d minpinarchive ]; then fail "Mail without the add-on"; fi
	}
	repaired() {
		install-apps /custom_apps >/dev/null || fail "repair failed"
		diff -r /apps/minpinarchive minpinarchive && diff -r /apps/mail mail || fail "wrong files"
		[ "$(ls -A | sort | tr "\n" " ")" = ".mpa-lock mail minpinarchive " ] || fail "leftovers"
	}
	for scenario in both addon mail new; do
		n=1 m=0
		while seed; killed $n; do
			m=1
			while seed; killed $n; killed $m; do repaired; m=$((m + 1)); done
			repaired
			n=$((n + 1)); m=0
		done
		echo "$scenario: $((n - 1)) kill points"
		case $scenario in both) least=6 ;; addon) least=5 ;; mail) least=3 ;; new) least=2 ;; esac
		[ $((n - 1)) -ge $least ] || fail "too few kill points"
	done'
check "killed at any rename: Mail never without the add-on, next run repairs" \
	podman run --rm --name "${PREFIX}run" "${HARD[@]}" --tmpfs /tmp:rw,exec --tmpfs /apps:rw,mode=1777,notmpcopyup -v "${PREFIX}kill:/custom_apps" \
	--entrypoint sh "$IMAGE" -ec "$sweep"

# Leftovers and old versions with a directory that UID 33 cannot empty.
stick='cd /custom_apps
	for d in "$@"; do mkdir -p "$d/locked" && echo x > "$d/locked/f" && chmod 555 "$d/locked"; done'
in_volume stuck "$stick" .mpa-old.mail .mpa-new.minpinarchive mail minpinarchive
warns() { install stuck 2>&1 | tee "$OUT/stuck.log" && grep -q '^WARNING: cannot delete' "$OUT/stuck.log"; }
check "undeletable leftovers: installs, with a warning" warns
check "undeletable leftovers: files equal the sources" matches stuck
check "undeletable leftovers: a second run works" warns
in_volume stuck "$stick" minpinarchive
check "undeletable leftovers: a later upgrade works" warns
check "undeletable leftovers: files equal the sources after it" matches stuck

# A third process holds the lock, so that both installers are known to wait for it at the same time.
hold() {
	podman run -d --name "${PREFIX}hold" "${HARD[@]}" -v "${PREFIX}pair:/custom_apps" --entrypoint sh "$IMAGE" \
		-c 'exec 9>>/custom_apps/.mpa-lock && flock 9 && echo held && exec sleep 600' >/dev/null
	until_true eval 'podman logs "${PREFIX}hold" 2>/dev/null | grep -q held'
}
until_true() { local i; for i in $(seq 100); do "$@" && return; sleep 0.2; done; return 1; }
waiting() { podman top "$PREFIX$1" args 2>/dev/null | grep -q '^flock 9'; }
running() { [ "$(podman inspect -f '{{.State.Running}}' "$PREFIX$1")" = true ]; }

check "a third process holds the lock" hold
install pair a > "$OUT/pair-a.log" 2>&1 & a=$!
check "installer waiting for the lock is seen" until_true waiting a
stops() {
	podman kill --signal TERM "${PREFIX}a" && until_true eval '! kill -0 $a 2>/dev/null' && { local rc=0; wait $a || rc=$?; [ $rc -eq 129 ]; }
}
check "SIGTERM ends an installer that waits for the lock" stops
podman rm -f -t 0 --ignore "${PREFIX}a" >/dev/null

install pair a > "$OUT/pair-a.log" 2>&1 & a=$!
install pair b > "$OUT/pair-b.log" 2>&1 & b=$!
check "two installers at once: the first waits" until_true waiting a
check "two installers at once: the second waits" until_true waiting b
check "two installers at once: both still running" eval 'running a && running b'
check "two installers at once: nothing installed while the lock is held" only pair .mpa-lock
podman rm -f -t 0 "${PREFIX}hold" >/dev/null
check "two installers at once: the first succeeds" wait $a
check "two installers at once: the second succeeds" wait $b
check "two installers at once: files equal the sources" matches pair
check "two installers at once: no working copies left" only pair ".mpa-lock mail minpinarchive"

echo "SUMMARY pass=$passed fail=$failed"
[ $failed -eq 0 ]
