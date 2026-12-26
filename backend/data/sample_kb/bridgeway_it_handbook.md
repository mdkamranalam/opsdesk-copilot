# Bridgeway Tech IT Handbook

## VPN Setup from Home
All remote employees must connect through **Bridgeway GlobalProtect VPN** before accessing internal dashboards, Git repositories, or staging environments.

### macOS
1. Open **GlobalProtect** from the menu bar (or Applications folder).
2. Enter portal address: `vpn.bridgeway.internal`.
3. Click **Connect** and sign in with your Bridgeway SSO email and password.
4. Approve the MFA push notification in **Microsoft Authenticator**.

### Windows
1. Open **GlobalProtect** from the system tray.
2. Enter portal address: `vpn.bridgeway.internal`.
3. Click **Connect**, authenticate with Bridgeway SSO, and complete MFA.

### Split-Tunneling Rules
Bridgeway VPN uses **split-tunneling**: internal `*.bridgeway.internal` traffic and private cloud subnets route through the VPN, while public traffic (such as video calls) routes directly over your home internet. Do not disable split-tunneling or use personal VPNs while connected.

### Common VPN Error Codes
- **VPN-403 (Device Compliance Check Failed):** Your laptop is missing an OS security update, disk encryption (FileVault/BitLocker), or endpoint protection agent. Open **Company Portal / Jamf Self Service**, install pending updates, restart, and retry connecting.
- **VPN-401 (Authentication Expired):** Your SSO session token expired. Click **Sign Out** in GlobalProtect, reconnect, and complete MFA again.

---

## Password Reset Policy
- Minimum length: **14 characters** (passphrases recommended).
- Passwords must not match the previous **12** passwords or contain your username.
- Bridgeway follows modern security guidance: passwords do **not** expire on a fixed schedule unless compromise is suspected.
- **Self-service reset:** Visit `https://reset.bridgeway.internal` to reset a forgotten password after verifying your identity with MFA.
- **Account lockout:** Accounts automatically lock for **15 minutes** after **5** failed login attempts.

---

## Multi-Factor Authentication (MFA) Policy
- MFA is mandatory for all employees using SSO, email, VPN, and cloud consoles.
- Approved methods: **Microsoft Authenticator** push notifications or FIDO2 hardware security keys (preferred for engineering and finance roles). SMS codes are disabled for privileged accounts.
- **Critical Security Rule:** **IT Support will NEVER ask you to share your MFA code**, password, or approve an unexpected MFA push notification. If anyone asks for your MFA code—even claiming to be IT—deny the request and report it immediately to `security@bridgeway.internal`.

---

## Software Installation Rules
- **Pre-approved software** (install via Company Portal / Jamf Self Service without a ticket): Visual Studio Code, Git, Docker Desktop, Slack, Microsoft Teams, Zoom, Chrome, and 1Password.
- **Restricted software** (requires IT Security approval ticket before installing): browser extensions with full page access, local database tunneling tools, unofficial AI desktop apps, and cracked/unlicensed utilities.
- **Prohibited software:** torrent clients, cryptocurrency miners, and unapproved remote-access tools (e.g., personal TeamViewer/AnyDesk).