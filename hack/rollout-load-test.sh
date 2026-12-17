#!/usr/bin/env bash
# Sends steady traffic to the app while pods restart and a node drains.
# Passes only when no request failed.
#
# k3s applies NetworkPolicy with kube-router, which now and then rejects a
# connection while it reloads rules. To test the app alone, first run:
#   kubectl -n hello-api delete networkpolicy default-deny hello-api
set -euo pipefail
context=${KUBE_CONTEXT:-k3d-hello}
kc() { kubectl --context "$context" "$@"; }
node=$(kc get nodes -l '!node-role.kubernetes.io/control-plane' -o jsonpath='{.items[0].metadata.name}')
cleanup() {
  kc uncordon "$node" >/dev/null || true
  kc -n hello-api delete pod/k6 configmap/k6 networkpolicy/k6 --ignore-not-found >/dev/null
}
trap cleanup EXIT

kc -n hello-api create configmap k6 --from-literal=test.js='
import http from "k6/http";
import { sleep } from "k6";
// Wait until the cluster has applied the network policy to this new pod.
export const setup = () => sleep(10);
export const options = {
  noConnectionReuse: true,
  scenarios: {steady: {executor: "constant-arrival-rate", rate: 50, duration: "120s", preAllocatedVUs: 20}},
  thresholds: {http_req_failed: ["rate==0"], dropped_iterations: ["count==0"]},
};
export default () => http.get("http://hello-api/?name=k6");'
kc apply -f - <<'YAML'
# The namespace denies traffic by default, so the test client needs a way out.
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: k6, namespace: hello-api}
spec:
  podSelector: {matchLabels: {run: k6}}
  policyTypes: [Egress]
  egress: [{}]
---
apiVersion: v1
kind: Pod
metadata:
  name: k6
  namespace: hello-api
  labels: {run: k6}
spec:
  restartPolicy: Never
  automountServiceAccountToken: false
  # Stay off the agents, because one of them is drained during the test.
  nodeSelector: {node-role.kubernetes.io/control-plane: "true"}
  securityContext: {runAsNonRoot: true, runAsUser: 12345, seccompProfile: {type: RuntimeDefault}}
  containers:
    - name: k6
      image: grafana/k6:1.4.0
      args: [run, --quiet, /test/test.js]
      securityContext: {allowPrivilegeEscalation: false, capabilities: {drop: [ALL]}}
      volumeMounts: [{name: test, mountPath: /test}]
  volumes: [{name: test, configMap: {name: k6}}]
YAML
kc -n hello-api wait --for=condition=Ready pod/k6 --timeout=120s
sleep 15
kc -n hello-api rollout restart deployment/hello-api
kc -n hello-api rollout status deployment/hello-api --timeout=90s
kc drain "$node" --ignore-daemonsets --delete-emptydir-data --timeout=60s
result=0
kc -n hello-api wait --for=jsonpath='{.status.phase}'=Succeeded pod/k6 --timeout=150s || result=1
kc -n hello-api logs k6 | grep -E 'http_reqs|http_req_failed|http_req_duration|dropped|level=' || true
if [ "$result" = 0 ]; then echo "PASS: no failed requests"; else echo "FAIL"; fi
exit "$result"
