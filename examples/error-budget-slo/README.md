# Checkout success rate with single-window burn-rate alerting

This example shows a `ratioMetric` SLI (good/total requests) with the [`burn-rate`](../../README.md#burn-rate) strategy. It's the sibling of the [API latency example](../api-latency-slo/README.md), which uses a `thresholdMetric` latency histogram. Use it when your SLI comes from counter-style success/total request counts. After you run it, you have one rules file with a page alert and a ticket alert.

## Strategy

Each severity has one `burn-rate` condition. The SLI source (ratioMetric here, thresholdMetric in the API latency example) doesn't change the alert strategy; pick whichever fits your data.

## Files

The bundle contains these specs:

```text
error-budget-slo/
├── README.md
├── service.yaml                       # "checkout-service"
├── datasource.yaml
├── sli.yaml                           # ratioMetric: 2xx / total http requests
├── alert-condition-page.yaml          # kind: burn-rate, threshold: 14.4, window: 5m
├── alert-condition-ticket.yaml        # kind: burn-rate, threshold: 3, window: 2h
├── alert-policy-page.yaml             # page → pagerduty
├── alert-policy-ticket.yaml           # ticket → slack
├── notification-target-pagerduty.yaml
├── notification-target-slack.yaml
└── slo.yaml                           # 99.95% checkout success over 30d
```

## Spec diagram

The SLO, conditions, policies, and notification targets connect like this:

```text
┌──────────────────┐  spec.alertPolicies[0]   ┌──────────────────────┐
│ AlertCondition   │  ──────────────────────▶│ AlertPolicy          │
│ severity: page   │                         │ checkout-page-alert  │
│ threshold: 14.4  │                         │ notification: pd     │
│ window: 5m       │                         └──────────────────────┘
│ kind: burn-rate  │
└─▲────────────────┘
  │ conditionRef
  │
┌─┴──────────────┐                         ┌──────────────────────┐
│ AlertCond.     │                         │ SLO                  │
│ checkout-page  │ ───── indicator ──────▶ │ checkout-availab…    │
└───────────────┘                          │ ratioMetric:         │
                                           │  good / total        │
                                           │ objective: 99.95%    │
                                           │ alertPolicies: …     │
                                           └──────────────────────┘
```

## Run the example

From the repository root:

1. Validate the specs:

   ```bash
   opensloctl validate -f examples/error-budget-slo
   ```

2. Generate the rules:

   ```bash
   opensloctl generate -f examples/error-budget-slo -o output/
   ```

3. Confirm that `checkout-availability-slo-rules.yaml` exists:

   ```bash
   ls output/
   ```

## Generated rules

The generator renders `checkout-availability-slo-rules.yaml` with the SLO info recordings, windowed goodness recordings (`openslo_sli_error_rate_*`), and an `openslo-alerts-checkout-availability-slo` group with two burn-rate alerts:

```yaml
- alert: CheckoutAvailabilitySloBurnRatePage
  expr: |-
    (
    openslo_sli_error_rate_5m{openslo_slo_name="checkout-availability-slo"} / (1 - openslo_slo_objective{openslo_slo_name="checkout-availability-slo"}) >= 14.400000)
  for: 2m
  labels:
    openslo_alert_severity: page
- alert: CheckoutAvailabilitySloBurnRateTicket
  expr: |-
    (
    openslo_sli_error_rate_2h{openslo_slo_name="checkout-availability-slo"} / (1 - openslo_slo_objective{openslo_slo_name="checkout-availability-slo"}) >= 3.000000)
  for: 15m
  labels:
    openslo_alert_severity: ticket
```

## When to use this kind

`burn-rate` is the simplest burn-based alert. Use it when you want one threshold per severity and don't need the smoothing that paired short+long windows provide.
