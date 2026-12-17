#!/usr/bin/env bash
# Creates the k3d cluster, installs ArgoCD and hands everything else to GitOps.
# Safe to run again.
set -euo pipefail
cd "$(dirname "$0")/.."
kc() { kubectl --context k3d-hello "$@"; }

k3d cluster get hello >/dev/null 2>&1 || k3d cluster create --config hack/k3d.yaml --kubeconfig-switch-context=false

# Server-side apply, because the ArgoCD CRDs are too large for a normal apply.
kc apply --server-side --force-conflicts -k gitops/bootstrap
kc -n argocd rollout status deployment/argocd-repo-server --timeout=300s
kc -n argocd rollout status statefulset/argocd-application-controller --timeout=300s

kc create namespace observability --dry-run=client -o yaml | kc apply -f -
if ! kc -n observability get secret grafana-admin >/dev/null 2>&1; then
  kc -n observability create secret generic grafana-admin \
    --from-literal=admin-user=admin --from-literal=admin-password="$(openssl rand -hex 16)"
fi

kc apply -f gitops/projects.yaml -f gitops/root-local.yaml
echo "Done. Watch progress: kubectl --context k3d-hello -n argocd get applications"
