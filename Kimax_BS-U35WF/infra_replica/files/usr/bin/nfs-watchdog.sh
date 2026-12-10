#!/bin/ash
# infra_replica: NFS client watchdog
INFRA_ENV="${INFRA_ENV:-/etc/infra_replica.env}"
[ -f "$INFRA_ENV" ] && . "$INFRA_ENV"

NFS_SERVER="${NFS_SERVER:-192.168.2.88}"
NFS_PATH="${NFS_PATH:-/mnt/arch}"
MOUNT_POINT="${MOUNT_POINT:-/mnt/nfs}"
NFS_OPTIONS="${NFS_OPTIONS:-ro,nfsvers=4,soft,nolock,rsize=8192,timeo=14,retrans=2}"
CHECK_INTERVAL="${NFS_WD_CHECK_INTERVAL:-30}"
PING_TIMEOUT="${NFS_WD_PING_TIMEOUT:-5}"
MOUNT_TIMEOUT="${NFS_WD_MOUNT_TIMEOUT:-10}"
MAX_RETRIES="${NFS_WD_MAX_RETRIES:-3}"
BACKOFF_TIME="${NFS_WD_BACKOFF_TIME:-300}"

# State variables
CONSECUTIVE_FAILURES=0
LAST_SUCCESS=0
MOUNT_STATE="unknown"
LOG_PREFIX="nfs-watchdog"

# Logging function
log() {
    local level="$1"
    shift
    logger -t "$LOG_PREFIX" -p "daemon.$level" "$@"
    echo "$(date '+%Y-%m-%d %H:%M:%S') [$level] $@" >&2
}

# Check if network is available
check_network() {
    # First check if we have any network interfaces up (except loopback)
    if ! ip route | grep -q "default"; then
        log "debug" "No default route available"
        return 1
    fi
    
    # Ping the NFS server
    if ping -c 1 -W "$PING_TIMEOUT" "$NFS_SERVER" >/dev/null 2>&1; then
        return 0
    else
        log "debug" "NFS server $NFS_SERVER not reachable"
        return 1
    fi
}

# Check if NFS server services are available
check_nfs_server() {
    # Try to contact NFS service (port 2049)
    if nc -z -w 3 "$NFS_SERVER" 2049 2>/dev/null; then
        return 0
    else
        log "debug" "NFS service not available on $NFS_SERVER:2049"
        return 1
    fi
}

# Check if mount point is properly mounted and accessible
check_mount_health() {
    # Check if mount point is in mount table
    if ! mount | grep -q "$MOUNT_POINT"; then
        log "debug" "Mount point not in mount table"
        return 1
    fi
    
    # Check if mount point is accessible (this will detect stale mounts)
    if ! run_with_timeout 5 ls "$MOUNT_POINT" >/dev/null 2>&1; then
        log "warn" "Mount point $MOUNT_POINT appears stale or inaccessible"
        return 1
    fi
    
    return 0
}

# Load required kernel modules
load_modules() {
    local modules_needed=0
    
    for module in nfs nfsv4 sunrpc; do
        if ! lsmod | grep -q "^$module "; then
            log "info" "Loading kernel module: $module"
            if ! modprobe "$module" 2>/dev/null; then
                log "error" "Failed to load kernel module: $module"
                return 1
            fi
            modules_needed=1
        fi
    done
    
    # Small delay if modules were just loaded
    [ $modules_needed -eq 1 ] && sleep 2
    return 0
}

# Unmount the NFS share (with various methods)
unmount_nfs() {
    if ! mount | grep -q "$MOUNT_POINT"; then
        return 0  # Already unmounted
    fi
    
    log "info" "Unmounting $MOUNT_POINT"
    
    # Try normal unmount first
    if umount "$MOUNT_POINT" 2>/dev/null; then
        log "info" "Successfully unmounted $MOUNT_POINT"
        return 0
    fi
    
    # Wait a moment and try again
    sleep 2
    if umount "$MOUNT_POINT" 2>/dev/null; then
        log "info" "Successfully unmounted $MOUNT_POINT (second attempt)"
        return 0
    fi
    
    # Try lazy unmount
    log "warn" "Attempting lazy unmount of $MOUNT_POINT"
    if umount -l "$MOUNT_POINT" 2>/dev/null; then
        sleep 1
        return 0
    fi
    
    # Try force unmount
    log "warn" "Attempting force unmount of $MOUNT_POINT"
    if umount -f "$MOUNT_POINT" 2>/dev/null; then
        sleep 1
        return 0
    fi
    
    log "error" "Failed to unmount $MOUNT_POINT"
    return 1
}

# Function to run command with timeout (fallback if timeout command not available)
run_with_timeout() {
    local timeout_duration="$1"
    shift
    
    if command -v timeout >/dev/null 2>&1; then
        # Use timeout command if available
        timeout "$timeout_duration" "$@"
    else
        # Fallback: run in background with kill after timeout
        local cmd_pid
        "$@" &
        cmd_pid=$!
        
        # Wait for command or timeout
        local count=0
        while [ $count -lt "$timeout_duration" ]; do
            if ! kill -0 "$cmd_pid" 2>/dev/null; then
                wait "$cmd_pid"
                return $?
            fi
            sleep 1
            count=$((count + 1))
        done
        
        # Kill the command if it's still running
        kill -TERM "$cmd_pid" 2>/dev/null
        sleep 1
        kill -KILL "$cmd_pid" 2>/dev/null
        wait "$cmd_pid" 2>/dev/null
        return 124  # timeout exit code
    fi
}

# Mount the NFS share
mount_nfs() {
    # Ensure mount point directory exists
    if ! mkdir -p "$MOUNT_POINT" 2>/dev/null; then
        log "error" "Cannot create mount point $MOUNT_POINT"
        return 1
    fi
    
    # Check if already mounted
    if mount | grep -q "$MOUNT_POINT"; then
        if check_mount_health; then
            log "debug" "NFS already mounted and healthy"
            return 0
        else
            log "warn" "Existing mount is unhealthy, remounting"
            unmount_nfs
        fi
    fi
    
    log "info" "Mounting NFSv4: $NFS_SERVER:$NFS_PATH -> $MOUNT_POINT"
    log "debug" "Using options: $NFS_OPTIONS"
    
    # Capture mount error output with timeout
    local mount_output
    mount_output=$(run_with_timeout "$MOUNT_TIMEOUT" mount -t nfs -o "$NFS_OPTIONS" "$NFS_SERVER:$NFS_PATH" "$MOUNT_POINT" 2>&1)
    local mount_result=$?
    
    if [ $mount_result -eq 0 ]; then
        # Verify mount is actually working
        if check_mount_health; then
            log "info" "Successfully mounted and verified NFSv4 share"
            CONSECUTIVE_FAILURES=0
            LAST_SUCCESS=$(date +%s)
            MOUNT_STATE="mounted"
            return 0
        else
            log "error" "NFSv4 mount succeeded but verification failed"
            unmount_nfs
            return 1
        fi
    elif [ $mount_result -eq 124 ]; then
        log "error" "NFSv4 mount timed out after ${MOUNT_TIMEOUT}s"
    else
        log "error" "NFSv4 mount failed: $mount_output"
    fi
    
    return 1
}

# Main monitoring function
monitor_mount() {
    log "info" "Starting NFS watchdog for $NFS_SERVER:$NFS_PATH"
    
    # Load required modules
    load_modules
    
    while true; do
        local current_time=$(date +%s)
        local should_attempt_mount=true
        
        # Check if we're in backoff period after consecutive failures
        if [ $CONSECUTIVE_FAILURES -ge $MAX_RETRIES ]; then
            local time_since_last_failure=$((current_time - LAST_SUCCESS))
            if [ $time_since_last_failure -lt $BACKOFF_TIME ]; then
                local remaining=$((BACKOFF_TIME - time_since_last_failure))
                log "info" "In backoff period, waiting ${remaining}s before retry"
                should_attempt_mount=false
            else
                log "info" "Backoff period expired, resuming mount attempts"
                CONSECUTIVE_FAILURES=0
            fi
        fi
        
        if [ "$should_attempt_mount" = true ]; then
            # Check network connectivity
            if ! check_network; then
                log "debug" "Network not available, waiting..."
                MOUNT_STATE="network_down"
            else
                # Check NFS server availability
                if ! check_nfs_server; then
                    log "debug" "NFS server not available, waiting..."
                    MOUNT_STATE="server_down"
                else
                    # Check mount health
                    if ! check_mount_health; then
                        log "info" "Mount not healthy, attempting to mount..."
                        if mount_nfs; then
                            MOUNT_STATE="mounted"
                        else
                            CONSECUTIVE_FAILURES=$((CONSECUTIVE_FAILURES + 1))
                            MOUNT_STATE="mount_failed"
                            log "warn" "Mount attempt failed (${CONSECUTIVE_FAILURES}/${MAX_RETRIES})"
                        fi
                    else
                        # Everything is healthy
                        if [ "$MOUNT_STATE" != "mounted" ]; then
                            log "info" "NFS mount is healthy and accessible"
                            MOUNT_STATE="mounted"
                            CONSECUTIVE_FAILURES=0
                        fi
                    fi
                fi
            fi
        fi
        
        # Wait before next check
        sleep "$CHECK_INTERVAL"
    done
}

# Signal handlers
handle_signal() {
    log "info" "Received termination signal, unmounting NFS..."
    unmount_nfs
    exit 0
}

# Set up signal handlers
trap handle_signal TERM INT

# Start monitoring
monitor_mount

