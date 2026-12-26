# Bridgeway Tech Service Desk Runbook

## Laptop Troubleshooting

### Wi-Fi Drops Frequently
1. Toggle Wi-Fi off for 10 seconds and turn it back on.
2. Forget the `Bridgeway-Corp` network and rejoin using your SSO credentials.
3. On macOS, run **Wireless Diagnostics**; on Windows, run the **Network Troubleshooter**.
4. If drops persist on the office floor, note the nearest access point label and submit a `network` ticket.

### Slow Boot or High CPU
1. Open Activity Monitor (macOS) or Task Manager (Windows) and check for runaway browser tabs or update agents.
2. Verify at least **15% free disk space** is available.
3. Restart once (shut down completely, wait 15 seconds, power on) to clear stalled background processes.
4. Escalate as a `hardware` ticket if boot time exceeds 3 minutes after restart.

### Docking Station or External Display Not Detected
1. Unplug the USB-C/Thunderbolt cable from both the laptop and the dock for 15 seconds.
2. Confirm the dock's power adapter is plugged directly into a wall outlet.
3. Plug the cable back in and press **Detect Displays** in System Settings.
4. Test with a direct HDMI/USB-C adapter to isolate whether the issue is the dock or the monitor.

---

## Common Email & SSO Fixes

### Outlook / Webmail Asking for Password Repeatedly
1. Sign out of your Microsoft 365 / SSO session in all open browser tabs.
2. Clear cached browser cookies for `login.microsoftonline.com` and `bridgeway.internal`.
3. Close the desktop email client completely, reopen it, and re-authenticate with SSO + MFA.

### Locked SSO Account
1. Wait **15 minutes** for automatic unlock after 5 failed attempts.
2. If you need immediate unlock during business hours, verify your identity with your manager and escalate as an `access` ticket.

---

## Ticket Escalation Policy

When an issue cannot be resolved via self-service or documentation, create an IT ticket with the matching category and priority.

### Categories
- `network` — VPN errors, office Wi-Fi, firewall, DNS issues.
- `access` — SSO lockouts, password resets, MFA token resets, permissions.
- `hardware` — laptops, monitors, docking stations, hardware security keys.
- `software` — approved app crashes, licenses, restricted software requests.
- `security` — phishing, suspicious MFA prompts, lost/stolen devices.

### Priorities & SLA Response Targets
- **critical** — Active security incident, lost/stolen laptop, or company-wide outage. **First response SLA: 15 minutes.**
- **high** — Employee completely blocked from working (e.g., locked out of VPN/SSO or dead laptop). **First response SLA: 1 hour.**
- **medium** — Degraded workflow with a temporary workaround (e.g., flickering external monitor). **First response SLA: 4 business hours.**
- **low** — Non-urgent requests (e.g., new software approval or peripheral request). **First response SLA: 2 business days.**