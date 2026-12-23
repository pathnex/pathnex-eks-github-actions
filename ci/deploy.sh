#!/usr/bin/env bash
set -euo pipefail
aws eks wait cluster-active --name "$EKS_CLUSTER_NAME" --region "$AWS_REGION"
aws eks update-kubeconfig --name "$EKS_CLUSTER_NAME" --region "$AWS_REGION" --kubeconfig "$KUBECONFIG"
digest=$IMAGE_DIGEST
image="${IMAGE}@$digest"
registry_auth_file="$(mktemp)"
trap 'rm -f "$registry_auth_file"' EXIT
auth=$(printf '%s:%s' "$PATHNEX_REGISTRY_USER" "$PATHNEX_REGISTRY_TOKEN" | base64 | tr -d '\n')
printf '{"auths":{"%s":{"auth":"%s"}}}' "ghcr.io" "$auth" > "$registry_auth_file"
if ! skopeo inspect --raw --authfile "$registry_auth_file" "docker://$image" > /dev/null; then
  echo "Unable to read the image manifest. For 401 or 403, check the GHCR token username, value, expiration, and read:packages scope." >&2
  exit 1
fi

kubectl create namespace "$PATHNEX_NAMESPACE" --dry-run=client -o yaml | kubectl apply -f -
kubectl -n "$PATHNEX_NAMESPACE" create secret generic ghcr-registry \
  --type=kubernetes.io/dockerconfigjson --from-file=".dockerconfigjson=$registry_auth_file" \
  --dry-run=client -o yaml | kubectl apply --server-side -f -
helm lint deploy/pathnex
if helm upgrade --install pathnex deploy/pathnex --namespace "$PATHNEX_NAMESPACE" \
  --set-string "image.reference=$image" \
  --set-string "version=$GITHUB_SHA" \
  --set "service.nodePort=$PATHNEX_APP_NODE_PORT" \
  --set-string 'imagePullSecrets[0].name=ghcr-registry' --atomic --timeout 5m; then
  kubectl -n "$PATHNEX_NAMESPACE" get pods -l app.kubernetes.io/instance=pathnex
else
  kubectl -n "$PATHNEX_NAMESPACE" get events --sort-by=.metadata.creationTimestamp || true
  exit 1
fi
port=$(kubectl -n "$PATHNEX_NAMESPACE" get service pathnex -o jsonpath='{.spec.ports[0].nodePort}')
test "$port" = "$PATHNEX_APP_NODE_PORT"
sh ci/pathnex-allow-nodeport.sh API "$port" "${PATHNEX_APP_SOURCE_CIDR:-}"
kubectl get nodes -o wide
printf 'Pathnex URL: http://<reachable-node-ip>:%s/\n' "$port"
helm upgrade --install pathnex-monitoring \
  oci://ghcr.io/prometheus-community/charts/kube-prometheus-stack --version 93.8.0 \
  --namespace "$PATHNEX_MONITORING_NAMESPACE" --create-namespace \
  -f deploy/monitoring/values.yaml --atomic --timeout 10m
kubectl -n "$PATHNEX_MONITORING_NAMESPACE" get pods
grafana_service=$(kubectl -n "$PATHNEX_MONITORING_NAMESPACE" get service pathnex-monitoring-grafana -o json)
printf '%s\n' "$grafana_service" |
  jq -e --argjson node_port "$PATHNEX_GRAFANA_NODE_PORT" '
    select((.spec.selector | length) > 0)
    | {
        apiVersion: "v1",
        kind: "Service",
        metadata: {name: "pathnex-grafana-nodeport"},
        spec: {
          type: "NodePort",
          selector: .spec.selector,
          ports: [(.spec.ports[0] | {name, port, targetPort, protocol} + {nodePort: $node_port})]
        }
      }' |
  kubectl -n "$PATHNEX_MONITORING_NAMESPACE" apply -f -
sh ci/pathnex-allow-nodeport.sh Grafana "$PATHNEX_GRAFANA_NODE_PORT" "${PATHNEX_GRAFANA_SOURCE_CIDR:-}"
kubectl -n "$PATHNEX_MONITORING_NAMESPACE" get service pathnex-grafana-nodeport
kubectl get nodes -o wide
printf 'Grafana URL: http://<reachable-node-ip>:%s\n' "$PATHNEX_GRAFANA_NODE_PORT"
