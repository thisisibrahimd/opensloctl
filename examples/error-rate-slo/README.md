# Checkout availability with raw error-rate alerting

This example shows the [`error-rate`](../../README.md#error-rate) strategy: one condition per severity that compares the SLI error rate directly to an absolute threshold. Use it when you want alerting with no burn-rate calculation. After you run it, you have one rules file with a page alert and a ticket alert.

## Strategy

The SRE Workbook §§ 1–3 patterns ("target error rate", "increased alert window", "alert on incrementing duration") share the same expression shape. They differ in two ways:

1. `lookbackWindow` length (short vs long).
2. Whether `alertAfter` is set (maps to Prometheus `for:`).

opensloctl collapses all three into a single kind: `error-rate`.

## Files

The bundle contains these specs:

```text
error-rate-slo/
├── README.md
├── service.yaml                       # "checkout" service
├── sli.yaml                           # ratioMetric: success / total checkout requests
├── alert-condition-page.yaml          # kind: error-rate, threshold: 0.001, window 5m
├── alert-condition-ticket.yaml        # kind: error-rate, threshold: 0.005, window 1h
├── alert-policy-page.yaml             # 1 condition per policy (SDK rule)
├── alert-policy-ticket.yaml
├── notification-target-pagerduty.yaml # page → pagerduty
├── notification-target-slack.yaml     # ticket → slack
└── slo.yaml                           # 99.9% availability over 30d, refs both policies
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
│ RuleCondition    │  ──────────────────────▶│ AlertPolicy         │
│ severity: page   │                         │ name:               │
│ threshold: 0.001 │                         │  checkout-page-…    │
│ window: 5m       │                         │ conditions[0].cond… │
│ kind: error-rate │                         │  → checkout-page    │
└───▲──────────────┘                         └─────────────────────┘
    │ conditionRef
    │
┌───┴──────────┐  spec.indicatorRef        ┌──────────────────────┐
│ AlertCond.   │                          │ SLO                  │
│ checkout-page│ ────────────── uses ────▶ │ checkout-availability│
└──────────────┘                          │ service: checkout    │
     │                                    │ budgetMethod:        │
     │ uses                               │  Occurrences         │
     ▼                                    │ window: 30d rolling  │
┌──────────────┐                          │ objective: 0.999     │
│ SLI          │                          │ alertPolicies:       │
│ checkout-…   │                          │  → checkout-page-alert│
└──────────────┘                          │  → checkout-ticket-… │
                                           └──────────────────────┘
```

## Run the example

From the repository root:

1. Validate the specs:

   ```bash
   opensloctl validate -f examples/error-rate-slo
   ```

2. Generate the rules:

   ```bash
   opensloctl generate -f examples/error-rate-slo -o output/
   ```

3. Confirm that `checkout-availability-rules.yaml` exists:

   ```bash
   ls output/
   ```

## Generated rules

The generator renders `checkout-availability-rules.yaml` with recording rules and an `openslo-alerts-checkout-availability` group. The group has two `error-rate` alerts, one per severity:

```yaml
- alert: CheckoutAvailabilityErrorRatePage
  expr: |-
    (
    openslo_sli_error_rate_5m{openslo_slo_name="checkout-availability"} >= 0.001000)
  for: 2m
  labels:
    openslo_alert_severity: page
- alert: CheckoutAvailabilityErrorRateTicket
  expr: |-
    (
    openslo_sli_error_rate_1h{openslo_slo_name="checkout-availability"} >= 0.005000)
  for: 30m
  labels:
    openslo_alert_severity: ticket
```

Validation at load time accepts `kind: error-rate`; both thresholds (`0.001` and `0.005`) are in `(0, 1]`.

## When to use this kind

Use `error-rate` when you want alerting without a burn multiplier. The threshold is the error rate itself, which is easy to reason about, but it doesn't smooth out short bursts the way burn rates do.
