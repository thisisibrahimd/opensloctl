# API latency with single-window burn-rate alerting

This example shows the [`burn-rate`](../../README.md#burn-rate) strategy (SRE Workbook § 4) on a latency SLI. It's for anyone choosing an alerting strategy who wants one condition per severity and no tiering. After you run it, you have one generated rules file with a page alert and a ticket alert.

## Strategy

Each severity has a single burn-rate multiplier over a single lookback window: one threshold and one window per severity, no OR-ed windows or AND-ed tiers.

## Files

The bundle contains these specs:

```text
api-latency-slo/
├── README.md
├── service.yaml                       # "api-gateway" service
├── datasource.yaml                    # Prometheus datasource
├── sli.yaml                           # thresholdMetric: P99 latency (histogram_quantile)
├── alert-condition-page.yaml          # kind: burn-rate, threshold: 14.4, window: 5m
├── alert-condition-ticket.yaml        # kind: burn-rate, threshold: 3, window: 2h
├── alert-policy-page.yaml             # page → pagerduty
├── alert-policy-ticket.yaml           # ticket → slack
├── notification-target-pagerduty.yaml
├── notification-target-slack.yaml
└── slo.yaml                           # 99.9% P99 < 500ms, refs both policies
```

## Spec diagram

The SLO, SLI, conditions, policies, and notification targets connect like this:

```text
                                              ┌─────────────────────┐
                                              │ AlertNotification   │
                                              │ Target: pagerduty   │
                                              │ name: oncall-pd     │
                                              └──────────▲──────────┘
                                                         │ targetRef
┌──────────────────┐  spec.alertPolicies[0]   ┌──────────┴──────────┐
│ AlertCondition   │  ──────────────────────▶│ AlertPolicy         │
│ severity: page   │                         │ api-latency-page-…  │
│ threshold: 14.4  │                         │ conditions[0]       │
│ window: 5m       │                         │ notification: pd    │
│ kind: burn-rate  │                         └─────────────────────┘
└─▲────────────────┘
  │ conditionRef
  │
┌─┴──────────────┐  indicatorRef           ┌──────────────────────┐
│ AlertCond.     │  (note: SLI uses        │ SLO                  │
│  api-latency-  │   thresholdMetric,       │ api-latency-slo      │
│  page          │   not ratioMetric)       │ budgetMethod:        │
└───────────────┘                          │  Occurrences         │
                                           │ window: 30d rolling  │
                                           │ objective: P99<500ms │
                                           │ alertPolicies: …     │
                                           └──────────────────────┘
```

## Run the example

From the repository root:

1. Validate the specs:

   ```bash
   opensloctl validate -f examples/api-latency-slo
   ```

2. Generate the rules:

   ```bash
   opensloctl generate -f examples/api-latency-slo -o output/
   ```

3. Confirm that `api-latency-slo-rules.yaml` exists:

   ```bash
   ls output/
   ```

## Generated rules

The generator renders `api-latency-slo-rules.yaml` with the SLO info recordings, windowed SLI recordings (P99 over 5m, 30m, 1h, and so on), and an `openslo-alerts-api-latency-slo` group with one alert per severity:

```yaml
- alert: ApiLatencySloBurnRatePage
  expr: |-
    (
    openslo_sli_error_rate_5m{openslo_slo_name="api-latency-slo"} / (1 - openslo_slo_objective{openslo_slo_name="api-latency-slo"}) >= 14.400000)
  for: 2m
  labels:
    openslo_alert_severity: page
- alert: ApiLatencySloBurnRateTicket
  expr: |-
    (
    openslo_sli_error_rate_2h{openslo_slo_name="api-latency-slo"} / (1 - openslo_slo_objective{openslo_slo_name="api-latency-slo"}) >= 3.000000)
  for: 15m
  labels:
    openslo_alert_severity: ticket
```

## When to use this kind

`burn-rate` is the simplest burn-based alert. Use it when you want one threshold per severity and don't need the smoothing that paired short+long windows provide. For better noise immunity, see [`multi-window-multi-burn-rate`](../../README.md#multi-window-multi-burn-rate).
