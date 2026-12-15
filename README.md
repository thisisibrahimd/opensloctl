# opensloctl

Generate Prometheus recording rules and alerting rules from OpenSLO specs. This page is for SREs and platform engineers who want to define SLOs in YAML and load Prometheus rules without writing every expression by hand. After the quick start, you can validate a spec bundle, generate one rules file per SLO, and load it into Prometheus.

Output shapes, code paths, config conventions, and example layouts can change between minor versions. Pin a specific release if you rely on opensloctl, and expect breaking changes.

Releases: <https://github.com/thisisibrahimd/opensloctl/releases> · Changelog: [CHANGELOG.md](CHANGELOG.md)

## Contents

- [Before you begin](#before-you-begin)
- [Install opensloctl](#install-opensloctl)
- [Validate and generate rules](#validate-and-generate-rules)
- [Verify the rules loaded](#verify-the-rules-loaded)
- [What gets generated](#what-gets-generated)
- [Write OpenSLO specs](#write-openslo-specs)
- [Choose an alerting strategy](#choose-an-alerting-strategy)
- [Use multi-dimensional SLIs](#use-multi-dimensional-slis)
- [Dashboards and integrity rules](#dashboards-and-integrity-rules)
- [Examples](#examples)
- [Semantic conventions](#semantic-conventions)
- [Development](#development)

## Before you begin

To follow the quick start, you need:

- `mise` or a Go toolchain to install the binary.
- `curl` and `jq` for the verification commands.
- A Prometheus instance if you want to load the generated rules.

## Install opensloctl

Install with `mise`, which pins the version in `mise.toml`:

```bash
mise use github:thisisibrahimd/opensloctl
```

Or install from source:

```bash
go install github.com/thisisibrahimd/opensloctl@latest
```

## Validate and generate rules

1. Validate the shipped example. This parses every spec in the directory and fails on bad references or thresholds:

   ```bash
   opensloctl validate -f examples/api-latency-slo
   ```

2. Generate the rules into a clean output directory:

   ```bash
   rm -rf output/ && mkdir output/
   opensloctl generate -f examples/api-latency-slo -o output/
   ls output/
   ```

   The command writes one file per SLO. For this example, the file is `api-latency-slo-rules.yaml`.

3. Copy the file into your Prometheus rules directory and reload Prometheus:

   ```bash
   opensloctl generate -f examples/api-latency-slo -o /etc/prometheus/rules/
   curl -X POST http://localhost:9090/-/reload
   ```

   Add `rule_files: [./rules/*.yaml]` to your Prometheus configuration if rules aren't loaded from that directory.

## Verify the rules loaded

1. Confirm that Prometheus picked up the rule groups:

   ```bash
   curl -s http://localhost:9090/api/v1/rules | jq '.data.groups[] | .name | select(startswith("openslo-"))'
   ```

2. Query the status metric:

   ```bash
   curl -s 'http://localhost:9090/api/v1/query?query=openslo_slo_status' | jq
   ```

   A non-empty result with values in `{0, 1, 2, 3}` means the recording rules loaded and the SLI query resolved in your Prometheus. See [Recording rules](#recording-rules) for the full set of generated metrics and [Prometheus 3.x compatibility](#prometheus-3x-compatibility) for the one Prometheus 3.x behavior that affects dashboards.

## What's next

- Read [Choose an alerting strategy](#choose-an-alerting-strategy) to pick an alert condition kind.
- Run the full [OpenTelemetry Demo example](examples/oteldemo/README.md) to see every generated rules file, dashboard, and alert in a live cluster.

## What gets generated

opensloctl writes one file per SLO, named `SLO_NAME-rules.yaml`. Replace `SLO_NAME` with the SLO's `metadata.name`. The file contains these groups:

```yaml
groups:
  - name: openslo-info-recordings-SLO_NAME
    rules: openslo_slo_info, openslo_slo_objective,
      openslo_slo_timewindow_days, openslo_slo_error_budget,
      openslo_slo_current_burn_rate, openslo_slo_period_burn_rate,
      openslo_slo_period_error_budget_remaining
  - name: openslo-sli-recordings-SLO_NAME
    rules: one openslo_sli_error_rate rule per window,
      plus openslo_sli_event_rate rules for RatioMetric SLOs
  - name: openslo-status-recordings-SLO_NAME
    rules: openslo_slo_status
  - name: openslo-alerts-SLO_NAME
    rules: one Prometheus alert per severity; present only when alertPolicies are referenced
```

For multi-dimensional SLOs, the first three groups also contain `_unlabeled` versions of their rules and sibling `label_join` rules. See [Use multi-dimensional SLIs](#use-multi-dimensional-slis).

### Recording rules

The generated recording rules are:

| Metric | Type | What it carries |
|---|---|---|
| `openslo_slo_info` | gauge (=1) | Identity record for the SLO. Carries `openslo_slo_name`, `openslo_slo_description` (folded one-liner from spec), `openslo_service_name`, `openslo_spec_version`. Demo SLOs add `chaos_flag`. |
| `openslo_slo_objective` | gauge | Spec target (for example, 0.999 for 99.9%). |
| `openslo_slo_timewindow_days` | gauge | Spec `timeWindow` expressed in days (for example, 28 for 28d). |
| `openslo_slo_error_budget` | gauge | `1 - objective` (for example, 0.001 for 99.9%). |
| `openslo_sli_error_rate_WINDOW` | gauge | SLI error rate over the named window. Windows in the default set: `5m, 30m, 1h, 3h, 6h, 1d, 3d, 7d, 28d, 30d`. |
| `openslo_sli_event_rate_WINDOW` | gauge (ratio only) | Events/sec over that window. Emitted only for `RatioMetric` SLOs since the spec exposes a `total` count query. |
| `openslo_slo_current_burn_rate` | gauge | `sli_error_rate_5m / error_budget`. Instantaneous burn rate. |
| `openslo_slo_period_burn_rate` | gauge | `sli_error_rate_<longest_window> / error_budget`. Period burn rate over the spec's `timeWindow`. |
| `openslo_slo_period_error_budget_remaining` | gauge | `clamp_min(1 - period_burn_rate, 0)`. Bounded to `[0, 1]` so dashboards don't chart large negatives. |
| `openslo_slo_status` | gauge | Categorical 0-3 health state. See [Status gauge](#status-gauge). |

In metric name patterns, `WINDOW` stands for one of the default windows listed above.

### Status gauge

`openslo_slo_status` is a single integer gauge per SLO. One lookup replaces three threshold comparisons on a dashboard:

| Value | Label | Trigger on `openslo_slo_current_burn_rate` |
|-------|--------|---|
| `0` | Healthy | `< warning` |
| `1` | Burning | `warning <= x < critical` |
| `2` | Critical | `critical <= x < breached` |
| `3` | Breached | `>= breached` |

Defaults follow Google SRE Workbook burn-rate reference points: warning = 1x, critical = 6x, breached = 14.4x. To override them per SLO, add these annotations:

```yaml
metadata:
  annotations:
    threshold.status.openslo.com/warning: "1"
    threshold.status.openslo.com/critical: "6"
    threshold.status.openslo.com/breached: "14.4"
```

Each annotation is optional; missing ones fall back to defaults independently. The resolved triple must be strictly ascending and positive; otherwise `opensloctl validate` exits 1. Scratch notes (`TODO`) don't fail validation because non-numeric values fall back silently.

### Prometheus 3.x compatibility

Every comparison inside the status block uses the `bool` modifier (`>= bool 14.4`, `< bool 6`, and so on). Without `bool`, Prometheus >= 0.19.0 applies default filter semantics at scalar operators: `(burn_rate >= 14.4)` returns the left-hand series unchanged instead of `0`/`1`, and the dashboard's `Healthy/Burning/Critical/Breached` mapping never matches. The `bool` modifier has been stable since Prometheus 0.19.0 (Oct 2015), so the rules work on every Prometheus version in practical use. Alert expressions deliberately don't use `bool` because filter semantics is what you want there. `internal/generator/prometheusgenerator.TestStatusRuleUsesBoolModifier` checks every status block for exactly 3 `>= bool` and 2 `< bool` comparisons, and no `bool` in alert blocks.

### Alert rules

When an SLO references `alertPolicies`, opensloctl groups them by `severity` and emits one Prometheus alert per severity inside `openslo-alerts-SLO_NAME`. The condition `kind` selects the strategy (see [Choose an alerting strategy](#choose-an-alerting-strategy)). The severity is carried in the `openslo_alert_severity` label, and the alert name is `{SloNamePascal}{KindPascal}{SeverityPascal}`.

Alert name length grows with the SLO name. `PostOrderEmailLatencyMultiWindowMultiBurnRatePage` is 49 characters, under the typical 63-byte Prometheus label-value cap, but a reason to keep SLO names short if you also rely on `ALERTS{alertname=...}` lookups.

## Write OpenSLO specs

OpenSLO specs are declarative YAML. opensloctl reads them and emits Prometheus rules; validation happens at load and at generate.

### Minimal SLO with an inline SLI

The following spec defines an SLO and its SLI inline:

```yaml
apiVersion: openslo/v1
kind: SLO
metadata:
  name: api-latency
spec:
  service: api-gateway
  indicator:
    metadata:
      name: api-gateway-latency-sli
    spec:
      thresholdMetric:
        metricSource:
          type: Prometheus
          spec:
            query: histogram_quantile(0.999, sum(rate(http_request_duration_seconds_bucket{job="api-gateway"}[{{.Window}}])) by (le))
  budgetingMethod: Occurrences
  timeWindow:
    - duration: 30d
      isRolling: true
  objectives:
    - displayName: "P99 latency under 500ms"
      target: 0.999
```

The `Service` definition can be inline (`spec.service: api-gateway`) or referenced (`spec.serviceRef`). Indicator definitions can be inline (`spec.indicator`) or referenced (`spec.indicatorRef`). Each SLO's spec author owns the 0-1 shape of the SLI. opensloctl passes PromQL through verbatim, so `thresholdMetric` queries must already return 0/1 per cycle, or `ratioMetric` must give a [0,1] fraction in the multi-window. Use `ratioMetric(counter=true)` when you can express good/total through a classic bucket and calls series.

### Multi-line queries

`{{.Window}}` is templated per recording window. To keep a multi-line query, use a YAML block scalar (`|`):

```yaml
- record: openslo_sli_error_rate_5m
  expr: |
    histogram_quantile(0.999,
      sum(rate(http_request_duration_seconds_bucket{job="api-gateway"}[5m])) by (le))
```

### Wire alert conditions and policies

Define an `AlertCondition` and an `AlertPolicy`:

```yaml
apiVersion: openslo/v1
kind: AlertCondition
metadata:
  name: api-latency-page
spec:
  severity: page
  condition:
    kind: burn-rate
    op: gte
    threshold: 14.4
    lookbackWindow: 5m
    alertAfter: 2m           # optional -> Prom `for:`
---
apiVersion: openslo/v1
kind: AlertPolicy
metadata:
  name: api-latency-page
spec:
  description: Page tier (5m window)
  alertWhenBreaching: true
  conditions:
    - conditionRef: api-latency-page   # exactly one; SDK enforces this
  notificationTargets:
    - targetRef: oncall-pagerduty
```

Then reference the policies from the SLO:

```yaml
spec:
  ...
  alertPolicies:
    - alertPolicyRef: api-latency-page
    - alertPolicyRef: api-latency-ticket
```

OpenSLO SDK v0.9.2 enforces `SliceLength(1,1)` on `AlertPolicy.Spec.Conditions`. Use multiple `AlertPolicy` objects, one per condition, to orchestrate OR/AND across tiers and windows.

### Validation

opensloctl fails fast on load and on generate. These are the rejected cases:

- Unknown `condition.kind` values
- `error-rate` thresholds outside `(0, 1]`
- `burn-rate`, `multi-burn-rate`, `multi-window-multi-burn-rate` thresholds <= 0
- `multi-burn-rate` with fewer than 2 conditions per severity
- `multi-window-multi-burn-rate` with fewer than 2 tiers per severity
- `multi-window-multi-burn-rate` tier with only 1 condition (need short+long pair)
- `multi-window-multi-burn-rate` tier with non-matching thresholds across conditions
- `multi-window-multi-burn-rate` condition name that doesn't end in `-<lookbackWindow>`
- Unresolved refs anywhere in the SLO -> AlertPolicy -> AlertCondition -> AlertNotificationTarget graph
- Label names containing hyphens (Prometheus requires `[a-zA-Z_][a-zA-Z0-9_]*` - use underscores)
- Multi-value labels (more than one entry per label key)

Ref errors look like the following and exit 1:

```text
unresolved references: [unresolved ref: SLO "api-latency" references Service "missing-svc" not found]
```

`loadSpecs` in `pkg/specstore/specstore.go` logs `slog.Warn` for every file that fails to decode and returns a non-nil error from `GetSpecs`, so silent skips are gone. `make verify` or any `validate` run surfaces every off-shape file.

## Choose an alerting strategy

opensloctl generates Prometheus alerting rules from OpenSLO `AlertCondition` and `AlertPolicy` specs. The condition's `kind` picks one of four strategies inspired by the [Google SRE Workbook alerting on SLOs](https://sre.google/workbook/alerting-on-slos/) chapters. Pick the one that matches how aggressively you want to be paged.

Indicators can be inlined on the SLO (`spec.indicator: ...`) or referenced through `spec.indicatorRef`. Referenced SLIs are resolved at generation time and treated as if they were inlined. Inline takes precedence when both are set.

The OpenSLO SDK only models the legacy `burnrate` kind. opensloctl accepts the four kebab-case names below plus `burnrate` for back-compat; `burnrate` maps to `multi-window-multi-burn-rate` with a one-shot warning at generation time.

### Compare strategies

| Kind | SRE workbook | Used for |
|---|---|---|
| `error-rate` | §§ 1-3 | Raw SLI error rate vs an absolute threshold (for example, 0.001 for a 99.9% SLO). One alert per severity; the simplest possible setup. |
| `burn-rate` | § 4 | Single-window burn rate multiplier over the error budget. One alert per severity. |
| `multi-burn-rate` | § 5 | Two or more burn rate windows OR-ed. Each condition contributes one expression; no short/long pairing. |
| `multi-window-multi-burn-rate` | § 6 | Short+long window pairs AND-ed within a tier, OR-ed across tiers. Recommended when you can afford two windows per tier. |

### error-rate

Compares the SLI error rate directly to an absolute threshold. One condition per severity, no tiering.

```yaml
apiVersion: openslo/v1
kind: AlertCondition
metadata:
  name: api-latency-page
spec:
  severity: page
  condition:
    kind: error-rate
    op: gte
    threshold: 0.001         # 1 - 0.999 for a 99.9% SLO
    lookbackWindow: 5m
    alertAfter: 2m
```

Generates:

```yaml
- alert: ApiLatencyErrorRatePage
  expr: |-
    (
    openslo_sli_error_rate_5m{openslo_slo_name="api-latency"} >= 0.001000)
  for: 2m
  labels:
    openslo_alert_severity: page
    openslo_slo_name: api-latency
```

### burn-rate

Single-window burn rate multiplier over the error budget. One alert per severity; the simplest meaningful burn alert.

```yaml
apiVersion: openslo/v1
kind: AlertCondition
metadata:
  name: checkout-page
spec:
  severity: page
  condition:
    kind: burn-rate
    op: gte
    threshold: 14.4
    lookbackWindow: 5m
    alertAfter: 2m
```

Generates:

```yaml
- alert: CheckoutBurnRatePage
  expr: |-
    (
    openslo_sli_error_rate_5m{openslo_slo_name="checkout"} / (1 - openslo_slo_objective{openslo_slo_name="checkout"}) >= 14.400000)
  for: 2m
  labels:
    openslo_alert_severity: page
    openslo_slo_name: checkout
```

### multi-burn-rate

Two or more burn rate windows OR-ed per severity. No short/long AND pairing: each condition contributes one expression and the alert fires when any condition fires.

```yaml
# alert-condition-page-36x.yaml
- severity: page
  condition:
    kind: multi-burn-rate
    threshold: 36
    lookbackWindow: 5m
---
# alert-condition-page-6x.yaml
- severity: page
  condition:
    kind: multi-burn-rate
    threshold: 6
    lookbackWindow: 30m
```

Generates (conditions OR-ed per severity):

```yaml
- alert: ApiLatencyMultiBurnRatePage
  expr: |-
    (
    openslo_sli_error_rate_5m{openslo_slo_name="api-latency"} / (1 - openslo_slo_objective{openslo_slo_name="api-latency"}) >= 36.000000)
    or
    (
    openslo_sli_error_rate_30m{openslo_slo_name="api-latency"} / (1 - openslo_slo_objective{openslo_slo_name="api-latency"}) >= 6.000000)
  labels:
    openslo_alert_severity: page
    openslo_slo_name: api-latency
```

Each severity needs at least 2 conditions. If you want only one threshold, use `burn-rate` instead.

### multi-window-multi-burn-rate

Short + long window pairs AND-ed within a tier, OR-ed across tiers. The fast/slow tiered setup is what the workbook recommends for production.

```yaml
# Tier 1: fast burn - catches a sudden spike
- name: page-fast-5m      # tier "page-fast" (strip "-5m" suffix)
  severity: page
  condition:
    kind: multi-window-multi-burn-rate
    threshold: 14.4
    lookbackWindow: 5m
    alertAfter: 2m
- name: page-fast-1h      # tier "page-fast" (strip "-1h" suffix)
  severity: page
  condition:
    kind: multi-window-multi-burn-rate
    threshold: 14.4        # same threshold as 5m
    lookbackWindow: 1h
    alertAfter: 2m

# Tier 2: slow burn - catches sustained degradation
- name: page-slow-30m     # tier "page-slow"
  severity: page
  condition:
    kind: multi-window-multi-burn-rate
    threshold: 6
    lookbackWindow: 30m
    alertAfter: 5m
- name: page-slow-6h      # tier "page-slow"
  severity: page
  condition:
    kind: multi-window-multi-burn-rate
    threshold: 6
    lookbackWindow: 6h
    alertAfter: 5m
```

Generates (AND in tier, OR across tiers):

```yaml
- alert: ApiLatencyMultiWindowMultiBurnRatePage
  expr: |-
    (
    openslo_sli_error_rate_5m{openslo_slo_name="api-latency"} / (1 - openslo_slo_objective{openslo_slo_name="api-latency"}) >= 14.400000
    and
    openslo_sli_error_rate_1h{openslo_slo_name="api-latency"} / (1 - openslo_slo_objective{openslo_slo_name="api-latency"}) >= 14.400000)
    or
    (
    openslo_sli_error_rate_30m{openslo_slo_name="api-latency"} / (1 - openslo_slo_objective{openslo_slo_name="api-latency"}) >= 6.000000
    and
    openslo_sli_error_rate_6h{openslo_slo_name="api-latency"} / (1 - openslo_slo_objective{openslo_slo_name="api-latency"}) >= 6.000000)
  for: 2m
  labels:
    openslo_alert_severity: page
    openslo_slo_name: api-latency
```

The generator enforces these structural rules:

- At least 2 tiers per severity (fast + slow, or any other split).
- At least 2 conditions per tier (short + long window) sharing the same threshold.
- Condition names must end in `-<lookbackWindow>` so the generator can derive the tier. `page-fast-5m` and `page-fast-1h` both belong to tier `page-fast` and get AND-ed. Renaming either breaks the pairing.

Burn rate exhaustion at common SLO targets:

| Burn | 99.9% SLO (0.1% budget) | 95% SLO (5% budget) |
|---|---|---|
| 14.4x | ~2 hours | ~3.3 days |
| 6x   | ~5 hours | ~8.3 days |
| 3x   | ~10 hours | ~16.7 days |
| 1x   | ~30 days (full period) | ~30 days (full period) |

### Alert naming

Names are PascalCase with no separators: `{SloNamePascal}{KindPascal}{SeverityPascal}`.

| Kind | Example alert name |
|---|---|
| `error-rate` | `AdAvailabilityErrorRatePage` |
| `burn-rate` | `CheckoutBurnRatePage` |
| `multi-burn-rate` | `ApiLatencyMultiBurnRatePage` |
| `multi-window-multi-burn-rate` | `AdAvailabilityMultiWindowMultiBurnRatePage` |

All alerts for one SLO go to a single rule group, `openslo-alerts-SLO_NAME`. The severity is also carried in the `openslo_alert_severity` label, so Prometheus and Alertmanager routing still match.

### Field reference

| Field | Required | Where | Notes |
|---|---|---|---|
| `kind` | yes | `spec.condition.kind` | One of `error-rate`, `burn-rate`, `multi-burn-rate`, `multi-window-multi-burn-rate` (legacy `burnrate` accepted) |
| `op` | yes | `spec.condition.op` | `gte` / `gt` / `lte` / `lt`. Defaults to `gte`. Operator is non-strict by default (`gte` means `>=`); switch to `gt` if your math requires strict. |
| `threshold` | yes | `spec.condition.threshold` | Absolute (error-rate, must be in `(0, 1]`) or burn multiplier (burn-rate families, must be `> 0`) |
| `lookbackWindow` | yes | `spec.condition.lookbackWindow` | Window duration (for example, `5m`, `1h`, `6h`) |
| `alertAfter` | no | `spec.condition.alertAfter` | Maps to Prometheus `for:` |
| `severity` | yes | `spec.severity` | `page`, `ticket`, or any custom string (carried in the alert label) |

## Use multi-dimensional SLIs

Use this when you want one SLO to drive many parallel alert series, one per value of a chosen Prometheus label. Set two annotations on the SLO's `metadata.annotations`:

| Annotation | Required | Role |
|---|---|---|
| `multi-dimensional-sli.openslo.com/label` | yes | The Prometheus label whose value is joined into `openslo_slo_name` to produce one series per value |
| `multi-dimensional-sli.openslo.com/dimensions` | info only | Human-readable list of dimension values; not consumed by the generator |

When both annotations are set, the generator emits two layers of recording rules for the SLO:

1. Base `_unlabeled` recordings for `openslo_slo_info`, `openslo_slo_objective`, `openslo_slo_timewindow_days`, `openslo_slo_error_budget`, `openslo_slo_current_burn_rate`, `openslo_slo_period_burn_rate`, `openslo_slo_period_error_budget_remaining`, every `openslo_sli_error_rate_*`, and `openslo_slo_status`. They carry only `openslo_slo_name` and `openslo_spec_version` labels; the chosen dimension label flows through from the underlying source query's series.
2. Sibling `label_join` rules that join the value of the chosen dimension label into `openslo_slo_name` with `-` as the separator, producing one series per dimension value.

After Prometheus evaluates the rules:

```text
openslo_slo_current_burn_rate{openslo_slo_name="account-api-latency"}      = 0.2
openslo_slo_current_burn_rate{openslo_slo_name="checkout-api-latency"}     = 1.4
openslo_slo_current_burn_rate{openslo_slo_name="recommendation-api-latency"} = 4.7
```

`openslo_slo_current_burn_rate` is one example. Every base metric above gets the same fan-out. Same SLO target, same alert policies, but three independently firing series. Page on whichever dimension crosses 14.4x; the spec author writes the SLI once.

Working example: [`examples/multi-dim-slo/`](examples/multi-dim-slo/).

### When to use

Use multi-dimensional SLIs when:

- The underlying metric already splits by a label and you want shared target definitions across all series.
- Alert routing benefits from per-dimension firing rather than aggregate (per-caller-service paging, per-region escalation).
- You want per-dimension burn dashboards without writing one SLO per dimension.

Skip them when:

- The cardinal label is unbounded (`user_id`, raw trace IDs). Recording-rule count grows linearly with cardinality and burns Prometheus.
- You only care about the aggregate across all series. A regular single-dim SLO is simpler.

### Trade-offs

- Recording rule count grows linearly with the cardinality of the chosen label. Bounded labels with a known max (caller services, regions, routes) work well.
- The dimension value is embedded in `openslo_slo_name` rather than as a separate label, so dashboard queries must filter by prefix match (`openslo_slo_name=~"account-.*-api-latency$"`) or use the original source label.
- Alert names span all dimension values; the `openslo_alert_severity` label distinguishes severities.

## Dashboards and integrity rules

Three artifacts ship alongside the rules in `deploy/`.

### Dashboard JSON

Two Grafana dashboards auto-provision through the standard sidecar pattern: the `openslo-dashboards` ConfigMap with the `grafana_dashboard=1` label.

| Dashboard | Contents |
|---|---|
| `openslo-list.json` (`OpenSLO - Manage SLOs`) | One row per SLO with columns: SLO name, Objective %, Period SLI (30d), Status (0-3 categorical), Budget Left %. Color-coded Status + Budget cells. |
| `openslo-detail.json` (`OpenSLO - SLO detail`) | Drilled-in view: header (name/description/target), SLI 28d timeseries + stat, Error Budget Burndown timeseries + 28d Remaining stat (percent), Error Budget Burn Rate timeseries + Current Burn Rate stat (multiplier), SLO target stat. |

Both use the `datasource` and `slo` variables. Drill from the list by clicking a row. For a reading guide through the otel-demo end-to-end flow, see [Read the SLOs](examples/oteldemo/README.md#read-the-slos).

### Grafonnet mixins

The mixins are the source of truth. Don't hand-edit `deploy/dashboards/*.json`; the next `make release` overwrites them. Edit the jsonnet files and run `make -C deploy/mixins release` (regenerate + sync-legacy + render integrity rules + lint-rules). The vendor directory is `tmp/grafonnet-vendor/`; Grafana tooling populates it, so you can safely re-bootstrap it.

### Integrity rules

`deploy/rules/openslo-integrity-rules.yaml` contains one recording rule and one alert that catch spec drift: an SLO that the generator knows about but whose `openslo_sli_error_rate_5m` series has no samples for the last 10 minutes.

```text
openslo_slo_metric_missing{openslo_slo_name="..."} == 1   # offending SLOs
OpenSloSpecDrift { openslo_slo_name="..." } fire           # page severity, after 10m confirm
```

The `deploy/rules/` ConfigMap ships it; `make -C examples/oteldemo sync` mounts both rules and dashboards. The fix path is in the alert's `description` annotation.

## Examples

Six examples ship with the repo. Five are minimal spec bundles; one (`oteldemo/`) is a full kind + Helm deployment of the OpenTelemetry Demo with these rules and dashboards.

| Directory | Strategy | Has Makefile | Has kind harness |
|---|---|---|---|
| `examples/api-latency-slo/` | `burn-rate` | no | no |
| `examples/error-budget-slo/` | `burn-rate` | no | no |
| `examples/error-rate-slo/` | `error-rate` | no | no |
| `examples/multi-burn-slo/` | `multi-burn-rate` | no | no |
| `examples/multi-dim-slo/` | `burn-rate` + multi-dim annotation | no | no |
| `examples/oteldemo/` | `multi-window-multi-burn-rate` across 11 SLOs | yes | yes |

The five minimal examples call `opensloctl` directly. To check specs without writing files, run:

```bash
opensloctl validate -f examples/api-latency-slo
opensloctl validate -f examples/error-rate-slo
opensloctl validate -f examples/multi-burn-slo
opensloctl validate -f examples/multi-dim-slo
opensloctl validate -f examples/oteldemo/specs
```

To generate rules, run:

```bash
rm -rf output/ && mkdir output/
opensloctl generate -f examples/api-latency-slo -o output/
opensloctl generate -f examples/error-rate-slo -o output/
opensloctl generate -f examples/multi-burn-slo -o output/
opensloctl generate -f examples/multi-dim-slo -o output/
opensloctl generate -r -f examples/oteldemo/specs -o output/
ls output/
```

Each example ships a directory-specific README. The oteldemo README covers the deploy and dashboard reading flow; the others restate the strategy and file layout for their bundle. The `oteldemo/` example is the only one with an end-to-end harness: kind cluster, Helm chart install, ConfigMap sync, chaos flags, and 11 real SLOs. Start there if you want to see every generated artifact in a live cluster.

## Semantic conventions

opensloctl defines a registry of SLO telemetry metrics and attributes. The registry lives in `semconv/registry/` and generates `pkg/semconv/semconv_gen.go` (auto-generated, don't hand-edit).

### Attributes

| Attribute | Type | Description |
|---|---|---|
| `openslo.slo.name` | string | The SLO name |
| `openslo.slo.description` | string | SLO description, folded to a single line |
| `openslo.spec.version` | string | OpenSLO API version of the spec |
| `openslo.service.name` | string | Service the SLO belongs to (matches the `Service` spec) |
| `openslo.alert.severity` | string | Alert severity (`page`, `ticket`, and so on) on alert rules |
| `openslo.notification.target` | string | Notification target carried on alert rules (for example, `pagerduty`, `eng-team`) |

The `chaos_flag` label is demo only and isn't in the registry. The generator emits it and the `openslo_slo_description` label on `openslo_slo_info`, with values taken from the spec.

Deprecated attributes, still emitted as Go constants for back-compat and marked `deprecated.reason: obsoleted` in the registry:

| Attribute | Type | Reason |
|---|---|---|
| `openslo.objective.decimal` | double | Replaced by the `openslo_slo_objective` recording rule. |
| `openslo.objective.percent` | double | Replaced by the `openslo_slo_objective` recording rule. |
| `openslo.timewindow.duration` | string | Encoded in the SLI error-rate windowed recording rules. |

### Metrics

All metrics below carry `openslo.slo.name` and `openslo.spec.version` unless noted. Units are dimensionless (`1`); alert thresholds carry the units, not the metric.

The SLO metrics are:

| Metric | Description |
|---|---|
| `openslo.slo.info` | Identifies the existence of an SLO. Always value 1. |
| `openslo.slo.objective` | Target SLI objective (for example, 0.999 for 99.9%). |
| `openslo.slo.timewindow_days` | Spec `timeWindow` expressed in days. |
| `openslo.slo.error_budget` | `1 - objective`. |
| `openslo.slo.current_burn_rate` | `openslo_sli_error_rate_5m / error_budget`. |
| `openslo.slo.period_burn_rate` | `openslo_sli_error_rate_<longest> / error_budget`. Emitted when an SLO time window matches the multi-window set. |
| `openslo.slo.period_error_budget_remaining` | `clamp_min(1 - period_burn_rate, 0)`. |
| `openslo.slo.status` | Categorical health state. 0=Healthy, 1=Burning, 2=Critical, 3=Breached. See [Status gauge](#status-gauge). |

The SLI error rate metrics `openslo.sli.error_rate_5m` through `_30d` carry the SLI error rate over each multi-window. Windows: `5m, 30m, 1h, 3h, 6h, 1d, 3d, 7d, 28d, 30d`.

The SLI event rate metrics `openslo.sli.event_rate_5m` through `_30d` carry events per second over each multi-window. They're emitted only for `RatioMetric` SLIs since the spec exposes a `total` count query. Use them in dashboards to interpret error-budget burn in absolute event-volume terms. `thresholdMetric` (histogram-style) SLIs don't emit this metric.

### Manage the registry

The semantic convention registry is managed with [OpenTelemetry Weaver](https://github.com/open-telemetry/weaver). The sources and generated files are:

| Item | Path |
|---|---|
| Registry source (YAML definitions for attributes and metrics) | `semconv/registry/` |
| Generated Go constants | `pkg/semconv/semconv_gen.go` |
| MiniJinja templates | `semconv/templates/go/` |

Run these commands from the repository root:

```bash
make semconv-generate
make semconv-check
make semconv-stats
make semconv-json
make semconv-diff BASE=BASE_REF
```

Replace `BASE_REF` with the git ref to compare against. `semconv-generate` turns registry YAML into `pkg/semconv/semconv_gen.go`, `semconv-check` validates the registry schema, `semconv-stats` shows registry statistics, `semconv-json` outputs the registry JSON schema, and `semconv-diff` detects breaking changes against the base ref.

### Consume the registry

If your project also uses OpenTelemetry Weaver, depend on this registry directly. Add it to your `manifest.yaml`:

```yaml
schema_url: https://your-org.com/schemas/your-app/v1.0.0

dependencies:
  - schema_url: https://openslo.com/schemas/v1.0.0
    registry_path: https://github.com/thisisibrahimd/opensloctl.git[semconv/registry]
```

Then reference the attributes in your own metrics:

```yaml
metrics:
  - name: myapp.slo.burn_rate
    instrument: gauge
    unit: "1"
    stability: development
    brief: Current error budget burn rate.
    attributes:
      - ref: openslo.slo.name
        requirement_level: required
      - ref: openslo.spec.version
        requirement_level: required
```

If you don't use Weaver, the Go constants are available at `github.com/thisisibrahimd/opensloctl/pkg/semconv`:

```go
import "github.com/thisisibrahimd/opensloctl/pkg/semconv"

meter.Float64ObservableGauge(semconv.METRIC_OPENSLO_SLO_INFO)
gauge := meter.Float64ObservableGauge(semconv.METRIC_OPENSLO_SLO_STATUS,
    api.WithDescription("SLO categorical health state"))
```

## Development

### Toolchain

This project uses [mise](https://mise.jdx.dev/) to manage tool versions. `mise.toml` declares `go = "1.26"` (the version releases are built and tested against); `go.mod` declares `go 1.25.5` as the minimum supported version.

1. Install the tools once:

   ```bash
   mise install
   ```

2. Run the developer commands you need:

   ```bash
   make build
   make test
   make lint
   make tidy
   ```

3. Validate and generate rules when you change the templates:

   ```bash
   go run . validate -f examples/oteldemo/specs
   make generate FILE=examples/oteldemo/specs OUTPUT=examples/oteldemo/rules
   ```

4. Regenerate semantic conventions or dashboards:

   ```bash
   make semconv-generate
   make semconv-check
   make -C deploy/mixins release
   ```

5. Update snapshot fixtures after intentional generator changes:

   ```bash
   go test ./internal/generator/prometheusgenerator/... -update
   ```

`make -C deploy/mixins release` also pushes JSON to `deploy/dashboards` and renders the integrity rules.

### Repository layout

| Path | Purpose |
|---|---|
| `main.go` -> `cmd.Execute()` | single CLI entrypoint |
| `pkg/specstore/specstore.go` | load YAML through `openslosdk.Decode`, sort into typed structs |
| `internal/generator/generator.go` | `Generator` interface |
| `internal/generator/prometheusgenerator/` | template + sprig rendering; emits the unified `SLO_NAME-rules.yaml` |
| `internal/feature/feature.go` | feature flag handling |
| `pkg/semconv/semconv_gen.go` | auto-generated, don't edit |
| `pkg/util/file.go` | recursive YAML/YML file discovery |
| `semconv/registry/` | OTel Weaver YAML for metrics + attributes |
| `semconv/templates/go/` | MiniJinja templates for codegen |
| `examples/<kind>-slo/` | the six spec bundles |
| `deploy/dashboards/` | repo-root Grafana dashboards (regenerated from `deploy/mixins/`) |
| `deploy/mixins/` | grafonnet source for the dashboards + integrity rules |
| `deploy/rules/` | rendered integrity rules (subset of rules CM payload) |
| `CHANGELOG.md` | per-release change log |
