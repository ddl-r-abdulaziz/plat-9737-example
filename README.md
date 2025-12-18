# Istio Ambient Mesh Demo

A script to quickly set up an Istio Ambient Mesh environment using minikube.

## Prerequisites

Make sure you have the following tools installed:

- [minikube](https://minikube.sigs.k8s.io/docs/start/)
- [kubectl](https://kubernetes.io/docs/tasks/tools/)
- [istioctl](https://istio.io/latest/docs/setup/getting-started/#download)
- Docker (or another container runtime supported by minikube)

## What This Script Does

1. **Creates a minikube cluster** with Calico CNI installed
2. **Deploys Istio** with the ambient profile using `istioctl`
3. **Creates the `test-ns` namespace** and labels it for ambient mesh
4. **Deploys two workloads**:
   - `web-server`: A simple HTTP server that responds with a hello message
   - `curl-client`: A client pod that curls the web server every 10 seconds and logs the response

## Usage

```bash
./setup-ambient-mesh.sh
```

## Demonstration

Open another terminal and watch the client making requests to the web server:

```bash
kubectl logs -f -l app=curl-client -n test-ns
```

**This shows failing connections** due to the default deny network policy.

Now apply the hbone-only network policy for the web server pod's ingress:

```bash
kubectl apply -f web-server-allow-15008.yaml -n test-ns
```

the logs start making a connection

## ZTunnel

To verify traffic is flowing through the ztunnel (ambient proxy):

```bash
kubectl logs -l app=ztunnel -n istio-system | grep -i "test-ns"
```

## Cleanup

To delete the entire minikube cluster:

```bash
minikube delete -p ambient-mesh-demo
```

## Architecture

```
┌────────────────────────────────────────────────────────────┐
│                    minikube cluster                        │
│                   (Calico CNI)                             │
│                                                            │
│  ┌─────────────────────────────────────────────────────┐   │
│  │                  istio-system                       │   │
│  │  ┌─────────┐  ┌─────────┐                           │   │
│  │  │ istiod  │  │ ztunnel │  (ambient data plane)     │   │
│  │  └─────────┘  └─────────┘                           │   │
│  └─────────────────────────────────────────────────────┘   │
│                                                            │
│  ┌─────────────────────────────────────────────────────┐   │
│  │           test-ns (ambient enabled)                 │   │
│  │                                                     │   │
│  │  ┌─────────────┐         ┌──────────────┐           │   │
│  │  │ curl-client │ ──────► │  web-server  │           │   │
│  │  └─────────────┘  curl   └──────────────┘           │   │
│  │                  every                              │   │
│  │                  10 sec                             │   │
│  └─────────────────────────────────────────────────────┘   │
└────────────────────────────────────────────────────────────┘
```

## Notes

- The script uses Kubernetes v1.28.0 by default
- Minikube is configured with 4GB memory and 2 CPUs
- The web server uses `hashicorp/http-echo` image
- The client uses `curlimages/curl` image

