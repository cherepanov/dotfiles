#!/usr/bin/env bash
# Characterization: ssh-dog wiring + one-shot smoke (no infinite loop).
set -euo pipefail
. "$(dirname "$0")/lib.sh"

printf '\n--- test_ssh_dog ---\n'

DOG=$INFRA_BIN/ssh-dog
assert_file "ssh_dog_exists" "$DOG"

assert_grep "ssh_dog_sshpass_e" "sshpass -e" "$DOG"
if grep -qE 'sshpass -p' "$DOG"; then
	FAIL=$((FAIL + 1))
	printf '  FAIL ssh_dog_no_sshpass_p\n'
else
	PASS=$((PASS + 1))
	printf '  PASS ssh_dog_no_sshpass_p\n'
fi
if grep -qE 'StrictHostKeyChecking=no' "$DOG"; then
	FAIL=$((FAIL + 1))
	printf '  FAIL ssh_dog_no_strict_hostkey_no\n'
else
	PASS=$((PASS + 1))
	printf '  PASS ssh_dog_no_strict_hostkey_no\n'
fi
assert_grep "ssh_dog_accept_new" "SSH_STRICT_HOSTKEY|accept-new" "$DOG"
# no baked-in default password on SSH_PASSWORD=
if grep -qE 'SSH_PASSWORD="\$\{SSH_DOG_SSH_PASSWORD:-download\}"' "$DOG"; then
	FAIL=$((FAIL + 1))
	printf '  FAIL ssh_dog_no_default_password\n'
else
	PASS=$((PASS + 1))
	printf '  PASS ssh_dog_no_default_password\n'
fi
assert_grep "ssh_dog_empty_default" 'SSH_PASSWORD="\$\{SSH_DOG_SSH_PASSWORD:-\}"' "$DOG"

assert_grep "ssh_dog_in_backoff" "in_backoff" "$DOG"
assert_grep "ssh_dog_last_failure" "LAST_FAILURE" "$DOG"

WD=$INFRA_BIN/nfs-watchdog.sh
assert_grep "nfs_wd_in_backoff" "in_backoff" "$WD"
assert_grep "nfs_wd_last_failure" "LAST_FAILURE" "$WD"
assert_grep "nfs_wd_mountpoint_helper" "mountpoint_is_mounted" "$WD"
if grep -qE 'mount \| grep -q "\$MOUNT_POINT"' "$WD"; then
	FAIL=$((FAIL + 1))
	printf '  FAIL nfs_wd_no_mount_grep\n'
else
	PASS=$((PASS + 1))
	printf '  PASS nfs_wd_no_mount_grep\n'
fi

# --- missing lib fails fast ---
fake_state_init
mkdir -p "$TEST_TMP/empty_lib"
set +e
INFRA_LIB=$TEST_TMP/empty_lib dash "$DOG" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "ssh_dog_missing_lib_exit" "1" "$ec"
assert_grep "ssh_dog_missing_lib_msg" "missing .*common\.sh|common\.sh" "$TEST_TMP/out.txt"

# --- one-shot smoke: stubs + INFRA_WATCHDOG_ONCE ---
fake_state_init
cat >"$TEST_TMP/bin/sshpass" <<'EOF'
#!/bin/sh
# Record argv; honor -e (SSHPASS) and exec remaining after flags
echo "sshpass $*" >>"${FAKE_STATE}/sshpass_log"
while [ $# -gt 0 ]; do
	case "$1" in
	-e) shift ;;
	-p) shift 2 ;;
	*) break ;;
	esac
done
exec "$@"
EOF
chmod +x "$TEST_TMP/bin/sshpass"
# nc / ping succeed for the happy path
cat >"$TEST_TMP/bin/nc" <<'EOF'
#!/bin/sh
exit 0
EOF
cat >"$TEST_TMP/bin/ping" <<'EOF'
#!/bin/sh
exit 0
EOF
cat >"$TEST_TMP/bin/ip" <<'EOF'
#!/bin/sh
echo "default via 192.168.2.1"
exit 0
EOF
chmod +x "$TEST_TMP/bin/nc" "$TEST_TMP/bin/ping" "$TEST_TMP/bin/ip"

ENVF=$TEST_TMP/dog.env
cat >"$ENVF" <<EOF
SSH_DOG_REMOTE_HOST=192.168.2.88
SSH_DOG_REMOTE_USER=download
SSH_DOG_SSH_PASSWORD=secret
SSH_DOG_CHECK_INTERVAL=1
SSH_DOG_MAX_RETRIES=3
SSH_DOG_BACKOFF_TIME=300
EOF

set +e
INFRA_ENV=$ENVF INFRA_LIB=$INFRA_LIB_DIR INFRA_WATCHDOG_ONCE=1 \
	dash "$DOG" >"$TEST_TMP/dog.out" 2>&1
ec=$?
set -e
assert_eq "ssh_dog_once_exit" "0" "$ec"
assert_file "ssh_dog_sshpass_ran" "$FAKE_STATE/sshpass_log"
assert_grep "ssh_dog_used_e" " -e |^sshpass -e" "$FAKE_STATE/sshpass_log"
if grep -qE ' -p |^sshpass -p' "$FAKE_STATE/sshpass_log"; then
	FAIL=$((FAIL + 1))
	printf '  FAIL ssh_dog_runtime_no_p\n'
else
	PASS=$((PASS + 1))
	printf '  PASS ssh_dog_runtime_no_p\n'
fi
assert_grep "ssh_dog_once_healthy" "healthy|SSH connection" "$TEST_TMP/dog.out"

# --- empty password fails fast ---
fake_state_init
cat >"$TEST_TMP/bin/sshpass" <<'EOF'
#!/bin/sh
exit 0
EOF
chmod +x "$TEST_TMP/bin/sshpass"
ENVF=$TEST_TMP/dog_nopw.env
cat >"$ENVF" <<EOF
SSH_DOG_REMOTE_HOST=192.168.2.88
SSH_DOG_REMOTE_USER=download
SSH_DOG_CHECK_INTERVAL=1
EOF
set +e
INFRA_ENV=$ENVF INFRA_LIB=$INFRA_LIB_DIR INFRA_WATCHDOG_ONCE=1 \
	dash "$DOG" >"$TEST_TMP/dog_nopw.out" 2>&1
ec=$?
set -e
assert_eq "ssh_dog_empty_pw_exit" "1" "$ec"
assert_grep "ssh_dog_empty_pw_msg" "SSH_DOG_SSH_PASSWORD|unset or empty" "$TEST_TMP/dog_nopw.out"

# --- ping failures do not enter backoff (aligned with nfs-watchdog) ---
fake_state_init
cat >"$TEST_TMP/bin/sshpass" <<'EOF'
#!/bin/sh
exit 0
EOF
cat >"$TEST_TMP/bin/ping" <<'EOF'
#!/bin/sh
exit 1
EOF
cat >"$TEST_TMP/bin/ip" <<'EOF'
#!/bin/sh
echo "default via 192.168.2.1"
exit 0
EOF
cat >"$TEST_TMP/bin/nc" <<'EOF'
#!/bin/sh
exit 0
EOF
chmod +x "$TEST_TMP/bin/sshpass" "$TEST_TMP/bin/ping" "$TEST_TMP/bin/ip" "$TEST_TMP/bin/nc"
ENVF=$TEST_TMP/dog_ping.env
cat >"$ENVF" <<EOF
SSH_DOG_REMOTE_HOST=192.168.2.88
SSH_DOG_REMOTE_USER=download
SSH_DOG_SSH_PASSWORD=secret
SSH_DOG_CHECK_INTERVAL=0
SSH_DOG_MAX_RETRIES=3
SSH_DOG_BACKOFF_TIME=300
EOF
set +e
INFRA_ENV=$ENVF INFRA_LIB=$INFRA_LIB_DIR INFRA_WATCHDOG_MAX_ITERS=3 \
	dash "$DOG" >"$TEST_TMP/dog_ping.out" 2>&1
ec=$?
set -e
assert_eq "ssh_dog_ping_fail_exit" "0" "$ec"
assert_grep "ssh_dog_ping_network_down" "Network not available|not reachable" "$TEST_TMP/dog_ping.out"
if grep -q "In backoff period" "$TEST_TMP/dog_ping.out"; then
	FAIL=$((FAIL + 1))
	printf '  FAIL ssh_dog_ping_no_backoff\n'
else
	PASS=$((PASS + 1))
	printf '  PASS ssh_dog_ping_no_backoff\n'
fi

# --- nfs-watchdog: /mnt/nfs2 must not count as /mnt/nfs ---
fake_state_init
mounts=$TEST_TMP/mounts.txt
printf '%s\n' '192.168.2.88:/mnt/arch /mnt/nfs2 nfs4 ro 0 0' >"$mounts"
cat >"$TEST_TMP/bin/ping" <<'EOF'
#!/bin/sh
exit 0
EOF
cat >"$TEST_TMP/bin/ip" <<'EOF'
#!/bin/sh
echo "default via 192.168.2.1"
exit 0
EOF
cat >"$TEST_TMP/bin/nc" <<'EOF'
#!/bin/sh
exit 0
EOF
cat >"$TEST_TMP/bin/lsmod" <<'EOF'
#!/bin/sh
echo "nfs 1 0"
echo "nfsv4 1 0"
echo "sunrpc 1 0"
exit 0
EOF
cat >"$TEST_TMP/bin/modprobe" <<'EOF'
#!/bin/sh
exit 0
EOF
cat >"$TEST_TMP/bin/mount" <<'EOF'
#!/bin/sh
echo "mount $*" >>"${FAKE_STATE}/mount_log"
# pretend success for -t nfs
exit 0
EOF
cat >"$TEST_TMP/bin/umount" <<'EOF'
#!/bin/sh
exit 0
EOF
cat >"$TEST_TMP/bin/ls" <<'EOF'
#!/bin/sh
exit 0
EOF
chmod +x "$TEST_TMP/bin/"*
mp=$TEST_TMP/mnt_nfs
mkdir -p "$mp"
ENVF=$TEST_TMP/nfs_wd.env
cat >"$ENVF" <<EOF
NFS_SERVER=192.168.2.88
NFS_PATH=/mnt/arch
MOUNT_POINT=$mp
NFS_WD_CHECK_INTERVAL=0
NFS_WD_MAX_RETRIES=3
NFS_WD_BACKOFF_TIME=300
EOF
set +e
INFRA_ENV=$ENVF INFRA_LIB=$INFRA_LIB_DIR INFRA_MOUNTS_FILE=$mounts INFRA_WATCHDOG_ONCE=1 \
	dash "$WD" >"$TEST_TMP/nfs_wd.out" 2>&1
ec=$?
set -e
assert_eq "nfs_wd_once_exit" "0" "$ec"
assert_file "nfs_wd_tried_mount" "$FAKE_STATE/mount_log"
assert_grep "nfs_wd_mount_target" "$mp|:/mnt/arch" "$FAKE_STATE/mount_log"

summary test_ssh_dog
