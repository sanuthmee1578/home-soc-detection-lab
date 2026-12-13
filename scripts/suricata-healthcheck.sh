#!/usr/bin/env bash
# Suricata monitoring health check for the home SOC lab.
# Run manually or from cron. A sensor can be "active" yet silently stop
# logging, so this checks BOTH that the service runs AND that it is still
# writing events.
EVE=/var/log/suricata/eve.json
STALE_MIN=5

# 1. Service check: catches an outage immediately.
if systemctl is-active --quiet suricata; then
  echo "OK: suricata service is active"
else
  echo "ALERT: suricata service is DOWN"
fi

# 2. Feed-freshness check: catches a silent sensor, but only after
#    STALE_MIN minutes of no events (a built-in detection delay).
if [ -z "$(find "$EVE" -mmin -"$STALE_MIN" 2>/dev/null)" ]; then
  echo "ALERT: no new Suricata events in the last ${STALE_MIN} min ($EVE is stale)"
else
  echo "OK: suricata feed is fresh"
fi
