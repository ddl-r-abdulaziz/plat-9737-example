#!/bin/bash
set -euo pipefail

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

log_info() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

log_warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# Configuration
CLUSTER_NAME="ambient-mesh-demo"
KUBERNETES_VERSION="v1.28.0"
NAMESPACE="test-ns"

# Check prerequisites
check_prerequisites() {
    log_info "Checking prerequisites..."
    
    local missing=()
    
    if ! command -v minikube &> /dev/null; then
        missing+=("minikube")
    fi
    
    if ! command -v kubectl &> /dev/null; then
        missing+=("kubectl")
    fi
    
    if ! command -v istioctl &> /dev/null; then
        missing+=("istioctl")
    fi
    
    if [ ${#missing[@]} -ne 0 ]; then
        log_error "Missing required tools: ${missing[*]}"
        log_error "Please install them before running this script."
        exit 1
    fi
    
    log_info "All prerequisites met!"
}

# Step 1: Create minikube cluster with Calico CNI
create_cluster() {
    log_info "Step 1: Creating minikube cluster with Calico CNI..."
    
    # Check if cluster already exists
    if minikube status -p "$CLUSTER_NAME" &> /dev/null; then
        log_warn "Cluster '$CLUSTER_NAME' already exists. Deleting it first..."
        minikube delete -p "$CLUSTER_NAME"
    fi
    
    # Create minikube cluster with Calico CNI
    # Using --cni=calico to install Calico as the CNI plugin
    minikube start \
        --profile="$CLUSTER_NAME" \
        --kubernetes-version="$KUBERNETES_VERSION" \
        --cni=calico \
        --memory=4096 \
        --cpus=2 \
        --driver=docker
    
    # Wait for Calico to be ready
    log_info "Waiting for Calico pods to be ready..."
    kubectl wait --for=condition=Ready pods -l k8s-app=calico-node -n kube-system --timeout=300s
    kubectl wait --for=condition=Ready pods -l k8s-app=calico-kube-controllers -n kube-system --timeout=300s
    
    log_info "Minikube cluster with Calico CNI is ready!"
}

# Step 2: Deploy Istio with ambient profile
deploy_istio() {
    log_info "Step 2: Installing Istio with ambient profile..."
    
    # Install Istio with ambient profile
    istioctl install --set profile=ambient -y
    
    # Wait for Istio components to be ready
    log_info "Waiting for Istio components to be ready..."
    kubectl wait --for=condition=Ready pods -l app=istiod -n istio-system --timeout=300s
    kubectl wait --for=condition=Ready pods -l app=ztunnel -n istio-system --timeout=300s
    
    log_info "Istio ambient mesh installed successfully!"
}

# Step 3: Create namespace and mark it as ambient
create_namespace() {
    log_info "Step 3: Creating namespace '$NAMESPACE' and marking it as ambient..."
    
    # Create namespace if it doesn't exist
    kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f -
    
    # Label namespace for ambient mesh
    kubectl label namespace "$NAMESPACE" istio.io/dataplane-mode=ambient --overwrite
    
    log_info "Namespace '$NAMESPACE' created and labeled for ambient mesh!"
}

# Step 4: Deploy workloads
deploy_workloads() {
    log_info "Step 4: Deploying workloads..."
    
    # Deploy the web server
    log_info "Deploying web server..."
    kubectl apply -n "$NAMESPACE" -f - <<EOF
apiVersion: v1
kind: Service
metadata:
  name: web-server
  labels:
    app: web-server
spec:
  ports:
  - port: 80
    targetPort: 8080
    name: http
  selector:
    app: web-server
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: web-server
  labels:
    app: web-server
spec:
  replicas: 1
  selector:
    matchLabels:
      app: web-server
  template:
    metadata:
      labels:
        app: web-server
    spec:
      containers:
      - name: web-server
        image: hashicorp/http-echo:latest
        args:
        - "-text=Hello from web-server! Served via Istio Ambient Mesh"
        - "-listen=:8080"
        ports:
        - containerPort: 8080
        resources:
          requests:
            memory: "32Mi"
            cpu: "50m"
          limits:
            memory: "64Mi"
            cpu: "100m"
EOF

    # Deploy the client
    log_info "Deploying client..."
    kubectl apply -n "$NAMESPACE" -f - <<EOF
apiVersion: apps/v1
kind: Deployment
metadata:
  name: curl-client
  labels:
    app: curl-client
spec:
  replicas: 1
  selector:
    matchLabels:
      app: curl-client
  template:
    metadata:
      labels:
        app: curl-client
    spec:
      containers:
      - name: curl-client
        image: curlimages/curl:latest
        command:
        - /bin/sh
        - -c
        - |
          while true; do
            echo "[\$(date '+%Y-%m-%d %H:%M:%S')] Curling web-server..."
            response=\$(curl -s -w "\n[Status: %{http_code}]" http://web-server.${NAMESPACE}.svc.cluster.local:80 2>&1)
            echo "\$response"
            echo "---"
            sleep 10
          done
        resources:
          requests:
            memory: "32Mi"
            cpu: "50m"
          limits:
            memory: "64Mi"
            cpu: "100m"
EOF

    # Wait for deployments to be ready
    log_info "Waiting for workloads to be ready..."
    kubectl wait --for=condition=Available deployment/web-server -n "$NAMESPACE" --timeout=120s
    kubectl wait --for=condition=Available deployment/curl-client -n "$NAMESPACE" --timeout=120s
    
    log_info "Workloads deployed successfully!"
}

# Show status and logs
show_status() {
    log_info "Setup complete! Here's the current status:"
    echo ""
    echo "=== Istio System Pods ==="
    kubectl get pods -n istio-system
    echo ""
    echo "=== Test Namespace Pods ==="
    kubectl get pods -n "$NAMESPACE"
    echo ""
    echo "=== Services ==="
    kubectl get svc -n "$NAMESPACE"
    echo ""
    log_info "To view client logs, run:"
    echo "  kubectl logs -f -l app=curl-client -n $NAMESPACE"
    echo ""
    log_info "To verify ambient mesh is working, check for ztunnel in the traffic path:"
    echo "  kubectl logs -l app=ztunnel -n istio-system | grep -i \"$NAMESPACE\""
    echo ""
    log_info "To cleanup, run:"
    echo "  minikube delete -p $CLUSTER_NAME"
}

# Main execution
main() {
    echo "=============================================="
    echo "  Istio Ambient Mesh Demo Setup Script"
    echo "=============================================="
    echo ""
    
    check_prerequisites
    create_cluster
    deploy_istio
    create_namespace
    deploy_workloads
    show_status
}

main "$@"

