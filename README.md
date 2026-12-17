# Hello API: DevOps assignment

A small Go API, taken to production with high availability, scalability and security in mind. The original brief is in [docs/assignment.md](docs/assignment.md).

```mermaid
flowchart LR
  dev[Developer] -->|push| gh[GitHub]
  gh -->|test, scan, build| hub[Docker Hub]
  gh -->|commit new image tag| gh
  argo[ArgoCD] -->|watch Git| gh
  argo -->|sync| app[hello-api pods]
  hub -->|pull| app
  app -->|metrics, traces, logs| alloy[Alloy]
  alloy --> mimir[Mimir] & tempo[Tempo] & loki[Loki]
  mimir & tempo & loki --> grafana[Grafana]
```

| # | Task | Where |
|---|---|---|
| 1 | Dockerfile | [Dockerfile](Dockerfile), [.dockerignore](.dockerignore) |
| 2 | Image | [simonnawapon/hello-api](https://hub.docker.com/r/simonnawapon/hello-api) |
| 3 | Kustomize | [deploy/](deploy) |
| 4 | GKE with Terraform | [infra/terraform/](infra/terraform) |
| 5 | ArgoCD | [gitops/](gitops) |
| 6 | Observability (LGTM) | [observability/](observability) |
| 7 | CI/CD | [.github/workflows/](.github/workflows) |
| 8 | Ansible | [ansible/](ansible) |

**What was run for real:** everything except the Terraform, on a local three-node k3d cluster. The Terraform passes validation, linting, security scanning and tests with a mocked provider, but it was never applied to Google Cloud. Quotas, API behaviour and Workload Identity at runtime are therefore unproven.

## Try it locally

Needs Docker with about 8 GB of memory, `k3d`, `kubectl` and `openssl`.

```bash
./hack/bootstrap-local.sh
kubectl --context k3d-hello -n argocd get applications --watch   # wait for Synced, Healthy

kubectl --context k3d-hello -n hello-api port-forward svc/hello-api 8080:80
curl 'http://localhost:8080/?name=DevOps'                         # Hello DevOps

k3d cluster delete hello                                          # clean up
```

## Changes to the application

The `Hello <name>` response is the same. These were added because the tasks depend on them:

- `/healthz` and `/readyz` for health probes.
- Graceful shutdown: on SIGTERM the app fails readiness, serves for 5 more seconds, then finishes running requests.
- OpenTelemetry traces and metrics, and JSON logs with a `trace_id`. Export is off unless `OTEL_EXPORTER_OTLP_ENDPOINT` is set.
- Go 1.21, which no longer gets security fixes, became Go 1.26.

## 1. Dockerfile

A multi-stage build on Docker Hardened Images. The final image is about 6.5 MB, has no shell, and runs as user 65532. Base images are pinned by digest. `.dockerignore` excludes everything except the files the build needs.

## 2. Build and push

```bash
docker login dhi.io      # hardened base images, free account
docker login
docker buildx build --platform linux/amd64,linux/arm64 \
  --provenance=mode=max --sbom=true \
  -t simonnawapon/hello-api:1.0.0 --push .
```

`latest` is never used. Releases have a version; CI builds are tagged `sha-<commit>`.

## 3. Kustomize

```bash
kubectl apply -k deploy/overlays/local
```

Developers edit values in an overlay and never touch the base:

| To change | Edit in `deploy/overlays/<environment>/` |
|---|---|
| Application settings | `config.env` (a change triggers a rolling update) |
| CPU and memory | `resources.yaml` |
| Minimum and maximum pods | `scaling.yaml` |
| Image version | `newTag` in `kustomization.yaml` |

- **Availability:** at least 3 pods spread over nodes and zones, `maxUnavailable: 0`, a PodDisruptionBudget, and three kinds of probe.
- **Scalability:** an HPA on CPU. The Deployment sets no replica count, so ArgoCD and the HPA do not conflict.
- **Security:** the `restricted` Pod Security Standard is enforced, the root filesystem is read-only, and NetworkPolicy denies traffic by default.

`./hack/rollout-load-test.sh` sends 50 requests per second while the app restarts and a node is drained. Result: 0 of 6,000 requests failed. In earlier runs k3s's own NetworkPolicy controller rejected up to 0.5% of connections; with the policies removed there were none. GKE enforces policies with a different engine, Dataplane V2.

Under heavier load the HPA went from 3 to 6 pods, with 0 failures in 178,604 requests.

## 4. GKE with Terraform

```bash
cd infra/terraform/envs/production
cp terraform.tfvars.example terraform.tfvars
cp backend.hcl.example backend.hcl       # an existing, versioned, private bucket
terraform init -backend-config=backend.hcl
terraform plan
```

- **Network:** custom VPC, separate ranges for Pods and Services, Cloud NAT for outbound traffic, flow logs.
- **Cluster:** regional control plane, private nodes in three zones, autoscaling, Shielded Nodes, Dataplane V2, automatic upgrades in a maintenance window. The control plane has no IP endpoint; access goes through the IAM-checked DNS endpoint.

### No access keys in the application

The cluster uses Workload Identity Federation for GKE. IAM trusts the Kubernetes ServiceAccount `hello-api/hello-api` directly, and the metadata server gives pods short-lived tokens. No Google service account key exists, so none can leak.

- IAM side: [modules/workload-identity](infra/terraform/modules/workload-identity/main.tf), with read access to one Secret Manager secret as the example.
- Kubernetes side: [serviceaccount.yaml](deploy/base/serviceaccount.yaml), and the egress rule in [networkpolicy-gcp.yaml](deploy/overlays/production/networkpolicy-gcp.yaml).

Before a real deployment, replace `hello.example.com` in `terraform.tfvars` and in [gateway.yaml](deploy/overlays/production/gateway.yaml).

## 5. ArgoCD

`hack/bootstrap-local.sh` runs these steps. For production, use `gitops/root-production.yaml`.

```bash
kubectl apply --server-side --force-conflicts -k gitops/bootstrap
kubectl apply -f gitops/projects.yaml -f gitops/root-local.yaml
```

`root` is an app of apps: it deploys every Application in `gitops/clusters/local`. Sync is automatic, with pruning and self-healing. Two AppProjects limit what each Application may create, and where. As a test, the image was changed and the Service deleted by hand; ArgoCD restored both in about 2 seconds.

![ArgoCD applications](docs/images/argocd-applications.png)

To open the UI:

```bash
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d
kubectl -n argocd port-forward svc/argocd-server 8443:443        # https://localhost:8443, user admin
```

## 6. Observability

Alloy collects everything and sends metrics to Mimir, logs to Loki and traces to Tempo. Grafana shows all three, and links each log line to its trace and back. Dashboards and [alert rules](observability/stack/alerts.yaml) are stored in Git.

```bash
kubectl -n observability get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d
kubectl -n observability port-forward svc/grafana 3000:80        # http://localhost:3000, user admin
```

![Infrastructure dashboard](docs/images/grafana-infrastructure.png)
![Application dashboard](docs/images/grafana-hello-api.png)

Sized for a laptop, so not yet highly available. Production needs several replicas of each component, object storage (through Workload Identity), and a receiver for alerts, such as Slack or PagerDuty. The production ArgoCD configuration currently deploys the application only.

## 7. CI/CD

```mermaid
sequenceDiagram
  participant Dev as Developer
  participant CI as GitHub Actions
  participant Hub as Docker Hub
  participant Git as Git (main)
  participant Argo as ArgoCD
  Dev->>Git: merge pull request
  Git->>CI: start pipeline
  CI->>CI: test, build, scan
  CI->>Hub: push sha-commit image
  CI->>Git: commit new tag to the local overlay
  Argo->>Git: notice the change
  Argo->>Argo: rolling update
```

The pipeline never holds cluster credentials: it writes to Git, and ArgoCD pulls. An image with a fixable high or critical vulnerability is not pushed. Separate workflows check the manifests, Terraform and Ansible.

To promote to production, open a pull request that sets `newTag` in `deploy/overlays/production/kustomization.yaml`. To roll back, revert that commit.

Setup: add a Docker Hub access token with read and write permission as the repository secret `DOCKERHUB_TOKEN`.

## 8. Ansible

```bash
cd ansible
ansible-galaxy collection install -r requirements.yml
# set your servers in inventories/example/hosts.yml, then:
ansible-playbook site.yml --check --diff
ansible-playbook site.yml
```

| Role | Does |
|---|---|
| `common` | Updates OS packages |
| `docker` | Installs Docker and sets log rotation (5 files of 10 MB per container) |
| `nginx` | Runs NGINX with a templated page, `restart: always`, on port 80 |
| `node_exporter` | Installs a checksum-verified binary as a systemd service, under a system user that cannot log in |

`./test.sh` runs the playbook twice on a disposable Ubuntu container and fails if the second run changes anything.
