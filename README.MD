<p align="center">
  <img src="https://img.shields.io/badge/platform-Ubuntu%20|%20Debian-E95420?style=for-the-badge&logo=ubuntu&logoColor=white" alt="Platform">
  <img src="https://img.shields.io/badge/shell-Bash-4EAA25?style=for-the-badge&logo=gnu-bash&logoColor=white" alt="Shell">
  <img src="https://img.shields.io/badge/license-MIT-blue?style=for-the-badge" alt="License">
  <img src="https://img.shields.io/badge/controls-30+-red?style=for-the-badge" alt="Controls">
</p>

# bastion-harden

**Harden your Ubuntu server in 60 seconds. 30+ security controls. 4 compliance frameworks. 1 command.**

`bastion-harden` is a single-command security hardening toolkit for Ubuntu servers. It transforms a fresh installation into a compliance-ready, production-hardened system -- applying 30+ controls from CIS Benchmarks, NIST 800-53, PCI-DSS v4.0, and DISA STIG, then generating an automated audit report with a compliance score.

Built for sysadmins, DevSecOps engineers, and security teams who need a repeatable, auditable hardening baseline without the overhead of commercial tools.

---

## Why bastion-harden?

Most servers go into production with default configurations -- open SSH, no firewall, no audit trail, no password policy. Every manual hardening guide requires reading hundreds of pages of CIS/NIST documentation and editing dozens of config files by hand. One missed setting means a failed audit or a security gap.

`bastion-harden` solves this:

- **One command** replaces hours of manual configuration
- **Dry-run mode** lets you preview every change before it touches the system
- **Automatic backups** of every config file before modification
- **Compliance report** tells you exactly what passed, what failed, and your overall score
- **Idempotent** -- safe to run multiple times on the same server

---

## Quick start

```bash
git clone https://github.com/MBaranekTech/bastion-harden
cd bastion-harden
chmod +x harden.sh
sudo ./harden.sh --dry-run    # preview first
sudo ./harden.sh              # apply hardening
```

---

## Usage

```
sudo ./harden.sh [OPTIONS]

Options:
  --ssh-port PORT       Set SSH listen port (default: 22)
  --allow-ports PORTS   Comma-separated TCP ports to open (default: 80,443)
  --dry-run             Show what would change without modifying anything
  -h, --help            Show help
```

### Examples

```bash
# Preview all changes
sudo ./harden.sh --dry-run

# Default hardening (SSH on 22, open HTTP/HTTPS)
sudo ./harden.sh

# Custom SSH port + additional ports
sudo ./harden.sh --ssh-port 2222 --allow-ports "80,443,3306,8080"

# Minimal server (only SSH + HTTPS)
sudo ./harden.sh --allow-ports "443"
```

---

## What it hardens

The script executes 14 steps in order. Every config file is backed up with a timestamp before modification.

### Overview

| # | Component | Standards | What it does |
|---|-----------|-----------|-------------|
| 1 | **System Update** | PCI-DSS 6.3, NIST SI-2 | Patches all packages to latest versions |
| 2 | **SSH Lockdown** | CIS 5.2, NIST AC-17 | Disables root login, password auth, forwarding; limits retries |
| 3 | **UFW Firewall** | CIS 3.5, NIST SC-7, PCI-DSS 1.3 | Deny-all incoming, allow only specified ports |
| 4 | **fail2ban** | NIST SI-4, PCI-DSS 5.2 | Bans IPs after 3 failed SSH attempts for 2 hours |
| 5 | **Auto-Patching** | NIST SI-2, PCI-DSS 6.3 | Daily security updates, weekly cache cleanup |
| 6 | **Kernel Hardening** | CIS 3.3, STIG V-230502 | SYN flood, spoofing, redirect, martian protections |
| 7 | **Process Hardening** | CIS 1.5, NIST AC-6 | Core dumps disabled, cron restricted to root |
| 8 | **Password Policy** | CIS 5.4, NIST IA-5, PCI-DSS 8.2 | 14-char min, complexity, 90-day expiry, inactive lock |
| 9 | **File Permissions** | CIS 6.1, STIG V-230264 | Secures /etc/passwd, shadow, group; sticky bits |
| 10 | **Account Security** | CIS 5.5, NIST AC-2, STIG V-230353 | Locks system accounts, umask 027, 15-min timeout |
| 11 | **Audit Logging** | CIS 4.1, NIST AU-2, PCI-DSS 10.2 | auditd rules for 10 event categories |
| 12 | **Service Reduction** | CIS 2.2, NIST CM-7 | Disables avahi, cups, rpcbind, bluetooth, unused FS modules |
| 13 | **Login Banners** | CIS 1.7, NIST AC-8, STIG V-230225 | Legal warning on console and SSH |
| 14 | **Compliance Report** | All | Automated audit with PASS/FAIL/WARN and % score |

---

### Step-by-step details

<details>
<summary><strong>Step 2 -- SSH Lockdown</strong></summary>

| Setting | Value | Why |
|---------|-------|-----|
| `PermitRootLogin` | no | Forces unprivileged accounts with sudo |
| `PasswordAuthentication` | no | Requires SSH key pairs |
| `PermitEmptyPasswords` | no | Blocks blank password login |
| `MaxAuthTries` | 3 | Limits brute-force per connection |
| `X11Forwarding` | no | Closes X11 attack vector |
| `AllowAgentForwarding` | no | Prevents agent hijacking |
| `AllowTcpForwarding` | no | Blocks tunnel abuse |
| `ClientAliveInterval` | 300 | Disconnects idle sessions (~10 min) |
| `Banner` | /etc/issue.net | Legal warning before login |
| `Port` | configurable | Reduces automated scan noise |

</details>

<details>
<summary><strong>Step 6 -- Kernel and Network Hardening</strong></summary>

| Protection | What it prevents |
|------------|-----------------|
| Reverse-path filtering (`rp_filter`) | IP address spoofing |
| SYN cookies (`tcp_syncookies`) | SYN flood denial-of-service |
| Disable ICMP redirects | Man-in-the-middle routing attacks |
| Disable source routing | Attacker-controlled packet routing |
| Log martian packets | Detects impossible source addresses |
| Restrict `dmesg` | Blocks unprivileged kernel log access |
| Restrict `kptr` | Hides kernel memory addresses |

</details>

<details>
<summary><strong>Step 8 -- Password Policy</strong></summary>

| Rule | Value |
|------|-------|
| Minimum length | 14 characters |
| Character classes required | 3 of 4 (upper, lower, digit, special) |
| Max consecutive repeated chars | 3 |
| Username in password | rejected |
| Password max age | 90 days |
| Min days between changes | 7 |
| Expiry warning | 14 days before |
| Inactive account lock | 30 days |

</details>

<details>
<summary><strong>Step 11 -- Audit Logging</strong></summary>

| Monitored event | Examples |
|-----------------|----------|
| Time changes | `settimeofday`, `clock_settime`, `/etc/localtime` |
| Identity changes | `/etc/passwd`, `/etc/shadow`, `/etc/group` modifications |
| Network changes | Hostname changes, `/etc/hosts`, `/etc/issue` |
| MAC policy | AppArmor configuration changes |
| Login events | Failed logins, last login records |
| Session events | Session creation and termination |
| Permission changes | `chmod`, `chown` by non-root users |
| Privileged commands | `sudo`, `su` execution |
| Access failures | Unauthorized file access attempts (EACCES, EPERM) |
| Kernel modules | `insmod`, `rmmod`, `modprobe` |

Audit rules are made **immutable** (`-e 2`) -- a reboot is required to change them.

</details>

---

## Compliance frameworks

`bastion-harden` maps every hardening action to specific controls from four industry-recognized security standards.

### CIS Benchmarks (Center for Internet Security)

The most widely adopted server hardening standard. **25+ controls** implemented:

| Section | Area | What the script does |
|---------|------|----------------------|
| 1.1 | Filesystem | Disables unused filesystem kernel modules |
| 1.5 | Process hardening | Disables core dumps |
| 1.7 | Warning banners | Configures login banners |
| 2.2 | Services | Disables avahi, cups, rpcbind, bluetooth |
| 3.3 | Network parameters | Applies sysctl hardening |
| 3.5 | Firewall | Configures UFW |
| 4.1 | Audit logging | Configures auditd rules |
| 5.1 | Cron | Restricts cron to root |
| 5.2 | SSH | Hardens sshd_config |
| 5.4 | Password policy | Enforces complexity and aging |
| 5.5 | User accounts | Locks system accounts, sets umask and timeout |
| 6.1 | File permissions | Secures /etc/passwd, /etc/shadow, etc. |

### NIST 800-53 Rev. 5

Required for US federal systems (FedRAMP, FISMA). **14 control families** addressed:

| Control | Family | Implementation |
|---------|--------|----------------|
| AC-2 | Account Management | System accounts locked with nologin |
| AC-6 | Least Privilege | Cron restricted, file permissions enforced |
| AC-8 | System Use Notification | Login banners on console and SSH |
| AC-11 | Session Lock | 15-minute idle timeout |
| AC-17 | Remote Access | SSH hardened, key-only auth |
| AU-2 | Audit Events | auditd with comprehensive rules |
| AU-12 | Audit Generation | Time, identity, access, privilege logging |
| CM-7 | Least Functionality | Unnecessary services disabled |
| IA-2 | Identification | SSH key-based authentication |
| IA-5 | Authenticator Management | Password complexity via pwquality |
| SC-5 | DoS Protection | SYN cookies, sysctl hardening |
| SC-7 | Boundary Protection | UFW firewall |
| SI-2 | Flaw Remediation | Unattended security upgrades |
| SI-4 | System Monitoring | fail2ban intrusion prevention |

### PCI-DSS v4.0

Required for systems handling payment card data. **7 requirements** addressed:

| Requirement | Area | Implementation |
|-------------|------|----------------|
| 1.3 | Network security controls | UFW denies all inbound by default |
| 2.2 | Secure configuration | Full hardening baseline applied |
| 5.2 | Anti-malware / IPS | fail2ban monitors and blocks attacks |
| 6.3 | Security patches | Unattended upgrades for daily patching |
| 8.2.3 | Password policy | 14-char minimum, complexity, aging |
| 8.6 | Authentication | SSH key-only, no password auth |
| 10.2 | Audit logs | auditd tracks access, privilege, and changes |

### DISA STIG

Required for US Department of Defense systems. **6 controls** implemented:

| STIG ID | Control | Implementation |
|---------|---------|----------------|
| V-230225 | Login banner | Legal warning on /etc/issue.net |
| V-230264 | File permissions | /etc/passwd set to 644 |
| V-230265 | Sticky bit | Set on all world-writable directories |
| V-230353 | Session timeout | TMOUT=900 in /etc/profile.d |
| V-230478 | USB storage | Kernel module disabled via modprobe |
| V-230502 | SYN flood protection | tcp_syncookies enabled |

---

## Compliance audit report

After hardening, the script automatically audits the system and generates a compliance scorecard:

```
==============================================
  SECURITY STANDARDS COMPLIANCE AUDIT REPORT
  Generated: 2026-03-27 15:30:00
  Hostname:  web-server-01
==============================================

── CIS Benchmark Controls ────────────────────

  [PASS] CIS 1.1.1        Unused filesystem modules disabled
  [PASS] CIS 1.7.1        Login banner configured
  [PASS] CIS 4.1.1        Audit daemon running
  [PASS] CIS 5.2.10       SSH root login disabled
  [PASS] CIS 5.2.12       SSH password auth disabled
  [PASS] CIS 5.4.1        Password min length >= 14
  [PASS] CIS 5.4.1.1      Password max age 90 days
  [PASS] CIS 5.5.5        Default umask 027
  [PASS] CIS 6.1.3        /etc/shadow permissions 640

── NIST 800-53 Controls ──────────────────────

  [PASS] NIST AC-2        System accounts locked (nologin)
  [PASS] NIST AC-6        Cron restricted to root
  [PASS] NIST AC-8        System use notification banner
  [PASS] NIST AC-11       Idle session timeout (TMOUT)
  [PASS] NIST AU-2        Audit logging enabled
  [PASS] NIST SC-7        Firewall active (UFW)
  [PASS] NIST SI-2        Automatic security updates

── PCI-DSS v4.0 Requirements ─────────────────

  [PASS] PCI-DSS 1.3      Firewall restricts inbound traffic
  [PASS] PCI-DSS 5.2      Intrusion prevention active (fail2ban)
  [PASS] PCI-DSS 8.2.3    Password complexity enforced
  [PASS] PCI-DSS 8.6      SSH key-based auth only
  [PASS] PCI-DSS 10.2     Audit trail logging active

── DISA STIG Controls ────────────────────────

  [PASS] STIG V-230225    DoD login banner present
  [PASS] STIG V-230264    /etc/passwd permissions 644
  [PASS] STIG V-230353    CLI session timeout configured
  [PASS] STIG V-230478    USB storage module disabled
  [PASS] STIG V-230502    SYN flood protection enabled

──────────────────────────────────────────────
  TOTAL:  30 PASS  |  0 FAIL  |  1 WARN
  SCORE:  97% compliance
──────────────────────────────────────────────
```

Report saved to `/var/log/harden-audit-<timestamp>.txt`.

---

## Safety features

| Feature | Description |
|---------|-------------|
| **Dry-run mode** | `--dry-run` prints every action without touching the system |
| **Auto backups** | Every config file is copied to `<file>.bak.<timestamp>` before changes |
| **Execution log** | Full log with timestamps at `/var/log/harden-<timestamp>.log` |
| **Audit report** | PASS/FAIL/WARN scorecard at `/var/log/harden-audit-<timestamp>.txt` |
| **Distro check** | Warns and asks for confirmation on non-Ubuntu/Debian systems |

---

## Before you run -- read this

1. **SSH keys are required.** The script disables password authentication. Make sure your key is in `~/.ssh/authorized_keys` or you **will be locked out**.

2. **Test port changes.** If using `--ssh-port`, open a second terminal and confirm you can connect on the new port before closing your session.

3. **Services get disabled.** avahi-daemon, cups, rpcbind, and bluetooth are stopped and masked. Re-enable if needed:
   ```bash
   sudo systemctl unmask <service> && sudo systemctl enable --now <service>
   ```

4. **Audit rules are immutable.** Requires a reboot to modify after hardening (per CIS 4.1.18).

5. **15-minute idle timeout.** Shell sessions auto-logout. Adjust in `/etc/profile.d/timeout.sh`.

6. **Firewall is strict.** Only SSH and `--allow-ports` are open. Add more with `sudo ufw allow <port>/tcp`.

---

## Files modified

| File | What changes |
|------|-------------|
| `/etc/ssh/sshd_config` | SSH daemon hardening |
| `/etc/fail2ban/jail.local` | fail2ban SSH jail |
| `/etc/apt/apt.conf.d/20auto-upgrades` | Auto-update schedule |
| `/etc/apt/apt.conf.d/50unattended-upgrades` | Security update sources |
| `/etc/sysctl.d/99-hardening.conf` | Kernel/network parameters |
| `/etc/security/limits.conf` | Core dump restriction |
| `/etc/security/pwquality.conf` | Password complexity rules |
| `/etc/login.defs` | Password aging policy |
| `/etc/audit/rules.d/hardening.rules` | Audit monitoring rules |
| `/etc/modprobe.d/hardening.conf` | Disabled kernel modules |
| `/etc/profile.d/timeout.sh` | Shell idle timeout |
| `/etc/profile` | Default umask |
| `/etc/bash.bashrc` | Default umask |
| `/etc/issue` | Local login banner |
| `/etc/issue.net` | Remote login banner |
| `/etc/securetty` | Root console restriction |
| `/etc/cron.allow` | Cron access control |

---

## Tested on

| Environment | Image | Result |
|-------------|-------|--------|
| QEMU/KVM VM | Ubuntu 24.04 (noble) cloud image | **33/33 PASS -- 100% compliance** |

Use the included `test-vm.sh` to spin up a disposable VM and test the script yourself. Requires `qemu-system-x86_64` and `cloud-image-utils`.

---

## Requirements

| Requirement | Details |
|-------------|---------|
| **OS** | Ubuntu 20.04+, 22.04+, 24.04+, or Debian 11+ |
| **Access** | Root or sudo |
| **SSH keys** | Must be configured before running |
| **Network** | Internet access (to install packages) |

---

## License

MIT
