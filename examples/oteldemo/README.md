# OpenTelemetry Demo (Astronomy Shop)

This example runs 11 SLOs across the [OpenTelemetry Demo](https://github.com/open-telemetry/opentelemetry-demo) microservices, with generated Prometheus rules and Grafana dashboards for browsing every SLO. It's for SREs evaluating opensloctl who haven't used OpenSLO before. Read top to bottom to go from a clean machine to flipping a chaos flag and watching an SLO burn.

## Contents

- [Before you begin](#before-you-begin)
- [Deploy the demo](#deploy-the-demo)
- [Read the SLOs](#read-the-slos)
- [Break an SLO and watch it burn](#break-an-slo-and-watch-it-burn)
- [Iterate](#iterate)
- [Reference](#reference)
- [Background](#background)

## Before you begin

You need `docker`, `kind`, `helm`, `kubectl`, and either `mise` (which provides `go` and `promtool`) or both tools installed yourself. Allow about 5 minutes and ~10 GB of disk for the chart to pull images and start pods.

## Deploy the demo

### Run the harness

1. Change to the example directory:

   ```bash
   cd examples/oteldemo
   ```

2. Parse every spec and fail loudly on bad YAML or SLO references:

   ```bash
   make verify
   ```

3. Write `examples/oteldemo/rules/SLO_NAME-rules.yaml` for each SLO, where `SLO_NAME` is the SLO's `metadata.name`:

   ```bash
   make generate
   ```

4. Create the kind cluster, install the otel-demo Helm chart, and sync the ConfigMaps:

   ```bash
   make start-demo
   ```

### Access the UIs

The chart's `frontend` service proxies most UI traffic on `localhost:8080`. Use that single port-forward for everything except Prometheus itself.

| What | URL |
|---|---|
| Grafana (dashboards, alerting) | `http://localhost:8080/grafana/` |
| OpenTelemetry Demo UI (store, Jaeger, flagd) | `http://localhost:8080/` |
| flagd feature flags | `http://localhost:8080/feature` |
| Prometheus UI | `http://localhost:9090/` |

The two dashboards you'll use are `OpenSLO - Manage SLOs` (all SLOs, one row each) and `OpenSLO - SLO detail` (single SLO drilldown). Drill from the list by clicking any row.

### Verify the deployment

1. Before reading dashboards, confirm that Prometheus picked up the rules:

   ```bash
   open http://localhost:9090/rules
   ```

   You should see `openslo-sli-recordings-` and `openslo-alerts-` groups, one per SLO. No rules means the ConfigMap sync failed or Prometheus hasn't reloaded.

2. If the groups are missing, re-run the sync:

   ```bash
   make -C examples/oteldemo sync
   ```

## Read the SLOs

### Manage SLOs dashboard

One row per SLO, with five columns:

| Column | Source metric | Meaning |
|---|---|---|
| Service Level Objective | `openslo_slo_info` | SLO name (for example, `ad-latency`). |
| Objective % | `openslo_slo_objective * 100` | Target percentage from the spec (for example, 95.00). |
| Period SLI | `(1 - openslo_sli_error_rate_30d) * 100` | Success ratio over the 30-day window. Always compared against the Objective column to its left. |
| Status | `openslo_slo_status` | Categorical 0-3 from current burn rate. See the legend below. |
| Budget Left % | `openslo_slo_period_error_budget_remaining * 100` | Remaining error budget for the spec's `timeWindow` (28d here). 100 = untouched, 0 = exhausted. |

The Status column uses this legend (colored background):

| Value | Label | Trigger on `openslo_slo_current_burn_rate` |
|---|---|---|
| 0 | Healthy | < 1x budget pace |
| 1 | Burning | >= 1x and < 6x |
| 2 | Critical | >= 6x and < 14.4x |
| 3 | Breached | >= 14.4x |

These thresholds come from the SRE Workbook burn-rate reference points (1x = on pace, 6x = one hour of budget gone in 10 minutes, 14.4x = one hour of budget gone in 5 minutes).

Budget Left bands: green >= 50%, yellow >= 15%, red otherwise. A healthy dashboard shows every Status cell "Healthy" and every Budget Left cell green.

### SLO detail dashboard

Drill into any row. The URL pins `var-slo=SLO_NAME` and `var-datasource=DATASOURCE_UID`, where `SLO_NAME` is the SLO name and `DATASOURCE_UID` is the Prometheus datasource UID. Layout:

```text
+-------------------------------------------+--------+
|  ## payment-availability                  |  SLO   |  <- markdown header (name,
|  99% of POST /api/checkout ...            |  99%   |     description, target)
|                                           |        |
|  **Target:** 0.99                         |        |
+-------------------------------------------+--------+
|  SLI  (28d success rate %)                | 28d SLI|
|  100% — — — — — — — — — — — — — — — —    | 99.something|
|       <target line>                       |        |
+-------------------------------------------+--------+
|  Error Budget Burndown                    | 28d Remaining|
|  (% remaining over period)               | Error Budget (%) |
+-------------------------------------------+--------+
|  Error Budget Burn Rate                   | Current Burn Rate (x) |
|  (x budget pace over windows)             | 0.0x   |
+-------------------------------------------+--------+
```

**SLO** (top-right stat): the spec's target as a percentage. For example, a `payment-availability` spec with target 0.99 reads 99.00%.

**SLI** (left timeseries): the 28-day success rate rolling over time. Read it as "during the last 28d, what fraction of requests succeeded?" A flat line at the target means the SLO is exactly met; a line below means the SLO is currently being missed; a line above means headroom.

**28d SLI** (right stat): the same metric as a single number (latest value over the 30-day window in the `SLO detail` time range so you can compare to the spec time window).

**Error Budget Burndown** (left timeseries): remaining budget % over the SLO time window (28d). Slope encodes burn rate: flat = no burning, downward = losing budget, hit 0 = exhausted. 100 at the window start is the ideal.

**28d Remaining Error Budget** (right stat): latest burndown value as a percentage. Color-coded green/yellow/red at 50%/15% cutoffs (same as the list dashboard).

**Error Budget Burn Rate** (left timeseries): burn rate multiplier over multiple short windows. Multiple lines render so you can spot both spike burns and sustained burns. y=1 means on budget pace (<=1x is healthy); upper lines crossing 14.4 alert the page severity (see [Break an SLO and watch it burn](#break-an-slo-and-watch-it-burn)).

**Current Burn Rate** (right stat): current burn rate multiplier (no unit, raw scale). 0.5x = burning slowly, 1x = on pace, 14.4x = burning fast enough to exhaust the budget in hours.

### Panel-to-recording-rule map

Every number on the dashboard is a recording rule, queryable directly in Prometheus.

| Panel | PromQL |
|---|---|
| List Objective % | `openslo_slo_objective * 100` |
| List Period SLI | `(1 - openslo_sli_error_rate_30d) * 100` |
| List Status | `openslo_slo_status` (0-3 enum) |
| List Budget Left % | `openslo_slo_period_error_budget_remaining * 100` |
| Detail header | `openslo_slo_info{openslo_slo_name="$slo"}` |
| Detail SLO stat | `openslo_slo_objective * 100` |
| Detail SLI ts | `(1 - openslo_sli_error_rate_30d) * 100` (range) |
| Detail Burndown ts | `openslo_slo_period_error_budget_remaining * 100` (range) |
| Detail Burn Rate ts | `openslo_slo_current_burn_rate` (range) |

## Break an SLO and watch it burn

### Set a chaos flag

1. Open `http://localhost:8080/feature`. The flagd UI lists feature flags per service.
2. Pick a flag. `adServiceFailure` is the easiest to observe because it stops the ad service outright.
3. Toggle it on and reload the store UI. Ad calls start failing.

### Observe the burn

Within a short window after flipping the flag, you see these changes in order:

1. The Detail Burn Rate timeseries spikes above 14.4 (fast tier fires fast).
2. The alerting list shows Pending, then Firing (see [Alerts in Grafana](#alerts-in-grafana)).
3. The List Status column for that SLO flips from Healthy to Breached.
4. List Budget Left % starts climbing down.
5. The Detail Burndown timeseries slopes downward.

If you see only some of these, refresh the panel query by drilling down to detail and then back to the list row.

### Alerts in Grafana

Prometheus rules surface under **Alerting > Alert rules > Data source-managed**. Filter to source = Prometheus (UID `webstore-metrics`). You'll see one `openslo-alerts-` group per SLO, with two severities:

- `page`: tier fast (5m AND 1h at 14.4x) OR tier slow (30m AND 6h at 6x). Fires fast.
- `ticket`: tier fast (2h AND 1d at 3x) OR tier slow (6h AND 3d at 1x). Fires on sustained, slower burn.

The April 2016 SRE Workbook chapter on alerting on SLOs is what tuned these numbers.

### Recovery

Disable the flag. Status stays "Breached" for as long as the longest window in the worst tier is still elevated: roughly an hour for `page-fast-1h`, six hours for `page-slow-6h`. The status gauge, burndown, and budget stat all lag the underlying metric by the largest window of their respective recording rules.

### Chaos flag to SLO

The chaos flags map to SLOs like this:

| flagd flag | SLO |
|---|---|
| `adServiceFailure` | `ad-availability` |
| `cartServiceFailure` | `cart-availability` |
| `paymentServiceUnreachable` | `payment-availability` |
| `recommendationCacheFailure` | `recommendation-availability` |
| `imageSlowLoad` | `image-loading-latency` |
| `kafkaQueueProblems` | `order-processing-latency` |
| `emailMemoryLeak` | `post-order-email-availability`, `post-order-email-latency` |
| `productCatalogFailure` | `product-catalog-availability` |
| `adServiceHighCpu` | `ad-latency` |

The spec label `chaos_flag` matches the intuitive name, not the flagd JSON canonical name. If you're chasing a flag through the OpenSLO spec, look for the friendly string above; if you're chasing it through flagd's API, the JSON keys are different (for example, `adFailure` not `adServiceFailure`). Both forms exist intentionally.

## Iterate

These are the three edits you're likely to make first.

### Change an SLO spec

1. Edit the spec:

   ```bash
   $EDITOR examples/oteldemo/specs/SLO.yaml
   ```

   Replace `SLO` with the spec filename stem. Use this to change a target, description, or indicator source.

2. Check that spec references still resolve:

   ```bash
   make -C examples/oteldemo verify
   ```

3. Regenerate the rules file:

   ```bash
   make -C examples/oteldemo generate
   ```

4. Push the ConfigMap and reload Prometheus:

   ```bash
   make -C examples/oteldemo sync
   ```

### Change the collector bucket list

1. Extend the explicit bucket list:

   ```bash
   $EDITOR examples/oteldemo/kind/values.yaml
   ```

2. Re-render the Helm chart (idempotent on an existing cluster):

   ```bash
   make -C examples/oteldemo start-demo
   ```

3. Sync the rules and dashboards:

   ```bash
   make -C examples/oteldemo sync
   ```

### Change a dashboard

The dashboard JSON is generated from `deploy/mixins/NAME.jsonnet`, not edited directly. Replace `NAME` with the jsonnet filename stem.

1. Edit the mixin:

   ```bash
   $EDITOR deploy/mixins/NAME.jsonnet
   ```

2. Regenerate (generate + sync-legacy + rules + lint-rules):

   ```bash
   make -C deploy/mixins release
   ```

3. Push the ConfigMaps:

   ```bash
   make -C examples/oteldemo sync
   ```

### Teardown

1. Delete the kind cluster:

   ```bash
   make -C examples/oteldemo stop-demo
   ```

2. Remove the generated rules directory:

   ```bash
   make -C examples/oteldemo clean
   ```

## Reference

### SLO inventory

11 SLOs, one per spec file under `specs/`. Latency SLOs use `ratioMetric` over classic-bucket `traces_span_metrics_*` rather than `thresholdMetric`; see [Indicator shape for latency SLOs](#indicator-shape-for-latency-slos).

| SLO | Service | Type | Target | Bucket / label | Chaos flag |
|---|---|---|---|---|---|
| `ad-availability` | ad | availability | 0.99 | - | `adServiceFailure` |
| `ad-latency` | ad | latency | 0.99 | `le="2000"` | `adServiceHighCpu` |
| `cart-availability` | cart | availability | 0.99 | - | `cartServiceFailure` |
| `frontend-availability` | frontend | availability | 0.99 | - | - |
| `image-loading-latency` | image-provider | latency | 0.95 | `le="2000"` | `imageSlowLoad` |
| `order-processing-latency` | checkout | latency | 0.95 | `le="300000"` | `kafkaQueueProblems` |
| `payment-availability` | checkout | availability | 0.99 | - | `paymentServiceUnreachable` |
| `post-order-email-availability` | email | availability | 0.95 | - | `emailMemoryLeak` |
| `post-order-email-latency` | email | latency | 0.95 | `le="30000"` | `emailMemoryLeak` |
| `product-catalog-availability` | productcatalogservice | availability | 0.95 | - | `productCatalogFailure` |
| `recommendation-availability` | recommendationservice | availability | 0.95 | - | `recommendationCacheFailure` |

### Layout

The example contains these files:

```text
oteldemo/
├── kind/                              # kind cluster + Helm harness
│   ├── kind-config.yaml               # cluster spec
│   ├── kustomization.yaml
│   ├── values.yaml                    # Helm chart overrides (bucket list,
│   │                                  #   span_metrics connector wiring,
│   │                                  #   enable-feature flags)
│   ├── setup.sh                       # cluster create + helm install +
│   │                                  #   initial ConfigMap sync
│   ├── teardown.sh                    # delete kind cluster
│   └── sync.sh                        # re-apply ConfigMaps after make generate
├── rules/                             # generated YAML (removed by make clean)
├── specs/                             # 11 SLOs + 4 helper files
│   ├── services.yaml                  # inventory of demo services
│   ├── alert-conditions.yaml          # 8 reusable AlertConditions
│   ├── alert-policies.yaml            # 8 AlertPolicies wrapping them
│   ├── notification-target-engineers.yaml
│   ├── *-availability.yaml             # 7 availability SLOs
│   └── *-latency.yaml                  # 4 latency SLOs
├── Makefile                           # verify / generate / start-demo /
│                                      #   stop-demo / sync / clean
└── README.md                          # this file
```

### Make targets

The example's Makefile provides these targets:

| Target | Effect |
|---|---|
| `make verify` | Run `go run . load` over `specs/`. Validates YAML + specstore contracts. |
| `make generate` | Run `go run . generate` over `specs/`, write `rules/`. Calls `promtool check rules`. |
| `make lint-rules` | `promtool check rules` on every `rules/*.yaml`. |
| `make start-demo` | `kind/setup.sh` - creates cluster, installs chart, syncs ConfigMaps. Idempotent on an existing cluster. |
| `make stop-demo` | `kind/teardown.sh` - deletes the cluster. |
| `make sync` | `kind/sync.sh` - replaces `openslo-rules` and `openslo-dashboards` ConfigMaps (delete + create to avoid the 256 KiB annotation ceiling), reloads Prometheus. |
| `make clean` | Removes `rules/`. |

## Background

These sections explain why the dashboards look the way they do. Skim them if you're debugging; skip them if you're only deploying.

### Alerting strategy

Each SLO references 8 AlertPolicies: two severities (page, ticket), each with two paired tiers of short+long windows.

| Tier | windows | threshold | meaning |
|---|---|---|---|
| page fast | 5m AND 1h | 14.4x | short and long agree: hard spike |
| page slow | 30m AND 6h | 6x | short and long agree: sustained moderate burn |
| ticket fast | 2h AND 1d | 3x | spike worth a ticket |
| ticket slow | 6h AND 3d | 1x | the SLO is burning at exactly the budget pace |

Within a tier conditions AND. Across tiers within a severity conditions OR. So `page` fires on `(fast-5m AND fast-1h) OR (slow-30m AND slow-6h)`.

The condition name suffix `-<lookbackWindow>` is mandatory: the generator strips it to derive the tier. `burnrate-page-fast-5m` and `burnrate-page-fast-1h` both belong to tier `burnrate-page-fast` and get AND-ed. Renaming either breaks the pairing.

Conditions and policies live once in `alert-conditions.yaml` and `alert-policies.yaml`. Each SLO references the same 8 conditions, with no per-SLO alert duplication.

### Indicator shape for latency SLOs

The 4 latency SLOs use `ratioMetric(counter=true)`:

```text
good   = sum(rate(traces_span_metrics_duration_milliseconds_bucket{..., le="VALUE_MS"}[WINDOW]))
total  = sum(rate(traces_span_metrics_calls_total{...}[WINDOW]))
error  = 1 - good / total
```

Replace `VALUE_MS` with the bucket boundary in milliseconds and `WINDOW` with the recording window. The `le=` boundary must exist in the connector's bucket list. The otel-demo chart defaults miss the longer envelopes, so `kind/values.yaml` extends the bucket list with `30s`, `60s`, `120s`, and `300s`. That covers `post-order-email-latency` (`le="30000"`), `order-processing-latency` (`le="300000"`), and the shorter latency SLOs (`le="2000"`).

Why ratio over `histogram_quantile(...) > <threshold>`: Prometheus 3.x filter semantics collapses raw scalar comparisons to filter semantics, so `histogram_quantile(...) > 2000` returns the quantile unchanged, not a 0/1 series, and it can't drive a ratio SLI over a 30-day window without an explicit `bool` modifier in the comparison. Native exponential histograms have no `le="..."` series, so the per-threshold fraction can't be expressed at all. Classic-bucket ratio is the shape that reads as a continuous value across rolling windows.

### Why kind and Helm

Docker compose bind mounts struggle when the same target dir needs both upstream and custom content, or has other mounts layering in. Kubernetes ConfigMaps sidestep both. The upstream otel-demo chart ships Prometheus and Grafana with their sidecar pattern enabled, so the harness layers its ConfigMaps on without touching the chart.

### When to use this kind

`multi-window-multi-burn-rate` is the recommended SRE Workbook pattern (§ 6) for any SLO you care about. It catches sudden spikes (fast tier, short window, high multiplier) and sustained moderate burns (slow tier, long window, lower multiplier) while rejecting noise (the AND within a tier). Trade down to [`multi-burn-rate`](../multi-burn-slo/README.md) if you don't want the AND pairing; trade down further to [`burn-rate`](../api-latency-slo/README.md) for the simplest possible single-window.
