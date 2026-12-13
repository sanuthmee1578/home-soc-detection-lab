# Incident Report: Scenario 1, TCP SYN port scan

| Field | Value |
| --- | --- |
| Report ID | LAB-2026-001 |
| Date of activity | 21 Nov 2026 (all times UTC) |
| Detection source | Suricata 8.0.3 (custom rule SID 1000001), forwarded to Wazuh 4.14.10 |
| Severity | Low (reconnaissance only, no exploitation seen) |
| Status | Closed. True positive (lab exercise), plus one benign false positive |
| Analyst | Sanuthmee Nisandima |

## 1. Summary
A host on the lab network (192.168.153.128, Kali) ran a TCP SYN port scan against the Wazuh server (192.168.153.131). The default Suricata ruleset raised no alert for a plain SYN scan, so a custom rule (SID 1000001) was written. Rev 1 detected the scan but produced about 1,010 alerts for a single scan. Rev 2 was tuned with a threshold and produced 3 alerts in total, one of which was a false positive from the analyst's own Windows host.

## 2. Environment
- Target: `wazuh-lab`, Ubuntu Server 26.04.1, 192.168.153.131, Wazuh all-in-one + Suricata sniffing `ens33`
- Source: Kali Linux 2026.2, 192.168.153.128
- Network: VMware host-only VMnet1, 192.168.153.0/24, isolated from the internet
- Data path: Suricata on `ens33` -> `/var/log/suricata/eve.json` -> Wazuh `<localfile>` (json) -> Wazuh alert -> dashboard (`rule.groups:suricata`)

## 3. Timeline (UTC)
| Time | Event |
| --- | --- |
| 21 Nov 2026 | First Nmap scan from Kali. Default rules raise no alert in `fast.log` |
| 06:32:23.77 to 06:32:23.78 | Rule rev 1 active. The scan triggers about 1,010 alerts within about 10 ms |
| 21 Nov 2026, ~07:05 | Rule changed to rev 2 (`threshold:type both`), tested with `suricata -T`, Suricata restarted |
| 07:10:38 | Rev 2 alert: 192.168.153.128 -> 192.168.153.131:8093 |
| 07:10:56 | Rev 2 alert: 192.168.153.128 -> 192.168.153.131:443 |
| 07:12:05 | Rev 2 alert: 192.168.153.1 -> 192.168.153.131:443 (Windows host, false positive) |

## 4. Detection
Custom Suricata rule, final version (also in [config/local.rules](../../config/local.rules)):

```
alert tcp any any -> $HOME_NET any (msg:"LAB Possible TCP SYN port scan"; flags:S; threshold:type both, track by_src, count 15, seconds 5; classtype:attempted-recon; sid:1000001; rev:2;)
```

How it works: it counts TCP packets with only the SYN flag set, per source IP. If one source sends 15 or more within 5 seconds, it raises one alert for that window.

In Wazuh the same event is raised by rule **86601** at **level 3** (the Wazuh rule that decodes Suricata alerts), shown under `rule.groups:suricata`. The screenshot below shows the custom "LAB Possible TCP SYN port scan" alert in Wazuh.

![Suricata "LAB Possible TCP SYN port scan" in Wazuh](../../screenshots/08-scenario1-suricata-alert.png)

## 5. Evidence
- [Rev 1 fast.log sample](evidence/scenario1-fast-log-sample.log) and [eve.json sample](evidence/scenario1-eve-alert-sample.json)
- [Rev 2 fast.log, all 3 alerts](evidence/scenario1-fast-log-rev2.log) and [eve.json sample](evidence/scenario1-eve-alert-rev2-sample.json)
- [Alert counts, rev 1 vs rev 2](evidence/scenario1-alert-counts.txt)

## 6. Analysis
- Rev 1 alerts hit many different ports (3306, 113, 1025, 3389, 443, 1720, 995 and more) from one source port (47700) in about 10 ms. Many ports from one source in milliseconds is the signature of an automated port scan, not normal use.
- Rev 2 alerts from 192.168.153.128 match the scan and are a **true positive**.
- The rev 2 alert from 192.168.153.1 (the Windows host) to port 443 is a **false positive**. Port 443 is the Wazuh dashboard, and a browser opens many connections at once when it loads the page, which crosses the 15 SYN threshold.

## 7. Indicators
| Type | Value | Note |
| --- | --- | --- |
| IP | 192.168.153.128 | Scan source (Kali). Private address, so no threat intel lookup applies |
| IP | 192.168.153.1 | Analyst's Windows host, benign |

## 8. MITRE ATT&CK
- **T1046, Network Service Discovery** (Discovery tactic): scanning for listening services.
- Related: T1595.001, Active Scanning: Scanning IP Blocks (Reconnaissance), when the scan comes from outside the network.

## 9. Escalation decision
Not escalated. In a real SOC an internal host running a port scan would go to Tier 2 or the asset owner to confirm whether it was authorised (for example, a vulnerability scan). Here the activity was planned and authorised, so the case was closed as a lab exercise.

## 10. Tuning and limitations
- `detection_filter` alerts on every packet after the threshold is crossed, which caused the 1,010-alert flood. `threshold:type both` alerts once per window.
- The Windows host was **not** excluded, because suppressing it would also hide a real scan launched from it. The false positive is documented instead.
- The rule counts SYN packets, not distinct destination ports. A busy browser can trip it, and a slow scan (for example `nmap -T1`) stays under 15 SYNs in 5 seconds and evades it.

## 11. Recommendations
- Detect by distinct destination ports per source over a longer window (for example with a script over `eve.json`) to catch slow scans.
- Keep custom rules in version control and record each rev change.
