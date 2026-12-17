#!/usr/bin/env bash
# Runs the playbook twice against a disposable Ubuntu container with systemd.
# The second run must change nothing.
set -euo pipefail
cd "$(dirname "$0")"
name=ansible-test
trap 'docker rm -f -v "$name" >/dev/null' EXIT

# Privileged, because Docker runs inside it. The volume gives the inner Docker
# a normal filesystem to store images on.
docker run -d --name "$name" --privileged --cgroupns=host \
  -p 127.0.0.1:18081:80 -p 127.0.0.1:19100:9100 \
  -v /sys/fs/cgroup:/sys/fs/cgroup:rw -v /var/lib/docker -v /var/lib/containerd \
  geerlingguy/docker-ubuntu2404-ansible:latest >/dev/null
for _ in $(seq 30); do docker exec "$name" systemctl is-system-running 2>/dev/null | grep -qE 'running|degraded' && break; sleep 1; done

ansible-playbook -i inventories/test/hosts.yml site.yml
second=$(ansible-playbook -i inventories/test/hosts.yml site.yml | tee /dev/stderr)
grep -qE 'changed=0 .*failed=0' <<<"$second" || { echo "FAIL: the second run changed something"; exit 1; }

echo "--- results"
curl -fsS http://127.0.0.1:18081/ | grep "<h1>"
curl -fsS http://127.0.0.1:19100/metrics | grep "^node_load1 "
docker exec "$name" bash -euc '
  docker inspect nginx --format "restart={{.HostConfig.RestartPolicy.Name}} log={{json .HostConfig.LogConfig}}"
  getent passwd node_exporter
  echo "node_exporter runs as: $(ps -o user= -C node_exporter)"'
echo "PASS: the playbook works and is idempotent"
