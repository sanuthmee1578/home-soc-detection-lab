# Incident Report: Scenario 2, SSH brute force and successful compromise

| Field | Value |
| --- | --- |
| Report ID | LAB-2026-002 |
| Date of activity | 13 Dec 2026 (all times UTC) |
| Detection source | Wazuh 4.14.10, sshd logs via journald; custom rule SID 100100 |
| Severity | High (brute force succeeded: a valid login was obtained) |
| Status | Closed. True positive (lab exercise) |
| Analyst | Sanuthmee Nisandima |

## 1. Summary
An attacker host (192.168.153.128, Kali) ran an SSH password brute force with Hydra against the Wazuh server (192.168.153.131), targeting the account `testuser`, and found the password `weakuser`. Wazuh's built-in rules detected the brute force (rule 5763, level 10) but rated the resulting successful login only level 3, the same as a normal login. A custom correlation rule (SID 100100, level 12) was written to detect a successful login from an IP that had just triggered a brute-force alert. It fired correctly, raising the compromise to high severity.

## 2. Environment
- Target: `wazuh-lab`, Ubuntu Server 26.04.1, 192.168.153.131, Wazuh all-in-one
- Source: Kali Linux 2026.2, 192.168.153.128
- Network: VMware host-only VMnet1, 192.168.153.0/24, isolated
- Log path: sshd -> systemd journal -> Wazuh `<localfile>` (journald) -> Wazuh rules -> alert
  - Note: Ubuntu 26.04 logs SSH as `sshd-session`. Confirmed with `wazuh-logtest` that Wazuh's sshd decoder parses these lines and extracts `srcip` and `dstuser`, so no decoder change was needed.

## 3. Timeline (UTC)
| Time | Event |
| --- | --- |
| 07:48:17 | Hydra starts against ssh://192.168.153.131, account `testuser`, 14-password list |
| 07:48:2x | Repeated failed logins. Rule 5760 (level 5) per failure; rule 5763 (level 10) raised when the failures cross the brute-force threshold |
| 07:48:28 | Hydra reports success: `testuser:weakuser` |
| 07:48:27 to 07:48:39 | Successful logins from 192.168.153.128. Rule 100100 (level 12) raised: successful login from an IP that just brute-forced |

## 4. Detection
Three layers fired, from the data (`data.srcip:192.168.153.128`):

| Rule | Level | Count | Meaning |
| --- | --- | --- | --- |
| 5760 | 5 | 24 | Individual failed SSH logins |
| 5763 | 10 | 2 | Brute force detected (many failures in a short window) |
| 2502 | 10 | 6 | syslog: user missed the password more than once |
| 5503 | 5 | 8 | PAM: user login failed |
| **100100** | **12** | **3** | **Custom: successful login after brute force (possible compromise)** |

Custom rule (also in [config/wazuh-local-rules.xml](../../config/wazuh-local-rules.xml)):
```xml
<rule id="100100" level="12" timeframe="300">
  <if_sid>5715</if_sid>
  <if_matched_sid>5763</if_matched_sid>
  <same_srcip />
  <description>SSH login succeeded from a source IP that just triggered an SSH brute-force alert (possible compromise)</description>
  <mitre><id>T1110</id><id>T1078</id></mitre>
</rule>
```
It fires only when a successful SSH login (5715) comes from the **same source IP** that triggered the brute-force rule (5763) within **300 seconds**.

## 5. Evidence
- [Alert summary by rule](evidence/scenario2-alert-summary.txt)
- [Sample rule 100100 alert (JSON)](evidence/scenario2-rule100100-alert.json)
- [Hydra output](evidence/scenario2-hydra-output.txt)
- Screenshot: ![Rule 100100 level 12 alerts in Wazuh](../../screenshots/06-scenario2-rule100100.png)

## 6. Analysis
- The built-in rules handle the brute force well: 5763 at level 10 is a clear, high-value alert.
- The gap is the successful login. On its own it is rule 5715 at level 3, identical in priority to a routine login, so in a busy alert queue the actual compromise would be missed.
- Rule 100100 closes that gap by correlating the two events (brute force then success, same IP, within 5 minutes) and rating it level 12.
- Debugging note: a live `tail -f | grep` on the alert log did not display rule 100100, which first looked like a failure. Querying the stored `alerts.json` with `jq` proved the rule had fired 3 times. **Confirm detections against the stored alert log, not the live view.** Also, because rule 100100 is a child of 5715 (`if_sid`), a matching success is reported as 100100 rather than 5715, which is why searching for rule 5715 from the attacker IP returned nothing.

## 7. Indicators
| Type | Value | Note |
| --- | --- | --- |
| IP | 192.168.153.128 | Brute-force source (Kali). Private, so no external threat-intel lookup applies |
| Account | testuser | Targeted and compromised lab account |
| Password | weakuser | Weak password that allowed the compromise |

## 8. MITRE ATT&CK
- **T1110, Brute Force** (Credential Access): the password-guessing attack.
- **T1078, Valid Accounts** (Initial Access / Persistence): using the cracked credentials to log in.

## 9. Escalation decision
In a real SOC this is **escalated immediately** to Tier 2 / incident response, because a brute force that *succeeded* is a likely compromise, not just noise. Recommended response: isolate the host, disable or reset the `testuser` account, and review what the session did after login. Here the activity was authorised lab testing, so the case was closed as an exercise.

## 10. Tuning and limitations
- The rule only correlates within a 300-second window. A patient attacker who cracks the password and waits more than 5 minutes before logging in would evade it. A wider window, or alerting on any success from an IP with recent failures, would catch that at the cost of more false positives.
- SSH key-based logins and successful logins that produce no "Accepted password" line are out of scope for this rule.
- Recommended hardening (what a defender would actually do): disable SSH password auth, use keys, rate-limit with fail2ban, and alert on all level 10+ events.
