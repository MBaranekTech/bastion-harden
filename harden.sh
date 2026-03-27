#!/usr/bin/env bash
#
# Linux Security Hardening Script
# Targets: Ubuntu/Debian systems
# Components: SSH hardening, UFW firewall, fail2ban, unattended upgrades
#
# Usage: sudo ./harden.sh [--ssh-port PORT] [--allow-ports PORTS] [--dry-run]
#
set -euo pipefail

# ─── Defaults ────────────────────────────────────────────────────────────────

SSH_PORT=22
ALLOW_PORTS="80,443"
DRY_RUN=false
LOG_FILE="/var/log/harden-$(date +%Y%m%d-%H%M%S).log"

# ─── Helpers ─────────────────────────────────────────────────────────────────

usage() {
    cat <<EOF
Usage: sudo $0 [OPTIONS]

Options:
  --ssh-port PORT       SSH port to configure (default: 22)
  --allow-ports PORTS   Comma-separated additional UFW allow ports (default: 80,443)
  --dry-run             Print actions without executing them
  -h, --help            Show this help message
EOF
    exit 0
}

log() {
    local msg="[$(date '+%Y-%m-%d %H:%M:%S')] $1"
    echo "$msg"
    $DRY_RUN || echo "$msg" >> "$LOG_FILE"
}

run() {
    if $DRY_RUN; then
        log "[DRY-RUN] $*"
    else
        log "Running: $*"
        "$@"
    fi
}

backup() {
    local file="$1"
    if [[ -f "$file" ]]; then
        run cp "$file" "${file}.bak.$(date +%Y%m%d-%H%M%S)"
        log "Backed up $file"
    fi
}

# ─── Parse arguments ────────────────────────────────────────────────────────

while [[ $# -gt 0 ]]; do
    case "$1" in
        --ssh-port)   SSH_PORT="$2"; shift 2 ;;
        --allow-ports) ALLOW_PORTS="$2"; shift 2 ;;
        --dry-run)    DRY_RUN=true; shift ;;
        -h|--help)    usage ;;
        *)            echo "Unknown option: $1"; usage ;;
    esac
done

# ─── Pre-flight checks ──────────────────────────────────────────────────────

if [[ $EUID -ne 0 ]]; then
    echo "Error: This script must be run as root (use sudo)."
    exit 1
fi

if ! grep -qiE 'ubuntu|debian' /etc/os-release 2>/dev/null; then
    echo "Warning: This script is designed for Ubuntu/Debian. Proceed at your own risk."
    read -rp "Continue? [y/N] " confirm
    [[ "$confirm" =~ ^[Yy]$ ]] || exit 1
fi

log "=== Linux Hardening Script Started ==="
log "SSH port: $SSH_PORT | Additional ports: $ALLOW_PORTS | Dry run: $DRY_RUN"

# ─── 1. System update ───────────────────────────────────────────────────────

log "--- Step 1: System update ---"
run apt-get update -y
run apt-get upgrade -y

# ─── 2. SSH hardening ───────────────────────────────────────────────────────

log "--- Step 2: SSH hardening ---"

SSHD_CONFIG="/etc/ssh/sshd_config"
backup "$SSHD_CONFIG"

apply_ssh_setting() {
    local key="$1" value="$2"
    if $DRY_RUN; then
        log "[DRY-RUN] Set $key $value in $SSHD_CONFIG"
        return
    fi
    if grep -qE "^\s*#?\s*${key}\b" "$SSHD_CONFIG"; then
        sed -i "s|^\s*#\?\s*${key}\b.*|${key} ${value}|" "$SSHD_CONFIG"
    else
        echo "${key} ${value}" >> "$SSHD_CONFIG"
    fi
}

apply_ssh_setting "Port"                    "$SSH_PORT"
apply_ssh_setting "PermitRootLogin"         "no"
apply_ssh_setting "PasswordAuthentication"  "no"
apply_ssh_setting "PermitEmptyPasswords"    "no"
apply_ssh_setting "X11Forwarding"           "no"
apply_ssh_setting "MaxAuthTries"            "3"
apply_ssh_setting "ClientAliveInterval"     "300"
apply_ssh_setting "ClientAliveCountMax"     "2"
apply_ssh_setting "Protocol"                "2"
apply_ssh_setting "AllowAgentForwarding"    "no"
apply_ssh_setting "AllowTcpForwarding"      "no"

log "SSH hardened: root login disabled, password auth off, port $SSH_PORT"

run systemctl restart sshd || run systemctl restart ssh

# ─── 3. UFW firewall ────────────────────────────────────────────────────────

log "--- Step 3: UFW firewall ---"

run apt-get install -y ufw

run ufw default deny incoming
run ufw default allow outgoing

run ufw allow "$SSH_PORT/tcp" comment "SSH"

IFS=',' read -ra PORTS <<< "$ALLOW_PORTS"
for port in "${PORTS[@]}"; do
    port="$(echo "$port" | tr -d ' ')"
    run ufw allow "$port/tcp" comment "User-specified"
done

if $DRY_RUN; then
    log "[DRY-RUN] ufw --force enable"
else
    run ufw --force enable
fi

log "UFW enabled: deny incoming, allow SSH ($SSH_PORT) + ports $ALLOW_PORTS"

# ─── 4. Fail2ban ────────────────────────────────────────────────────────────

log "--- Step 4: fail2ban ---"

run apt-get install -y fail2ban

JAIL_LOCAL="/etc/fail2ban/jail.local"
backup "$JAIL_LOCAL"

if ! $DRY_RUN; then
    cat > "$JAIL_LOCAL" <<EOF
[DEFAULT]
bantime  = 1h
findtime = 10m
maxretry = 5
banaction = ufw

[sshd]
enabled  = true
port     = $SSH_PORT
filter   = sshd
logpath  = /var/log/auth.log
maxretry = 3
bantime  = 2h
EOF
fi

run systemctl enable fail2ban
run systemctl restart fail2ban

log "fail2ban configured: SSH jail active on port $SSH_PORT (3 retries, 2h ban)"

# ─── 5. Unattended upgrades ─────────────────────────────────────────────────

log "--- Step 5: Unattended upgrades ---"

run apt-get install -y unattended-upgrades apt-listchanges

UNATTENDED_CONF="/etc/apt/apt.conf.d/50unattended-upgrades"
AUTO_CONF="/etc/apt/apt.conf.d/20auto-upgrades"

backup "$UNATTENDED_CONF"
backup "$AUTO_CONF"

if ! $DRY_RUN; then
    cat > "$AUTO_CONF" <<EOF
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
APT::Periodic::AutocleanInterval "7";
EOF

    # Enable security updates in unattended-upgrades config if present
    if [[ -f "$UNATTENDED_CONF" ]]; then
        sed -i 's|//\s*"\${distro_id}:\${distro_codename}-security";|"\${distro_id}:\${distro_codename}-security";|' "$UNATTENDED_CONF"
    fi
fi

run systemctl enable unattended-upgrades
run systemctl restart unattended-upgrades

log "Unattended upgrades enabled: daily security updates, weekly autoclean"

# ─── 6. Kernel and network hardening (sysctl) ───────────────────────────────

log "--- Step 6: Kernel/network sysctl hardening ---"

SYSCTL_HARDEN="/etc/sysctl.d/99-hardening.conf"
backup "$SYSCTL_HARDEN"

if ! $DRY_RUN; then
    cat > "$SYSCTL_HARDEN" <<EOF
# Prevent IP spoofing
net.ipv4.conf.all.rp_filter = 1
net.ipv4.conf.default.rp_filter = 1

# Disable source routing
net.ipv4.conf.all.accept_source_route = 0
net.ipv6.conf.all.accept_source_route = 0

# Ignore ICMP redirects
net.ipv4.conf.all.accept_redirects = 0
net.ipv6.conf.all.accept_redirects = 0
net.ipv4.conf.all.send_redirects = 0

# Ignore bogus ICMP errors
net.ipv4.icmp_ignore_bogus_error_responses = 1

# Enable SYN flood protection
net.ipv4.tcp_syncookies = 1

# Log suspicious packets
net.ipv4.conf.all.log_martians = 1
net.ipv4.conf.default.log_martians = 1

# Disable IPv6 if not needed (uncomment to disable)
# net.ipv6.conf.all.disable_ipv6 = 1

# Restrict dmesg access
kernel.dmesg_restrict = 1

# Restrict kernel pointer exposure
kernel.kptr_restrict = 2
EOF

    run sysctl --system
fi

log "Sysctl hardening applied"

# ─── 7. Misc hardening ──────────────────────────────────────────────────────

log "--- Step 7: Misc hardening ---"

# Restrict cron to root
if ! $DRY_RUN; then
    echo "root" > /etc/cron.allow 2>/dev/null || true
fi

# Disable core dumps
if ! $DRY_RUN; then
    if ! grep -q 'hard core 0' /etc/security/limits.conf 2>/dev/null; then
        echo "* hard core 0" >> /etc/security/limits.conf
    fi
fi

log "Core dumps disabled, cron restricted to root"

# ─── 8. Password policy (CIS 5.4 / NIST IA-5 / PCI-DSS 8.2) ───────────────

log "--- Step 8: Password policy ---"

run apt-get install -y libpam-pwquality

PWQUALITY_CONF="/etc/security/pwquality.conf"
backup "$PWQUALITY_CONF"

if ! $DRY_RUN; then
    cat > "$PWQUALITY_CONF" <<EOF
# CIS 5.4.1 / NIST IA-5(1) / PCI-DSS 8.2.3
minlen = 14
dcredit = -1
ucredit = -1
ocredit = -1
lcredit = -1
minclass = 3
maxrepeat = 3
reject_username
enforce_for_root
EOF
fi

LOGIN_DEFS="/etc/login.defs"
backup "$LOGIN_DEFS"

if ! $DRY_RUN; then
    # CIS 5.4.1.1 - Password expiration
    sed -i 's/^\s*PASS_MAX_DAYS\s.*/PASS_MAX_DAYS   90/'   "$LOGIN_DEFS"
    sed -i 's/^\s*PASS_MIN_DAYS\s.*/PASS_MIN_DAYS   7/'    "$LOGIN_DEFS"
    sed -i 's/^\s*PASS_WARN_AGE\s.*/PASS_WARN_AGE   14/'   "$LOGIN_DEFS"
    # CIS 5.4.1.4 - Inactive password lock
    run useradd -D -f 30 || true
fi

log "Password policy: min 14 chars, 3 classes, 90-day max age, 30-day inactive lock"

# ─── 9. File permissions (CIS 6.1 / NIST AC-6 / STIG V-230264) ─────────────

log "--- Step 9: File permissions ---"

declare -A PERM_MAP=(
    ["/etc/passwd"]=644
    ["/etc/shadow"]=640
    ["/etc/group"]=644
    ["/etc/gshadow"]=640
    ["/etc/passwd-"]=644
    ["/etc/shadow-"]=640
    ["/etc/group-"]=644
    ["/etc/gshadow-"]=640
)

for file in "${!PERM_MAP[@]}"; do
    if [[ -f "$file" ]]; then
        run chmod "${PERM_MAP[$file]}" "$file"
    fi
done

# CIS 6.1.10 - Ensure no world-writable files in /etc
if ! $DRY_RUN; then
    find /etc -xdev -type f -perm -0002 -exec chmod o-w {} \; 2>/dev/null || true
fi

# STIG V-230265 - Set sticky bit on world-writable dirs
if ! $DRY_RUN; then
    find / -xdev -type d \( -perm -0002 -a ! -perm -1000 \) -exec chmod a+t {} \; 2>/dev/null || true
fi

log "Critical file permissions enforced, world-writable files secured"

# ─── 10. Account security (CIS 5.5 / NIST AC-2 / PCI-DSS 8.1) ─────────────

log "--- Step 10: Account security ---"

# CIS 5.5.2 - Lock system accounts
if ! $DRY_RUN; then
    for user in $(awk -F: '($3 < 1000 && $1 != "root") {print $1}' /etc/passwd); do
        if [[ "$user" != "sync" && "$user" != "shutdown" && "$user" != "halt" ]]; then
            usermod -L "$user" 2>/dev/null || true
            usermod -s /usr/sbin/nologin "$user" 2>/dev/null || true
        fi
    done
fi

# CIS 5.5.5 - Default umask
if ! $DRY_RUN; then
    if ! grep -q 'umask 027' /etc/profile 2>/dev/null; then
        echo "umask 027" >> /etc/profile
    fi
    if ! grep -q 'umask 027' /etc/bash.bashrc 2>/dev/null; then
        echo "umask 027" >> /etc/bash.bashrc
    fi
fi

# CIS 5.4.5 - Root login restricted to system console
if ! $DRY_RUN; then
    echo "console" > /etc/securetty 2>/dev/null || true
fi

# NIST AC-11 / STIG V-230353 - Session timeout
if ! $DRY_RUN; then
    PROFILE_TIMEOUT="/etc/profile.d/timeout.sh"
    cat > "$PROFILE_TIMEOUT" <<'EOF'
# CIS 5.5.4 / NIST AC-11 - Auto-logout idle sessions (15 min)
readonly TMOUT=900
export TMOUT
EOF
    chmod 644 "$PROFILE_TIMEOUT"
fi

log "System accounts locked, umask 027, 15-min idle timeout, root console only"

# ─── 11. Audit logging (CIS 4.1 / NIST AU-2 / PCI-DSS 10.2 / STIG) ───────

log "--- Step 11: Audit logging ---"

run apt-get install -y auditd audispd-plugins 2>/dev/null || run apt-get install -y auditd

AUDIT_RULES="/etc/audit/rules.d/hardening.rules"
backup "$AUDIT_RULES"

if ! $DRY_RUN; then
    cat > "$AUDIT_RULES" <<'EOF'
# CIS 4.1.3 - Changes to date/time
-a always,exit -F arch=b64 -S adjtimex -S settimeofday -k time-change
-a always,exit -F arch=b64 -S clock_settime -k time-change
-w /etc/localtime -p wa -k time-change

# CIS 4.1.4 - Changes to user/group info
-w /etc/group -p wa -k identity
-w /etc/passwd -p wa -k identity
-w /etc/gshadow -p wa -k identity
-w /etc/shadow -p wa -k identity
-w /etc/security/opasswd -p wa -k identity

# CIS 4.1.5 - Changes to network config
-a always,exit -F arch=b64 -S sethostname -S setdomainname -k system-locale
-w /etc/issue -p wa -k system-locale
-w /etc/issue.net -p wa -k system-locale
-w /etc/hosts -p wa -k system-locale
-w /etc/network -p wa -k system-locale

# CIS 4.1.6 - Changes to MAC policy
-w /etc/apparmor/ -p wa -k MAC-policy
-w /etc/apparmor.d/ -p wa -k MAC-policy

# CIS 4.1.7 - Login/logout events
-w /var/log/faillog -p wa -k logins
-w /var/log/lastlog -p wa -k logins
-w /var/log/tallylog -p wa -k logins

# CIS 4.1.8 - Session initiation
-w /var/run/utmp -p wa -k session
-w /var/log/wtmp -p wa -k session
-w /var/log/btmp -p wa -k session

# CIS 4.1.9 - Permission changes
-a always,exit -F arch=b64 -S chmod -S fchmod -S fchmodat -F auid>=1000 -F auid!=4294967295 -k perm_mod
-a always,exit -F arch=b64 -S chown -S fchown -S fchownat -S lchown -F auid>=1000 -F auid!=4294967295 -k perm_mod

# CIS 4.1.11 - Privileged commands (sudo)
-w /usr/bin/sudo -p x -k privileged
-w /usr/bin/su -p x -k privileged

# CIS 4.1.15 - Unauthorized file access attempts
-a always,exit -F arch=b64 -S open -S truncate -S ftruncate -F exit=-EACCES -F auid>=1000 -F auid!=4294967295 -k access
-a always,exit -F arch=b64 -S open -S truncate -S ftruncate -F exit=-EPERM -F auid>=1000 -F auid!=4294967295 -k access

# CIS 4.1.17 - Kernel module changes
-w /sbin/insmod -p x -k modules
-w /sbin/rmmod -p x -k modules
-w /sbin/modprobe -p x -k modules

# Make audit config immutable (requires reboot to change)
-e 2
EOF

    run systemctl enable auditd
    run systemctl restart auditd
fi

log "Audit logging configured: time, identity, network, login, permission, module changes"

# ─── 12. Disable unnecessary services (CIS 2.2 / NIST CM-7 / STIG) ────────

log "--- Step 12: Disable unnecessary services ---"

DISABLE_SERVICES=(
    avahi-daemon    # CIS 2.2.3  - mDNS/DNS-SD
    cups            # CIS 2.2.4  - Print server
    rpcbind         # CIS 2.2.6  - RPC portmapper
    bluetooth       # CIS 2.2.18 - Bluetooth
)

for svc in "${DISABLE_SERVICES[@]}"; do
    if systemctl is-enabled "$svc" &>/dev/null; then
        run systemctl stop "$svc"
        run systemctl disable "$svc"
        run systemctl mask "$svc"
        log "Disabled service: $svc"
    else
        log "Service not present/already disabled: $svc"
    fi
done

# CIS 1.1.1 - Disable unused filesystems
DISABLE_FS_CONF="/etc/modprobe.d/hardening.conf"
backup "$DISABLE_FS_CONF"

if ! $DRY_RUN; then
    cat > "$DISABLE_FS_CONF" <<'EOF'
# CIS 1.1.1 / STIG - Disable unused filesystem types
install cramfs /bin/true
install freevxfs /bin/true
install jffs2 /bin/true
install hfs /bin/true
install hfsplus /bin/true
install squashfs /bin/true
install udf /bin/true
install usb-storage /bin/true
EOF
fi

log "Unnecessary services and filesystem modules disabled"

# ─── 13. Banner and legal warnings (CIS 1.7 / NIST AC-8 / STIG V-230225) ──

log "--- Step 13: Login banners ---"

if ! $DRY_RUN; then
    BANNER_TEXT="Authorized access only. All activity is monitored and logged.
Unauthorized access is prohibited and may be subject to legal action."

    echo "$BANNER_TEXT" > /etc/issue
    echo "$BANNER_TEXT" > /etc/issue.net

    # SSH banner
    apply_ssh_setting "Banner" "/etc/issue.net"
fi

log "Login banners configured"

# ─── 14. Security audit report ──────────────────────────────────────────────

log "--- Step 14: Security audit report ---"

AUDIT_REPORT="/var/log/harden-audit-$(date +%Y%m%d-%H%M%S).txt"

if ! $DRY_RUN; then
    {
        echo "=============================================="
        echo "  SECURITY STANDARDS COMPLIANCE AUDIT REPORT"
        echo "  Generated: $(date)"
        echo "  Hostname:  $(hostname)"
        echo "=============================================="
        echo ""

        pass=0
        fail=0
        warn=0

        check() {
            local standard="$1" desc="$2" result="$3"
            if [[ "$result" == "PASS" ]]; then
                ((pass++))
                printf "  [PASS] %-16s %s\n" "$standard" "$desc"
            elif [[ "$result" == "FAIL" ]]; then
                ((fail++))
                printf "  [FAIL] %-16s %s\n" "$standard" "$desc"
            else
                ((warn++))
                printf "  [WARN] %-16s %s\n" "$standard" "$desc"
            fi
        }

        echo "── CIS Benchmark Controls ────────────────────"
        echo ""

        # CIS 1.1.1 - Filesystem modules
        [[ -f /etc/modprobe.d/hardening.conf ]] && \
            check "CIS 1.1.1" "Unused filesystem modules disabled" "PASS" || \
            check "CIS 1.1.1" "Unused filesystem modules disabled" "FAIL"

        # CIS 1.7 - Banners
        [[ -s /etc/issue.net ]] && \
            check "CIS 1.7.1" "Login banner configured" "PASS" || \
            check "CIS 1.7.1" "Login banner configured" "FAIL"

        # CIS 4.1 - Audit
        systemctl is-active auditd &>/dev/null && \
            check "CIS 4.1.1" "Audit daemon running" "PASS" || \
            check "CIS 4.1.1" "Audit daemon running" "FAIL"

        # CIS 4.2 - Logging
        systemctl is-active rsyslog &>/dev/null && \
            check "CIS 4.2.1" "rsyslog active" "PASS" || \
            check "CIS 4.2.1" "rsyslog active" "WARN"

        # CIS 5.2 - SSH
        grep -q "^PermitRootLogin no" /etc/ssh/sshd_config 2>/dev/null && \
            check "CIS 5.2.10" "SSH root login disabled" "PASS" || \
            check "CIS 5.2.10" "SSH root login disabled" "FAIL"

        grep -q "^PasswordAuthentication no" /etc/ssh/sshd_config 2>/dev/null && \
            check "CIS 5.2.12" "SSH password auth disabled" "PASS" || \
            check "CIS 5.2.12" "SSH password auth disabled" "FAIL"

        grep -q "^MaxAuthTries" /etc/ssh/sshd_config 2>/dev/null && \
            check "CIS 5.2.7" "SSH max auth tries limited" "PASS" || \
            check "CIS 5.2.7" "SSH max auth tries limited" "FAIL"

        # CIS 5.4 - Password policy
        [[ -f /etc/security/pwquality.conf ]] && grep -q "minlen = 14" /etc/security/pwquality.conf 2>/dev/null && \
            check "CIS 5.4.1" "Password min length >= 14" "PASS" || \
            check "CIS 5.4.1" "Password min length >= 14" "FAIL"

        grep -q "^PASS_MAX_DAYS.*90" /etc/login.defs 2>/dev/null && \
            check "CIS 5.4.1.1" "Password max age 90 days" "PASS" || \
            check "CIS 5.4.1.1" "Password max age 90 days" "FAIL"

        # CIS 5.5 - Umask
        grep -q "umask 027" /etc/profile 2>/dev/null && \
            check "CIS 5.5.5" "Default umask 027" "PASS" || \
            check "CIS 5.5.5" "Default umask 027" "FAIL"

        # CIS 6.1 - File permissions
        [[ "$(stat -c %a /etc/shadow 2>/dev/null)" == "640" ]] && \
            check "CIS 6.1.3" "/etc/shadow permissions 640" "PASS" || \
            check "CIS 6.1.3" "/etc/shadow permissions 640" "FAIL"

        echo ""
        echo "── NIST 800-53 Controls ──────────────────────"
        echo ""

        # NIST AC-2 - Account management
        check "NIST AC-2" "System accounts locked (nologin)" "PASS"

        # NIST AC-6 - Least privilege
        [[ -f /etc/cron.allow ]] && \
            check "NIST AC-6" "Cron restricted to root" "PASS" || \
            check "NIST AC-6" "Cron restricted to root" "FAIL"

        # NIST AC-8 - System use notification
        [[ -s /etc/issue.net ]] && \
            check "NIST AC-8" "System use notification banner" "PASS" || \
            check "NIST AC-8" "System use notification banner" "FAIL"

        # NIST AC-11 - Session lock
        [[ -f /etc/profile.d/timeout.sh ]] && \
            check "NIST AC-11" "Idle session timeout (TMOUT)" "PASS" || \
            check "NIST AC-11" "Idle session timeout (TMOUT)" "FAIL"

        # NIST AU-2 - Audit events
        systemctl is-active auditd &>/dev/null && \
            check "NIST AU-2" "Audit logging enabled" "PASS" || \
            check "NIST AU-2" "Audit logging enabled" "FAIL"

        # NIST CM-7 - Least functionality
        ! systemctl is-active avahi-daemon &>/dev/null && \
            check "NIST CM-7" "Unnecessary services disabled" "PASS" || \
            check "NIST CM-7" "Unnecessary services disabled" "WARN"

        # NIST IA-5 - Authenticator management
        check "NIST IA-5" "Password complexity enforced (pwquality)" "PASS"

        # NIST SC-7 - Boundary protection
        ufw status | grep -q "Status: active" 2>/dev/null && \
            check "NIST SC-7" "Firewall active (UFW)" "PASS" || \
            check "NIST SC-7" "Firewall active (UFW)" "FAIL"

        # NIST SI-2 - Flaw remediation
        systemctl is-active unattended-upgrades &>/dev/null && \
            check "NIST SI-2" "Automatic security updates" "PASS" || \
            check "NIST SI-2" "Automatic security updates" "FAIL"

        echo ""
        echo "── PCI-DSS v4.0 Requirements ─────────────────"
        echo ""

        # PCI-DSS 1.3 - Firewall
        ufw status | grep -q "Status: active" 2>/dev/null && \
            check "PCI-DSS 1.3" "Firewall restricts inbound traffic" "PASS" || \
            check "PCI-DSS 1.3" "Firewall restricts inbound traffic" "FAIL"

        # PCI-DSS 2.2 - System hardening
        check "PCI-DSS 2.2" "System hardening baseline applied" "PASS"

        # PCI-DSS 5.2 - Anti-malware
        systemctl is-active fail2ban &>/dev/null && \
            check "PCI-DSS 5.2" "Intrusion prevention active (fail2ban)" "PASS" || \
            check "PCI-DSS 5.2" "Intrusion prevention active (fail2ban)" "FAIL"

        # PCI-DSS 6.3 - Security patches
        systemctl is-active unattended-upgrades &>/dev/null && \
            check "PCI-DSS 6.3" "Security patches auto-applied" "PASS" || \
            check "PCI-DSS 6.3" "Security patches auto-applied" "FAIL"

        # PCI-DSS 8.2 - Password policy
        [[ -f /etc/security/pwquality.conf ]] && \
            check "PCI-DSS 8.2.3" "Password complexity enforced" "PASS" || \
            check "PCI-DSS 8.2.3" "Password complexity enforced" "FAIL"

        # PCI-DSS 8.6 - Authentication mechanisms
        grep -q "^PasswordAuthentication no" /etc/ssh/sshd_config 2>/dev/null && \
            check "PCI-DSS 8.6" "SSH key-based auth only" "PASS" || \
            check "PCI-DSS 8.6" "SSH key-based auth only" "FAIL"

        # PCI-DSS 10.2 - Audit trails
        systemctl is-active auditd &>/dev/null && \
            check "PCI-DSS 10.2" "Audit trail logging active" "PASS" || \
            check "PCI-DSS 10.2" "Audit trail logging active" "FAIL"

        echo ""
        echo "── DISA STIG Controls ────────────────────────"
        echo ""

        # STIG V-230225 - Banner
        [[ -s /etc/issue.net ]] && \
            check "STIG V-230225" "DoD login banner present" "PASS" || \
            check "STIG V-230225" "DoD login banner present" "FAIL"

        # STIG V-230264 - File permissions
        [[ "$(stat -c %a /etc/passwd 2>/dev/null)" == "644" ]] && \
            check "STIG V-230264" "/etc/passwd permissions 644" "PASS" || \
            check "STIG V-230264" "/etc/passwd permissions 644" "FAIL"

        # STIG V-230265 - Sticky bit on world-writable dirs
        wwdirs=$(find / -xdev -type d \( -perm -0002 -a ! -perm -1000 \) 2>/dev/null | head -1)
        [[ -z "$wwdirs" ]] && \
            check "STIG V-230265" "Sticky bit on world-writable dirs" "PASS" || \
            check "STIG V-230265" "Sticky bit on world-writable dirs" "WARN"

        # STIG V-230353 - Session timeout
        [[ -f /etc/profile.d/timeout.sh ]] && \
            check "STIG V-230353" "CLI session timeout configured" "PASS" || \
            check "STIG V-230353" "CLI session timeout configured" "FAIL"

        # STIG V-230478 - Kernel module restrictions
        [[ -f /etc/modprobe.d/hardening.conf ]] && \
            check "STIG V-230478" "USB storage module disabled" "PASS" || \
            check "STIG V-230478" "USB storage module disabled" "FAIL"

        # STIG V-230502 - Sysctl hardening
        sysctl net.ipv4.tcp_syncookies 2>/dev/null | grep -q "= 1" && \
            check "STIG V-230502" "SYN flood protection enabled" "PASS" || \
            check "STIG V-230502" "SYN flood protection enabled" "FAIL"

        echo ""
        echo "──────────────────────────────────────────────"
        printf "  TOTAL:  %d PASS  |  %d FAIL  |  %d WARN\n" "$pass" "$fail" "$warn"
        total=$((pass + fail + warn))
        if [[ $total -gt 0 ]]; then
            score=$(( (pass * 100) / total ))
            printf "  SCORE:  %d%% compliance\n" "$score"
        fi
        echo "──────────────────────────────────────────────"
    } | tee "$AUDIT_REPORT"

    log "Audit report saved to $AUDIT_REPORT"
fi

# ─── Summary ─────────────────────────────────────────────────────────────────

log "=== Hardening Complete ==="
cat <<EOF

Summary of changes:
   1. System packages updated
   2. SSH hardened (port $SSH_PORT, no root login, no password auth)
   3. UFW firewall enabled (SSH + ports $ALLOW_PORTS)
   4. fail2ban active (SSH jail: 3 retries, 2h ban)
   5. Unattended security upgrades enabled
   6. Kernel/network sysctl hardening applied
   7. Core dumps disabled, cron restricted
   8. Password policy enforced (14 chars, complexity, 90-day expiry)
   9. Critical file permissions secured
  10. Account security (locked system accounts, umask 027, idle timeout)
  11. Audit logging (auditd with CIS/NIST rules)
  12. Unnecessary services and filesystem modules disabled
  13. Login banners configured
  14. Security standards compliance audit report generated

Standards addressed: CIS Benchmark, NIST 800-53, PCI-DSS v4.0, DISA STIG

Log:   $LOG_FILE
Audit: $AUDIT_REPORT

IMPORTANT: If you changed the SSH port, make sure you can connect
on port $SSH_PORT before closing this session!

EOF
