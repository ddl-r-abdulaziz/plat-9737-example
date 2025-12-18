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
    
    # Wait for calico pods to appear (they may take a moment to be created)
    local retries=30
    while [ $retries -gt 0 ]; do
        if kubectl get pods -n kube-system -l k8s-app=calico-node 2>/dev/null | grep -q calico; then
            break
        fi
        log_info "Waiting for Calico pods to appear... ($retries retries left)"
        sleep 5
        retries=$((retries - 1))
    done
    
    if [ $retries -eq 0 ]; then
        log_warn "Calico pods not found with expected labels. Checking kube-system pods..."
        kubectl get pods -n kube-system
        exit 1
    else
        log_info "Calico pods found, waiting for them to become ready..."
        kubectl wait --for=condition=Ready pods -l k8s-app=calico-node -n kube-system --timeout=300s || true
        kubectl wait --for=condition=Ready pods -l k8s-app=calico-kube-controllers -n kube-system --timeout=300s || true
    fi
    
    # Ensure core DNS is ready before proceeding
    log_info "Waiting for CoreDNS to be ready..."
    kubectl wait --for=condition=Ready pods -l k8s-app=kube-dns -n kube-system --timeout=300s
    
    log_info "Minikube cluster is ready!"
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
    
    # Get script directory
    SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    
    # Deploy the web server
    log_info "Deploying web server..."
    kubectl apply -n "$NAMESPACE" -f "$SCRIPT_DIR/web-server.yaml"

    # Deploy the client
    log_info "Deploying client..."
    kubectl apply -n "$NAMESPACE" -f "$SCRIPT_DIR/curl-client.yaml"

    # Apply deny-all network policy
    log_info "Applying deny-all network policy..."
    kubectl apply -n "$NAMESPACE" -f "$SCRIPT_DIR/deny-all-network-policy.yaml"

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
    log_info "To verify ambient mesh is working, check for ztunnel in the traffic path:"
    echo "  kubectl logs -l app=ztunnel -n istio-system | grep -i \"$NAMESPACE\""
    echo ""
    log_info "To view client logs, run:"
    echo "  kubectl logs -f -l app=curl-client -n $NAMESPACE"
    echo "  (They will be failing)"
    echo ""
    log_info "To allow ONLY HBONE:"
    echo "  kubectl apply -f web-server-allow-15008 -n $NAMESPACE"
    echo "  (logs will stop failing)"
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
