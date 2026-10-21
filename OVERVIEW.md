# ratelimit — Overview

- **Purpose**: Pryon's packaging/deployment fork of the Envoy/Lyft **ratelimit** service — a Go/gRPC global rate-limiting service. Callers (Envoy proxies and Pryon services) submit a `domain` plus a set of `descriptors`, and the service returns an OK/OVER_LIMIT decision by composing a Redis cache key and checking it against configured limits. This repo does **not** contain the Go source for the ratelimit binary; the binary ships in an upstream Chainguard image. The repo's job is to (a) carry Pryon's rate-limit configuration (org/subject/api descriptor limits), (b) wrap the upstream binary in a hardened FIPS container image, and (c) package and publish a Helm chart for deployment into Pryon clusters.

- **Tech Stack**:
  - **Service runtime** (upstream, not in-repo): Go / gRPC implementing Envoy's `envoy.service.ratelimit.v3` RLS proto; uses `lyft/goruntime` for on-disk config loading and Redis as the limit store. statsd for metrics (disabled here, `USE_STATSD=false`).
  - **Container**: Docker, multi-stage `ratelimit.Dockerfile`. Base images are Chainguard FIPS images from `us-docker.pkg.dev/operations-214718/chainguarddirect/pryoninc.com` (`envoy-ratelimit-fips`, `busybox-fips`). Distroless / no shell; runs as non-root `pryon` user.
  - **Packaging**: Helm v2 charts, `yq`-driven version templating, OCI Helm registry.
  - **CI**: Bitbucket Pipelines (`bitbucket-pipelines.yml`) using a `gcloud-sdk-plus` image; Snyk container scanning + Pryon `vulnscan` pipe.
  - **Config language**: ratelimit YAML descriptor format (`domain` + nested `descriptors` with `rate_limit: {unit, requests_per_unit}`).

- **Architecture & Key Components**:
  - **`ratelimit.Dockerfile`** — two-stage build. Stage `upstream` is the Chainguard `envoy-ratelimit-fips` image; the `/bin/ratelimit` binary is copied into a `busybox-fips` runtime image. Adds `pryon`/`pryong` user+group, creates `/ratelimit/config`, and sets `ENTRYPOINT ["/bin/ratelimit"]`. Config is injected at runtime by Helm, not baked in.
  - **`helm/ratelimit/`** — the deployable chart:
    - `Chart_template.yaml` — depends on the `pryon-microservice` library subchart (`oci://us-docker.pkg.dev/operations-214718/pryon-helm-charts`, v0.48.0-1386). Version is filled in by the build.
    - `values_template.yaml` — the substantive config. Defines image, `fullnameOverride: int-ratelimit`, REST (8080) + gRPC (8082) ports, Istio ingress routes, resources (150Mi req / 300Mi limit), and the live `ratelimitConfig.data.config.yaml` (domain `pryon_ratelimit` with nested `org → subject → api` limits at 800/600/400 r/min). `serviceEnvVars` point ratelimit at Redis (`pryon-db-redis-master.pryon.svc.cluster.local:6379`) and set `RUNTIME_ROOT=/`, `RUNTIME_SUBDIRECTORY=ratelimit`. Config is mounted via a `subPath` volumeMount (no init container needed for the shell-less image).
    - `templates/configmap.yaml` — renders `ratelimitConfig.data` into a ConfigMap (the `pryon-microservice` library only renders its own ConfigMap when `configMap.data` is set, hence `configMap: {}`).
    - `templates/service.yaml` — single line `{{ include "pryonmicroservice.microservice" . }}`; all Deployment/Service/etc. rendering is delegated to the `pryon-microservice` library chart.
    - `Makefile` + `update-template-charts.sh` — version, build (`helm dep build` + `helm package` + `helm lint`), and push to the OCI registry.
  - **`pryon_orglimits.yaml`** — a standalone descriptor config for domain `pryon_ratelimit_orgs` (org 400 r/min, subject 200 r/min). Appears to be an alternate/legacy org-level limit set (not the one wired into `values_template.yaml`).
  - **`build-system/`** — shared shell tooling: `set-version.sh` (computes `DOCKER_TAG`/`HELM_TAG` from semver + build number), `increment-build.sh`, `docker-build.sh` (builds + tags + pushes the image, writes `image_path`).
  - **`Makefile`** (root) — top-level targets: `auth` (helm registry login via GKE token), `build-img` (build container), `helm`/`helm-build`/`helm-push`, `version`, `increment-build`, `show-tags`.

- **Directory Guide**:
  - `helm/` — Helm chart(s); the deployment artifact.
  - `build-system/` — versioning + docker build shell scripts shared with CI.
  - `ratelimit.Dockerfile` — container image definition.
  - `pryon_orglimits.yaml` — alternate org-limit descriptor config.
  - `README.md` — upstream Envoy/Lyft ratelimit docs (config format, Redis, statsd, ports, local dev) — mostly inherited from upstream; describes the binary's behavior, not Pryon specifics.
  - `bitbucket-pipelines.yml` — CI.
  - `build-system.env` — `SEMVER_MAJOR=0`; minor set only on support-release branches.
  - No `*.go`, `go.mod`, `vendor/`, or `proto/` in this repo — the service code lives upstream.

- **Relationships & Dependencies**:
  - **Upstream (needs)**:
    - Chainguard FIPS images `envoy-ratelimit-fips` and `busybox-fips` (Pryon mirror in `us-docker.pkg.dev/operations-214718/chainguarddirect/pryoninc.com`) — evidence: `ratelimit.Dockerfile`.
    - `pryon-microservice` Helm library subchart from the Pryon OCI Helm registry — evidence: `Chart_template.yaml` dependency. This repo inherits Deployment/Service/VirtualService rendering from it.
    - **Redis** at `pryon-db-redis-master.pryon.svc.cluster.local:6379` (the `pryon` namespace's shared Redis) for limit counters — evidence: `serviceEnvVars.REDIS_URL`.
    - GCP Artifact Registry (`us-docker.pkg.dev/operations-214718/...`) for images + helm charts; auth via `gcloud` application-default token — evidence: `Makefile auth`, helm `Makefile`.
  - **Downstream (consumed by)**: Envoy/Istio proxies and Pryon platform services that perform global rate limiting via the Envoy RLS gRPC API on port 8082 (REST on 8080). The `org`/`subject`/`api` descriptor keys imply Pryon's API gateway / per-tenant request limiting is the primary consumer (inferred from descriptor naming and Istio `ingress` config). The chart is published to the Pryon Helm registry and **likely** pulled into an umbrella/platform deployment (e.g. `integration` / `pops-platform` repos, as referenced in the connectors monorepo's `pryon-infra-deploy` skill) — inferred, not directly evidenced in this repo.
  - **External systems**: Bitbucket Cloud (`bitbucket.org:pryoninc/ratelimit.git`) for source + CI; Snyk for vuln scanning.
  - **Sibling repos**: most closely related to Pryon's Helm/infra and gateway tooling rather than the connectors monorepo. No direct code dependency on `pryonapis`, `schemas`, etc.

- **Build / Run / Test**:
  - **Build image**: `make build-img` → runs `build-system/docker-build.sh` with `IMAGES=ratelimit`, `DOCKER_ENDPOINT=us-docker.pkg.dev`, `DOCKER_BUILDKIT=0`.
  - **Build + push helm**: `make helm` (= `auth` + version + build) then `make helm-push`. `make auth` logs into the helm registry with a GKE/gcloud token.
  - **Versioning**: `make version` / `make increment-build` via `build-system/*.sh`; `make show-tags` lists semver tags.
  - **Local dev / tests** (upstream binary, per `README.md`): requires Go + two local `redis-server` instances on 6379/6380; `make bootstrap`, `make compile` (`GOOS=linux make compile` for cross-build), `make tests`. NOTE: these upstream-oriented targets are documented in README but are **not** present in this repo's root `Makefile` — they apply when working against the upstream source tree, not this packaging fork.
  - `docker-compose up` / `docker-compose -f docker-compose-example.yml up` are described in README but the compose files are not checked into this repo (inherited upstream docs).

- **Deployment**:
  - Ships as (1) a container image and (2) a Helm chart, both pushed to GCP Artifact Registry (`us-docker.pkg.dev/operations-214718`). CI (`bitbucket-pipelines.yml`): on PRs it builds the image + helm chart and pushes helm; on `main`/`release/*` it increments the build version, builds image + helm in parallel, then pushes helm. Image tags/helm versions are derived by `build-system/set-version.sh`.
  - Runtime: deployed via the `pryon-microservice` Helm library into (likely) the `pryon` namespace; rate-limit config delivered as a ConfigMap mounted at `/ratelimit/config/config.yaml`; talks to in-cluster Redis. Exposed through Istio (`ingress.gateways/hosts`, REST 8080 / gRPC 8082).

- **Notes & Gotchas**:
  - **No service source code here.** The Go/gRPC ratelimit binary is upstream (Envoy/Lyft) and arrives via the Chainguard image; this repo only configures, containerizes, and packages it. README.md is largely upstream documentation and describes the binary, not Pryon's deployment.
  - **Distroless, shell-less runtime image** — you cannot use a `/bin/sh -c` command wrapper; config must be mounted directly (done via `subPath` volumeMount). Documented inline in `values_template.yaml`.
  - **`subPath` ConfigMap mounts do not hot-reload** — changing `ratelimitConfig` requires a pod restart (noted in values comments). This partly defeats ratelimit's `goruntime` live-reload.
  - **`configMap: {}` must remain present** — the `pryon-microservice` library reads `.Values.configMap.data` unguarded; removing the key causes a nil-pointer render error.
  - **Two config files exist** with different domains/limits: `helm/ratelimit/values_template.yaml` (domain `pryon_ratelimit`, the deployed one) vs. `pryon_orglimits.yaml` (domain `pryon_ratelimit_orgs`). Confirm which is authoritative before editing limits.
  - **GCP auth required** for both helm and image registry operations (`gcloud` application-default credentials → `helm registry login`).
  - Private registries throughout — image base and helm dependency both live in `us-docker.pkg.dev/operations-214718`.
