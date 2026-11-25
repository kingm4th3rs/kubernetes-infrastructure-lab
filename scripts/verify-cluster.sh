#!/usr/bin/env bash
set -euo pipefail

echo "===== Kubernetes Nodes ====="
kubectl get nodes -o wide

echo
echo "===== System Pods ====="
kubectl get pods -n kube-system -o wide

echo
echo "===== Cluster Information ====="
kubectl cluster-info

echo
echo "===== Storage Classes ====="
kubectl get storageclass

echo
echo "===== Persistent Volumes ====="
kubectl get pv

echo
echo "===== API Resources ====="
kubectl get --raw='/readyz?verbose'
