# Incident Report: Scenario 5, Monitoring health check (visibility gaps and tool failures)

| Field | Value |
| --- | --- |
| Report ID | LAB-2026-005 |
| Date of activity | 12-13 Dec 2026 (all times UTC) |
| Detection source | Service and log-freshness checks on the Wazuh server |
| Severity | Medium (monitoring availability, not a direct attack) |
| Status | Closed. Both failures detected and recovered |
| Analyst | [YOUR NAME] |

## 1. Summary
A SIEM only protects what its sensors are actively feeding it, so this scenario tests whether a monitoring outage would be noticed. Two cases are covered: (A) a real, unplanned failure of the Wazuh indexer, and (B) a deliberate shutdown of the Suricata sensor during an attack, to show the resulting blind spot and the checks that catch it.

## 2. Environment
- Host: `wazuh-lab`, Ubuntu Server 26.04.1, 192.168.153.131 (Wazuh all-in-one + Suricata)
- Attacker for Part B: Kali Linux, 192.168.153.128
- Network: VMware host-only VMnet1, 192.168.153.0/24, isolated

## 3. Part A: unplanned indexer failure (real)
On 12 Dec the Wazuh dashboard showed "Wazuh dashboard server is not ready yet". Investigation:

```
$ sudo systemctl is-active wazuh-indexer wazuh-manager wazuh-dashboard filebeat
failed
active
active
active
```
`systemctl status wazuh-indexer` showed `Active: failed (Result: timeout)`, `status=143`, and `Mem peak: 1.2G`.

**Diagnosis:** not memory (peak only 1.2G, well under 8G). `status=143` is SIGTERM: systemd's start timeout (~180s) elapsed while OpenSearch was still initialising just after the VM booted, so systemd killed it. Root cause: slow startup, not a crash.

**Impact:** while the indexer was down, the dashboard could not display anything, so no analyst could see alerts. The Wazuh manager kept writing alerts to `/var/ossec/logs/alerts/alerts.log`, so detection continued, but visibility was lost.

**Recovery:**
```
$ sudo systemctl start wazuh-indexer
$ sudo systemctl is-active wazuh-indexer wazuh-manager wazuh-dashboard filebeat
active
active
active
active
```
Dashboard reachable again after about a minute.

Screenshots: [09-healthcheck-dashboard-down.png](../../screenshots/09-healthcheck-dashboard-down.png), [10-healthcheck-recovered.png](../../screenshots/10-healthcheck-recovered.png)

## 4. Part B: deliberate Suricata outage and the blind spot
To show a visibility gap directly, the Suricata sensor was stopped and an attack was run during the outage.

### Timeline (UTC)
| Time | Event |
| --- | --- |
| ~15:03 | Baseline: Suricata `active`, custom-rule alert count = 1 |
| ~15:04 | `systemctl stop suricata` -> `inactive` |
| ~15:05 | Nmap SYN scan from Kali (ports 22 and 443 found open). The scan ran |
| ~15:05 | Alert count still **1**: the scan produced **no alert**. Blind spot confirmed |
| ~15:06 | Suricata restarted -> `active` |
| ~15:10 | Nmap scan re-run. Alert count rises to **2**: detection restored |

Full command log: [evidence/healthcheck-output.txt](evidence/healthcheck-output.txt).

### The health checks
Two checks were used (script: [scripts/suricata-healthcheck.sh](../../scripts/suricata-healthcheck.sh)):

1. **Service check** (`systemctl is-active suricata`): catches an outage **immediately**. Printed `ALERT: Suricata is DOWN` the moment the sensor was stopped.
2. **Feed-freshness check** (`eve.json` modified in the last 5 minutes): catches a sensor that is "running" but silently not logging. It printed `OK` right after the stop, because the log file was still recent, and only flipped to `ALERT: no Suricata events in last 5 min` once 5 minutes of silence had passed.

## 5. Analysis and key finding
- **Detection is not the same as visibility.** In Part A, Wazuh kept detecting and writing alerts, but no one could see them. An availability failure of the monitoring stack is itself an incident.
- **Different checks catch different failures, with different delays.** The service check is instant but misses a "running but silent" sensor. The freshness check catches the silent case but has a built-in delay equal to its window (here 5 minutes). A real SOC runs **both**.
- A sensor outage creates a window where attacks leave no trace in the SIEM, as Part B showed directly.

## 6. MITRE ATT&CK
- **T1562.001, Impair Defenses: Disable or Modify Tools.** An attacker who stops a sensor creates exactly the blind spot demonstrated here, which is why monitoring the monitors matters.

## 7. Escalation decision
A monitoring-tool failure is escalated to the SOC lead / platform team, not ignored, because the organisation is partly blind until it is fixed. Priority depends on which sensor and how long. Here both failures were handled by the analyst and documented.

## 8. Recommendations
- Run `suricata-healthcheck.sh` from cron (e.g. every 5 minutes) and alert on any `ALERT` line.
- For the indexer timeout, raise systemd's `TimeoutStartSec` for `wazuh-indexer`, or give the VM more startup headroom, so a slow boot does not kill the service.
- Add the same freshness idea to Wazuh itself (alert if no events from a given sensor for N minutes).
