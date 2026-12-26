#!/usr/bin/env bash
# Checks that a PVC of the kind `standard` StorageClass cannot hold more than its requested size.
# Usage: tests/test_pvc_size_limit.sh [kubernetes context]
set -euo pipefail

context="${1:-kind-kafka}"
name="pvc-size-limit-$RANDOM"
kube() { kubectl --context "$context" --namespace default "$@"; }
trap 'kube delete pod,pvc "$name" --ignore-not-found --wait=false >/dev/null' EXIT

kube apply -f - <<YAML
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: $name
spec:
  storageClassName: standard
  accessModes: [ReadWriteOnce]
  resources:
    requests:
      storage: 64Mi
---
apiVersion: v1
kind: Pod
metadata:
  name: $name
spec:
  restartPolicy: Never
  containers:
    - name: writer
      image: docker.io/library/busybox:1.37.0
      # Writing 40 MiB must work, 100 MiB more must not.
      command:
        - sh
        - -c
        - |
          df -h /data
          dd if=/dev/zero of=/data/fits bs=1M count=40 || exit 1
          if dd if=/dev/zero of=/data/too-big bs=1M count=100; then exit 1; fi
      volumeMounts:
        - {name: data, mountPath: /data}
  volumes:
    - name: data
      persistentVolumeClaim:
        claimName: $name
YAML

for _ in $(seq 1 60); do
  phase=$(kube get pod "$name" -o jsonpath='{.status.phase}')
  case "$phase" in Succeeded | Failed) break ;; esac
  sleep 2
done
kube logs "$name" || true
if [ "$phase" != Succeeded ]; then
  echo "FAIL: the size of the PVC is not enforced, or the pod did not finish (phase: $phase)" >&2
  exit 1
fi
echo "PASS: a 64Mi PVC stops at its size"
