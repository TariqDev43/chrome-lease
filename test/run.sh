#!/usr/bin/env bash
# Tests for chrome-lease. Uses a stand-in browser (a copy of bash named
# fakebrowser that idles), never a real one. Run: bash test/run.sh
# Scratch space: ${CHROME_LEASE_TEST_TMP:-${TMPDIR:-/tmp}/chrome-lease-test} (set CHROME_LEASE_TEST_TMP to move it).
set -u
HERE=$(cd "$(dirname "$0")/.." && pwd)
CL=$HERE/chrome-lease
ROOT=${CHROME_LEASE_TEST_TMP:-${TMPDIR:-/tmp}/chrome-lease-test}
T=$ROOT/run.$$
mkdir -p "$T/bin"
cp "$(command -v bash)" "$T/bin/fakebrowser"         # process name "fakebrowser"
printf 'while :; do sleep 1; done\n' > "$T/bin/fake.sh"   # idles until killed
FAKE=$T/bin/fakebrowser; FS=$T/bin/fake.sh
pass=0; fail=0; foreign_pid=

cleanup() {   # only processes started from this sandbox's fakebrowser
  pkill -TERM -f "^$FAKE " 2>/dev/null; sleep 0.3; pkill -KILL -f "^$FAKE " 2>/dev/null
  rm -rf "$T"
}
trap cleanup EXIT

ok() { pass=$((pass + 1)); echo "  ok   $1"; }
bad() { fail=$((fail + 1)); echo "  FAIL $1"; }
check() { local name=$1; shift; if "$@"; then ok "$name"; else bad "$name"; fi; }

n=0
newenv() {   # fresh state dir + settings for one test
  n=$((n + 1))
  export CHROME_LEASE_STATE_DIR=$T/s$n
  export CHROME_LEASE_CONFIG=$T/none
  export CHROME_LEASE_BROWSER=$FAKE CHROME_LEASE_ARGS=$FS CHROME_LEASE_SETTLE=0.3
  unset CHROME_LEASE_START CHROME_LEASE_STOP CHROME_LEASE_RUNNING CHROME_LEASE_READY \
        CHROME_LEASE_READY_TIMEOUT CHROME_LEASE_IDLE_MIN CHROME_LEASE_EXPIRY_MIN
  S=$CHROME_LEASE_STATE_DIR
}
cl() { "$CL" "$@"; }
alive() { kill -0 "$1" 2>/dev/null; }
bpid() { cut -d' ' -f1 "$S/browser.pid" 2>/dev/null; }
count_fake() { pgrep -fc "^$FAKE " ; }
old() { touch -d "$1" "${@:2}"; }     # backdate files
epoch_ago() { echo $(( $(date +%s) - $1 )); }

echo "basics"
newenv
check "--version" bash -c "'$CL' --version | grep -q '^chrome-lease '"
check "help exits 0" cl help >/dev/null
cl bogus >/dev/null 2>&1; check "unknown command exits 2" [ $? -eq 2 ]
check "status with nothing: stopped, no leases" bash -c "'$CL' status | grep -q 'browser: stopped' && '$CL' status | grep -q none"

echo "names"
newenv
for w in "../x" ".x" "a/b" "" "a b" "$(printf 'a%.0s' $(seq 1 65))" '$(id)'; do
  cl use "$w" >/dev/null 2>&1; rc=$?
  check "rejects name '${w:0:20}'" [ $rc -eq 2 ]
done
check "no browser started by bad names" [ "$(count_fake)" = 0 ]
cl done "../x" >/dev/null 2>&1; check "done rejects bad name" [ $? -eq 2 ]
cl use "agent-1.a_b" >/dev/null 2>&1; check "accepts agent-1.a_b" [ $? -eq 0 ]
cl stop --force >/dev/null

echo "use / done / status / who"
newenv
out=$(cl use alice); rc=$?
check "use starts the browser (exit 0)" [ $rc -eq 0 ]
p=$(bpid)
check "browser pid recorded and alive" alive "$p"
check "lease file exists" [ -f "$S/leases/alice" ]
check "status shows running + lease" bash -c "'$CL' status | grep -q 'running (started by chrome-lease' && '$CL' status | grep -q alice"
cl use alice >/dev/null; check "second use keeps the same browser" [ "$(bpid)" = "$p" ]
check "who shows entries" bash -c "'$CL' who 5 | grep -q 'use  alice'"
check "who rejects non-number" bash -c "! '$CL' who x 2>/dev/null"
out=$(cl done alice); check "done drops lease" bash -c "[ ! -f '$S/leases/alice' ]"
cl done alice >/dev/null 2>&1; rc=$?; out=$(cl done alice 2>&1)
check "done without lease: exit 1 and says so" bash -c "[ $rc -eq 1 ] && echo '$out' | grep -q 'no lease named'"
cl stop >/dev/null; check "stop with no leases stops the browser" bash -c "! kill -0 $p 2>/dev/null"
check "stop when stopped says so, exit 0" bash -c "'$CL' stop | grep -q 'already stopped'"

echo "two holders"
newenv
cl use a >/dev/null; cl use b >/dev/null; p=$(bpid)
cl done a >/dev/null
echo $(epoch_ago 7200) > "$S/last-release"; echo $(epoch_ago 7200) > "$S/started"
cl idle-check; check "idle-check keeps browser while b holds a lease" alive "$p"
cl done b >/dev/null
cl idle-check; check "idle-check keeps browser right after last release" alive "$p"
echo $(epoch_ago 700) > "$S/last-release"
cl idle-check; check "idle-check stops browser after 10+ idle minutes" bash -c "! kill -0 $p 2>/dev/null"
check "idle stop is logged" bash -c "grep -q 'idle 10 min' '$S/who.log'"

echo "idle minutes setting"
newenv; export CHROME_LEASE_IDLE_MIN=30
cl use a >/dev/null; p=$(bpid); cl done a >/dev/null
echo $(epoch_ago 700) > "$S/last-release"; echo $(epoch_ago 7000) > "$S/started"
cl idle-check; check "11 min idle with IDLE_MIN=30: kept" alive "$p"
echo $(epoch_ago 1900) > "$S/last-release"
cl idle-check; check "31 min idle with IDLE_MIN=30: stopped" bash -c "! kill -0 $p 2>/dev/null"

echo "lease expiry"
newenv
cl use forgotten >/dev/null; p=$(bpid)
old "-4 hours" "$S/leases/forgotten"; echo $(epoch_ago 14400) > "$S/started"; echo $(epoch_ago 14400) > "$S/last-release"
check "status marks expired lease" bash -c "'$CL' status | grep -q 'forgotten EXPIRED'"
cl idle-check; check "expired lease does not keep the browser" bash -c "! kill -0 $p 2>/dev/null"
newenv; export CHROME_LEASE_EXPIRY_MIN=5
cl use x >/dev/null; p=$(bpid); old "-4 minutes" "$S/leases/x"
check "4 min old lease with EXPIRY_MIN=5 still counts" bash -c "'$CL' status | grep -q 'x since'"
old "-6 minutes" "$S/leases/x"
check "6 min old lease with EXPIRY_MIN=5 expired" bash -c "'$CL' status | grep -q 'x EXPIRED'"
cl stop >/dev/null; check "stop ignores expired lease" bash -c "! kill -0 $p 2>/dev/null"

echo "stop"
newenv
cl use a >/dev/null; p=$(bpid)
out=$(cl stop); rc=$?
check "stop refuses while a lease is held (exit 1)" [ $rc -eq 1 ]
check "  and lists the holder" bash -c "echo '$out' | grep -q '^a$'"
check "  and leaves the browser running" alive "$p"
cl stop --force >/dev/null; check "stop --force stops it" bash -c "! kill -0 $p 2>/dev/null"
check "  and clears leases" bash -c "[ ! -e '$S/leases/a' ]"
cl stop bogus >/dev/null 2>&1; check "stop with bad option exits 2" [ $? -eq 2 ]

echo "start failures"
newenv
printf '#!/bin/sh\nexit 3\n' > "$T/bin/dies"; chmod +x "$T/bin/dies"
CHROME_LEASE_BROWSER=$T/bin/dies cl use a >/dev/null 2>&1; rc=$?
check "browser that exits at once: use exits non-zero" [ $rc -ne 0 ]
check "  lease dropped" [ ! -e "$S/leases/a" ]
CHROME_LEASE_BROWSER=$T/bin/nonexistent cl use a >/dev/null 2>&1; rc=$?
check "missing browser: use exits non-zero, no lease" bash -c "[ $rc -ne 0 ] && [ ! -e '$S/leases/a' ]"
CHROME_LEASE_READY=false CHROME_LEASE_READY_TIMEOUT=2 cl use a >/dev/null 2>&1; rc=$?
check "never ready: use exits non-zero" [ $rc -ne 0 ]
check "  lease dropped, our browser stopped" bash -c "[ ! -e '$S/leases/a' ] && [ \$(pgrep -fc '^$FAKE ') = 0 ]"
touch "$T/ready-flag"
CHROME_LEASE_READY="test -e $T/ready-flag" cl use a >/dev/null 2>&1; rc=$?
check "ready check that passes: use succeeds" [ $rc -eq 0 ]
cl stop --force >/dev/null

echo "foreign browser left alone"
newenv
"$FAKE" "$FS" & foreign_pid=$!; sleep 0.3
out=$(cl use a); rc=$?
check "use with browser already open: exit 0, says not ours" bash -c "[ $rc -eq 0 ] && echo '$out' | grep -q 'not started by chrome-lease'"
check "  no second browser started" [ "$(count_fake)" = 1 ]
cl done a >/dev/null; echo $(epoch_ago 7200) > "$S/last-release"
cl idle-check; check "idle-check does not stop it" alive "$foreign_pid"
cl stop >/dev/null 2>&1; rc=$?
check "stop refuses it (exit 1)" bash -c "[ $rc -eq 1 ] && kill -0 $foreign_pid"
check "status says left alone" bash -c "'$CL' status | grep -q 'left alone'"
kill "$foreign_pid"; wait "$foreign_pid" 2>/dev/null; foreign_pid=

echo "reused pid"
newenv; mkdir -p "$S"
"$FAKE" "$FS" & other=$!; sleep 0.2
echo "$other 1" > "$S/browser.pid"                   # right pid, wrong start time
echo $(epoch_ago 7200) > "$S/last-release"
out=$(cl status)
check "wrong start time is not ours (treated as foreign here)" bash -c "echo '$out' | grep -q 'left alone'"
cl idle-check; cl stop >/dev/null 2>&1
check "unrelated process with that pid survives" alive "$other"
check "stale pid file removed" [ ! -e "$S/browser.pid" ]
kill "$other"; wait "$other" 2>/dev/null
check "pid file of a dead process is ignored" bash -c "echo '99999999 5' > '$S/browser.pid'; '$CL' status | grep -q 'browser: stopped'"

echo "races"
newenv
for i in 1 2 3 4 5 6; do cl use "r$i" >/dev/null 2>&1 & done; wait
check "6 parallel use: exactly one browser" [ "$(count_fake)" = 1 ]
check "  and 6 leases" [ "$(ls "$S/leases" | wc -l)" = 6 ]
cl stop --force >/dev/null
bad_race=0
for i in $(seq 1 8); do
  newenv
  cl use seed >/dev/null; cl done seed >/dev/null
  echo $(epoch_ago 7200) > "$S/last-release"; echo $(epoch_ago 7200) > "$S/started"
  cl idle-check & cl use racer >/dev/null 2>&1 & wait
  # if racer holds a lease, the browser must be up
  if [ -f "$S/leases/racer" ]; then alive "$(bpid)" 2>/dev/null || bad_race=1; fi
  cl stop --force >/dev/null 2>&1
done
check "8x use racing idle-check: a lease holder always has a browser" [ $bad_race -eq 0 ]
newenv; cl use a >/dev/null
check "lock is not inherited by the browser (free once use returns)" bash -c "flock -n -x '$S/lock' true"
cl stop --force >/dev/null

echo "custom start/stop commands"
newenv
export CHROME_LEASE_START="echo started >> $T/custom.log; $FAKE $FS </dev/null >/dev/null 2>&1 & echo \$! > $T/custom.pid"
export CHROME_LEASE_STOP="kill \$(cat $T/custom.pid); rm -f $T/custom.pid"
export CHROME_LEASE_RUNNING="test -e $T/custom.pid && kill -0 \$(cat $T/custom.pid)"
cl use a >/dev/null; rc=$?; sleep 0.2; cp=$(cat "$T/custom.pid")
check "custom: use runs start command once" bash -c "[ $rc -eq 0 ] && [ \$(wc -l < $T/custom.log) = 1 ]"
cl use b >/dev/null; check "custom: second use does not start again" bash -c "[ \$(wc -l < $T/custom.log) = 1 ]"
cl done a >/dev/null; cl done b >/dev/null; echo $(epoch_ago 700) > "$S/last-release"; echo $(epoch_ago 900) > "$S/started"
cl idle-check; sleep 0.3; check "custom: idle-check runs stop command" bash -c "! kill -0 $cp 2>/dev/null"
unset CHROME_LEASE_RUNNING
cl status >/dev/null 2>&1; check "custom: START without RUNNING is a usage error" [ $? -eq 2 ]
export CHROME_LEASE_RUNNING=false CHROME_LEASE_START=false
cl use a >/dev/null 2>&1; rc=$?
check "custom: failing start command: non-zero, lease dropped" bash -c "[ $rc -ne 0 ] && [ ! -e '$S/leases/a' ]"

echo "config file"
newenv
printf 'CHROME_LEASE_IDLE_MIN=1\nCHROME_LEASE_EXPIRY_MIN=2\n' > "$T/cfg"
export CHROME_LEASE_CONFIG=$T/cfg
cl use a >/dev/null; p=$(bpid); cl done a >/dev/null
echo $(epoch_ago 90) > "$S/last-release"; echo $(epoch_ago 900) > "$S/started"
cl idle-check; check "config file IDLE_MIN=1 applies" bash -c "! kill -0 $p 2>/dev/null"
cl use a >/dev/null; p=$(bpid); cl done a >/dev/null
echo $(epoch_ago 90) > "$S/last-release"; echo $(epoch_ago 900) > "$S/started"
CHROME_LEASE_IDLE_MIN=60 cl idle-check; check "environment beats the config file" alive "$p"
cl stop --force >/dev/null

echo
if command -v shellcheck >/dev/null; then
  if shellcheck "$CL" "$0"; then echo "shellcheck: clean"; else fail=$((fail + 1)); echo "shellcheck: findings"; fi
else echo "shellcheck: not installed (skipped)"; fi
echo "RESULT: $pass passed, $fail failed"
[ $fail -eq 0 ]
