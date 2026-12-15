# Payment availability with multi-burn-rate alerting

This example shows the [`multi-burn-rate`](../../README.md#multi-burn-rate) strategy (SRE Workbook § 5): multiple burn rate windows OR-ed together per severity, with no short/long AND pairing. Use it when you want several thresholds per severity without tiers. After you run it, you have one rules file with a page alert and a ticket alert.

## Strategy

Each severity has two or more burn rate windows. Each condition contributes one expression to the alert, and the alert fires when any condition fires (OR). There's no AND tiering like the multi-window variant.

A typical setup mirrors the [Burn Rate Alerts table from the SRE Workbook](https://sre.google/workbook/alerting-on-slos/#5-multiple-burn-rate-alerts). The four conditions in this example are:

| Severity | Burn rate | Lookback | Behavior |
|---|---|---|---|
| page | 36x | 5 m | fastest possible spike detection |
| page | 6x | 30 m | catches sustained spike |
| ticket | 3x | 2 h | moderate sustained rate |
| ticket | 1x | 6 h | the slow burn at the SLO rate |

## Files

The bundle contains these specs:

```text
multi-burn-slo/
├── README.md
├── service.yaml                       # "payments" service
├── sli.yaml                           # ratioMetric: success / total payment requests
├── alert-condition-36x.yaml           # condition: kind: multi-burn-rate, 36x / 5m
├── alert-condition-6x.yaml            # condition: kind: multi-burn-rate, 6x / 30m
├── alert-condition-3x.yaml            # condition: kind: multi-burn-rate, 3x / 2h (ticket)
├── alert-condition-1x.yaml            # condition: kind: multi-burn-rate, 1x / 6h (ticket)
├── alert-policy-36x.yaml              # 1 condition per policy (SDK rule)
├── alert-policy-6x.yaml
├── alert-policy-3x.yaml
├── alert-policy-1x.yaml
├── notification-target-pagerduty.yaml # page → pagerduty
├── notification-target-slack.yaml     # ticket → slack
└── slo.yaml                           # 99.95% over 30d, refs all four policies
```

## Spec diagram

The conditions and policies for both severities connect like this:

```text
   page severity                            ticket severity
 ─────────────────────                ────────────────────────
 ┌────────────────────┐                ┌────────────────────┐
 │ AlertCondition     │                │ AlertCondition     │
 │ name:              │                │ name:              │
 │  payment-page-36x  │                │  payment-ticket-3x │
 │ threshold: 36      │                │ threshold: 3       │
 │ window: 5m         │                │ window: 2h         │
 │ kind: multi-burn…  │                │ kind: multi-burn…  │
 └─▲─────────┬────────┘                └─▲─────────┬────────┘
   │         │ conditionRef               │         │ conditionRef
   │         ▼                            │         ▼
 ┌─┴──────────────┐ ◀── AlertPolicy ──▶ ┌─┴──────────────┐
 │ AlertPolicy    │  payment-page-36x…  │ AlertPolicy    │
 │  payment-…-36x │                     │  payment-…-3x  │
 │ notification:  │                     │ notification:  │
 │   pagerduty    │                     │   slack        │
 └────────────────┘                     └────────────────┘

  6x condition + policy are also under "page"; 1x under "ticket".
  All four are referenced from the same SLO via spec.alertPolicies.
```

## Run the example

From the repository root:

1. Validate the specs:

   ```bash
   opensloctl validate -f examples/multi-burn-slo
   ```

2. Generate the rules:

   ```bash
   opensloctl generate -f examples/multi-burn-slo -o output/
   ```

3. Confirm that `payment-availability-rules.yaml` exists:

   ```bash
   ls output/
   ```

## Generated rules

The generator renders `payment-availability-rules.yaml` with recording rules and an `openslo-alerts-payment-availability` group with two `MultiBurnRate` alerts, one per severity:

```yaml
- alert: PaymentAvailabilityMultiBurnRatePage
  expr: |-
    (
    openslo_sli_error_rate_5m{openslo_slo_name="payment-availability"} / (1 - openslo_slo_objective{openslo_slo_name="payment-availability"}) >= 36.000000)
    or
    (
    openslo_sli_error_rate_30m{openslo_slo_name="payment-availability"} / (1 - openslo_slo_objective{openslo_slo_name="payment-availability"}) >= 6.000000)
  for: 2m
  labels:
    openslo_alert_severity: page
- alert: PaymentAvailabilityMultiBurnRateTicket
  expr: |-
    (
    openslo_sli_error_rate_2h{openslo_slo_name="payment-availability"} / (1 - openslo_slo_objective{openslo_slo_name="payment-availability"}) >= 3.000000)
    or
    (
    openslo_sli_error_rate_6h{openslo_slo_name="payment-availability"} / (1 - openslo_slo_objective{openslo_slo_name="payment-availability"}) >= 1.000000)
  for: 15m
  labels:
    openslo_alert_severity: ticket
```

The severity is part of the alert name and also carried in the `openslo_alert_severity` label.

## When to use this kind

Use `multi-burn-rate` when you want multiple burn-rate windows without the short/long AND pairing. For paired short+long windows, see [`multi-window-multi-burn-rate`](../../README.md#multi-window-multi-burn-rate).
