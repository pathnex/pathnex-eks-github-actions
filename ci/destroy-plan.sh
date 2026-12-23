#!/bin/sh
set -eu
state_resources=$(terraform state list)
if printf '%s\n' "$state_resources" | grep -qx 'aws_eks_cluster.pathnex'; then
  cluster_resource=$(terraform state list -id="$EKS_CLUSTER_NAME" aws_eks_cluster.pathnex)
  if [ "$cluster_resource" != "aws_eks_cluster.pathnex" ]; then
    echo "The EKS cluster in the selected state does not match EKS_CLUSTER_NAME." >&2
    exit 1
  fi
  printf '%s\n' "$EKS_CLUSTER_NAME" > pathnex-destroy-cluster
else
  touch pathnex-destroy-cluster
fi
terraform plan -destroy -lock-timeout=5m -out=pathnex.tfplan
