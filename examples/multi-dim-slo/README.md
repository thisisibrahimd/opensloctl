# One SLO expanded into many series by a label

This example shows the [`burn-rate`](../../README.md#burn-rate) strategy (SRE Workbook § 4) combined with the [multi-dimensional SLI annotations](../../README.md#use-multi-dimensional-slis). Use it when one SLO needs to produce one series per value of a Prometheus label. After you run it, you have a rules file with three independent burn-rate series.

## Strategy

A single `api-latency` SLO with target 0.999 (P99 < 500 ms) and a 30d rolling window. Two `burn-rate` AlertConditions (page at 14.4x over 5m, ticket at 3x over 2h), each wrapped in its own AlertPolicy. No tiering, no AND pairs.

The SLO also sets two annotations:

```yaml
metadata:
  annotations:
    multi-dimensional-sli.openslo.com/label: service_name
    multi-dimensional-sli.openslo.com/dimensions: "account,checkout,recommendation"
```

`service_name` is the dimension label that already exists on the underlying histogram series. The generator emits a `_unlabeled` layer of recording rules (carries `openslo_slo_name` only) and `label_join` rules that join the `service_name` value into `openslo_slo_name` with `-`, producing three series:

```text
openslo_slo_current_burn_rate{openslo_slo_name="account-api-latency"}      = 0.2
openslo_slo_current_burn_rate{openslo_slo_name="checkout-api-latency"}     = 1.4
openslo_slo_current_burn_rate{openslo_slo_name="recommendation-api-latency"} = 4.7
```

Same SLO target, same alert policies, three independently firing series. Page on the dimension that crosses 14.4x; ignore the others.

## Files

The bundle contains these specs:

```text
multi-dim-slo/
├── README.md
├── service.yaml                        # `api-gateway` service
├── sli.yaml                            # thresholdMetric on http_request_duration_seconds_bucket
├── slo.yaml                            # annotations + indicatorRef + alertPolicies
├── alert-condition-page.yaml           # burn-rate, 14.4x, 5m
├── alert-condition-ticket.yaml         # burn-rate, 3x, 2h
├── alert-policy-page.yaml              # wraps the page condition
├── alert-policy-ticket.yaml            # wraps the ticket condition
├── notification-target-pagerduty.yaml
└── notification-target-slack.yaml
```

## Run the example

## Run the example

From the repository root:

1. Validate the specs:

   ```bash
   opensloctl validate -f examples/multi-dim-slo
   ```

2. Generate the rules:

   ```bash
   opensloctl generate -f examples/multi-dim-slo -o output/
   ```

3. Confirm that `api-latency-rules.yaml` exists:

   ```bash
   ls output/
   ```

## What gets generated

One `api-latency-rules.yaml` containing four groups:

| Group | Contents |
|---|---|
| `openslo-info-recordings-api-latency` | `_unlabeled` and `label_join` versions of `openslo_slo_info`, `openslo_slo_objective`, `openslo_slo_timewindow_days`, `openslo_slo_error_budget`, `openslo_slo_current_burn_rate`, `openslo_slo_period_burn_rate`, `openslo_slo_period_error_budget_remaining` |
| `openslo-sli-recordings-api-latency` | `_unlabeled` and `label_join` versions of every `openslo_sli_error_rate_*` rule |
| `openslo-status-recordings-api-latency` | `_unlabeled` and `label_join` versions of `openslo_slo_status` |
| `openslo-alerts-api-latency` | `ApiLatencyBurnRatePage` and `ApiLatencyBurnRateTicket`, each with one expression |

The `label_join` rules promote the `service_name` value into `openslo_slo_name`. This example uses a `thresholdMetric` SLI, so it emits no `openslo_sli_event_rate_*` rules.

## When to use

Use multi-dimensional SLIs when:

- The underlying metric already splits by a label and you want shared target definitions across all series.
- Alert routing benefits from per-dimension firing rather than aggregate (per-caller-service paging, per-region escalation).
- You want per-dimension burn dashboards without writing one SLO per dimension.

Skip them when:

- The chosen label is unbounded (`user_id`, raw trace IDs). One recording rule per value burns Prometheus linearly.
- You only care about the aggregate across all series. A regular single-dim SLO is simpler.

## See also

- [Use multi-dimensional SLIs](../../README.md#use-multi-dimensional-slis) for annotation semantics and runtime series shape.
- [Choose an alerting strategy](../../README.md#choose-an-alerting-strategy) and [burn-rate](../../README.md#burn-rate) for the strategy used here.
