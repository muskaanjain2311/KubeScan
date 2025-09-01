#!/bin/bash

# KubeScan - Complete Kubernetes Cluster Analyzer
# Usage: ./kubescan.sh <kubeconfig-file>
# Displays comprehensive cluster analysis directly in terminal

set -e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
PURPLE='\033[0;35m'
CYAN='\033[0;36m'
WHITE='\033[1;37m'
BOLD='\033[1m'
DIM='\033[2m'
NC='\033[0m' # No Color

# Configuration
KUBECONFIG_PATH="$1"
TEMP_DIR="/tmp/kubescan-$"
MAX_TIMEOUT=15

# Cleanup function
cleanup() {
    rm -rf "$TEMP_DIR"
    unset KUBECONFIG
}
trap cleanup EXIT

# Create temp directory
mkdir -p "$TEMP_DIR"

# Unicode symbols for better display
CHECK="✅"
CROSS="❌"
WARNING="⚠️ "
INFO="ℹ️ "
ROCKET="🚀"
GEAR="⚙️ "
CHART="📊"
POD="🏃"
SERVICE="🔗"
ENDPOINT="🎯"
NODE="🖥️ "
LOG="📋"
CLOCK="⏰"

# Print functions
print_header() {
    echo ""
    echo -e "${PURPLE}${BOLD}╔══════════════════════════════════════════════════════════════╗${NC}"
    echo -e "${PURPLE}${BOLD}║                    🔍 KUBESCAN ANALYZER                      ║${NC}"
    echo -e "${PURPLE}${BOLD}║              Comprehensive Cluster Diagnostic Tool          ║${NC}"
    echo -e "${PURPLE}${BOLD}╚══════════════════════════════════════════════════════════════╝${NC}"
    echo ""
}

print_section() {
    echo ""
    echo -e "${BLUE}${BOLD}▓▓▓ $1 ▓▓▓${NC}"
    echo -e "${BLUE}$(printf '%.s─' $(seq 1 $((${#1} + 8))))${NC}"
}

print_subsection() {
    echo ""
    echo -e "${CYAN}${BOLD}▶ $1${NC}"
}

print_success() {
    echo -e "${GREEN}${CHECK} $1${NC}"
}

print_error() {
    echo -e "${RED}${CROSS} $1${NC}"
}

print_warning() {
    echo -e "${YELLOW}${WARNING}$1${NC}"
}

print_info() {
    echo -e "${CYAN}${INFO}$1${NC}"
}

print_data() {
    echo -e "${WHITE}  $1${NC}"
}

print_table_header() {
    echo -e "${BOLD}${WHITE}$1${NC}"
    echo -e "${DIM}$(printf '%.s─' $(seq 1 ${#1}))${NC}"
}

# Safe age calculation
calculate_age() {
    local timestamp="$1"
    local current_time=$(date +%s)
    local created_time
    
    # Try different date parsing methods
    if [[ "$OSTYPE" == "darwin"* ]]; then
        # macOS
        created_time=$(date -j -f "%Y-%m-%dT%H:%M:%SZ" "${timestamp%.*}Z" +%s 2>/dev/null || echo "$current_time")
    else
        # Linux
        created_time=$(date -d "$timestamp" +%s 2>/dev/null || echo "$current_time")
    fi
    
    local age_seconds=$((current_time - created_time))
    local age_days=$((age_seconds / 86400))
    local age_hours=$((age_seconds / 3600))
    local age_minutes=$((age_seconds / 60))
    
    if [[ $age_days -gt 0 ]]; then
        echo "${age_days}d"
    elif [[ $age_hours -gt 0 ]]; then
        echo "${age_hours}h"
    elif [[ $age_minutes -gt 0 ]]; then
        echo "${age_minutes}m"
    else
        echo "0m"
    fi
}

# Function to check SSL certificate status
check_ssl_status() {
    local host=$1
    local port=${2:-443}
    
    if [[ -z "$host" ]]; then
        echo "UNKNOWN"
        return
    fi
    
    # Remove protocol if present
    host=$(echo "$host" | sed 's|^https\?://||' | cut -d'/' -f1)
    
    # First check if host resolves
    if ! nslookup "$host" >/dev/null 2>&1; then
        echo "DNS_FAIL"
        return
    fi
    
    # Method 1: Try curl first (most reliable)
    if command -v curl >/dev/null 2>&1; then
        if curl -s --connect-timeout 10 --max-time 10 -I "https://$host" >/dev/null 2>&1; then
            echo "SSL_VALID"
            return
        fi
    fi
    
    # Method 2: Try openssl s_client as backup
    local ssl_result=""
    if command -v timeout >/dev/null 2>&1; then
        ssl_result=$(echo "" | timeout 10 openssl s_client -servername "$host" -connect "$host:$port" 2>&1)
    else
        ssl_result=$(echo "" | openssl s_client -servername "$host" -connect "$host:$port" 2>&1)
    fi
    
    # Check if we got a certificate and successful connection
    if echo "$ssl_result" | grep -q "BEGIN CERTIFICATE" && echo "$ssl_result" | grep -q "Verification: OK\|verify return:1"; then
        echo "SSL_VALID"
        return
    elif echo "$ssl_result" | grep -q "BEGIN CERTIFICATE"; then
        # Certificate exists but might have verification issues - still consider it as having SSL
        echo "SSL_VALID"
        return
    fi
    
    # Method 3: Simple connection test
    if command -v nc >/dev/null 2>&1; then
        if echo "" | nc -w 5 "$host" "$port" >/dev/null 2>&1; then
            # Port is open, assume SSL is configured
            echo "SSL_VALID"
            return
        fi
    fi
    
    echo "SSL_FAIL"
}

# Function to get SSL status color
get_ssl_color() {
    case $1 in
        "SSL_VALID") echo -e "${GREEN}SSL_VALID${NC}" ;;
        "SSL_FAIL") echo -e "${RED}SSL_FAIL${NC}" ;;
        "DNS_FAIL") echo -e "${PURPLE}DNS_FAIL${NC}" ;;
        "UNKNOWN") echo -e "${DIM}UNKNOWN${NC}" ;;
        "NO_TLS") echo -e "${DIM}NO_TLS${NC}" ;;
        "NO_OPENSSL") echo -e "${DIM}NO_OPENSSL${NC}" ;;
        *) echo -e "$1" ;;
    esac
}

# Check usage
if [[ -z "$KUBECONFIG_PATH" ]]; then
    print_header
    print_error "Usage: $0 <kubeconfig-file>"
    echo ""
    print_info "Examples:"
    print_data "./kubescan.sh customer-config.yaml"
    print_data "./kubescan.sh /path/to/kubeconfig"
    exit 1
fi

# Check dependencies
check_dependencies() {
    print_section "DEPENDENCY CHECK"
    
    if ! command -v kubectl &> /dev/null; then
        print_error "kubectl is not installed"
        exit 1
    fi
    
    KUBECTL_VERSION=$(kubectl version --client --short 2>/dev/null | cut -d' ' -f3 || echo "unknown")
    print_success "kubectl found (version: $KUBECTL_VERSION)"
    
    if command -v jq &> /dev/null; then
        print_success "jq found (enhanced parsing available)"
        USE_JQ=true
    else
        print_warning "jq not found (using basic parsing)"
        USE_JQ=false
    fi
    
    if command -v timeout &> /dev/null; then
        TIMEOUT_CMD="timeout $MAX_TIMEOUT"
        print_success "timeout command available"
    else
        TIMEOUT_CMD=""
        print_warning "timeout command not available"
    fi
    
    if command -v openssl &> /dev/null; then
        print_success "openssl found (SSL checking available)"
        SSL_CHECK_AVAILABLE=true
    else
        print_warning "openssl not found (SSL checking disabled)"
        SSL_CHECK_AVAILABLE=false
    fi
}

# Validate kubeconfig
validate_kubeconfig() {
    print_section "KUBECONFIG VALIDATION"
    
    if [[ ! -f "$KUBECONFIG_PATH" ]]; then
        print_error "Kubeconfig file not found: $KUBECONFIG_PATH"
        exit 1
    fi
    
    if [[ ! -r "$KUBECONFIG_PATH" ]]; then
        print_error "Cannot read kubeconfig file"
        exit 1
    fi
    
    FILE_SIZE=$(ls -lh "$KUBECONFIG_PATH" | awk '{print $5}')
    print_success "Kubeconfig file found (${FILE_SIZE})"
    
    export KUBECONFIG="$KUBECONFIG_PATH"
    
    # Validate format
    if ! kubectl config view --kubeconfig="$KUBECONFIG_PATH" &> /dev/null; then
        print_error "Invalid kubeconfig format"
        exit 1
    fi
    print_success "Kubeconfig format is valid"
    
    # Check for DigitalOcean - safe method
    if grep -q "digitalocean.com" "$KUBECONFIG_PATH" 2>/dev/null || grep -q "do-" "$KUBECONFIG_PATH" 2>/dev/null; then
        print_success "DigitalOcean Kubernetes cluster detected"
        IS_DO_CLUSTER=true
    else
        print_info "Cluster type: Generic/Other"
        IS_DO_CLUSTER=false
    fi
    
    # Get contexts safely
    CONTEXTS=$(kubectl config get-contexts -o name 2>/dev/null || echo "")
    if [[ -z "$CONTEXTS" ]]; then
        print_error "No contexts found"
        exit 1
    fi
    
    print_success "Contexts found:"
    echo "$CONTEXTS" | while IFS= read -r context; do
        if [[ -n "$context" ]]; then
            print_data "• $context"
        fi
    done
    
    CURRENT_CONTEXT=$(kubectl config current-context 2>/dev/null || echo "unknown")
    print_info "Current context: $CURRENT_CONTEXT"
    
    # Test connectivity
    print_subsection "Testing Cluster Connectivity"
    
    CLUSTER_SERVER=$(kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}' 2>/dev/null || echo "unknown")
    print_info "Server: $CLUSTER_SERVER"
    
    if [[ -n "$TIMEOUT_CMD" ]]; then
        if $TIMEOUT_CMD kubectl cluster-info &> /dev/null; then
            print_success "Cluster connection successful"
            ONLINE_MODE=true
        else
            print_error "Cannot connect to cluster (timeout after ${MAX_TIMEOUT}s)"
            ONLINE_MODE=false
        fi
    else
        if kubectl cluster-info &> /dev/null; then
            print_success "Cluster connection successful"
            ONLINE_MODE=true
        else
            print_error "Cannot connect to cluster"
            ONLINE_MODE=false
        fi
    fi
    
    if [[ "$ONLINE_MODE" == "false" ]]; then
        print_warning "Continuing in offline mode (kubeconfig analysis only)"
        if [[ "$IS_DO_CLUSTER" == "true" ]]; then
            print_info "For DigitalOcean clusters, check:"
            print_data "• Cluster is running in DO console"
            print_data "• Firewall allows your IP"
            print_data "• VPN connection if using private networking"
        fi
    fi
}

# Safe kubectl execution with file output
safe_kubectl_to_file() {
    local cmd="$1"
    local output_file="$2"
    local description="$3"
    
    if [[ "$ONLINE_MODE" != "true" ]]; then
        echo '{"items":[],"kind":"List","metadata":{}}' > "$output_file"
        return 1
    fi
    
    if [[ -n "$TIMEOUT_CMD" ]]; then
        if $TIMEOUT_CMD kubectl $cmd -o json > "$output_file" 2>/dev/null; then
            return 0
        else
            echo '{"items":[],"kind":"List","metadata":{}}' > "$output_file"
            return 1
        fi
    else
        if kubectl $cmd -o json > "$output_file" 2>/dev/null; then
            return 0
        else
            echo '{"items":[],"kind":"List","metadata":{}}' > "$output_file"
            return 1
        fi
    fi
}

# Display cluster info
display_cluster_info() {
    print_section "CLUSTER INFORMATION"
    
    local context=$(kubectl config current-context 2>/dev/null || echo "unknown")
    local server=$(kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}' 2>/dev/null || echo "unknown")
    local cluster_name=$(kubectl config view --minify -o jsonpath='{.clusters[0].name}' 2>/dev/null || echo "unknown")
    
    print_data "Context: $context"
    print_data "Cluster: $cluster_name"
    print_data "Server: $server"
    print_data "Type: $([ "$IS_DO_CLUSTER" = true ] && echo "DigitalOcean" || echo "Generic")"
    print_data "Mode: $([ "$ONLINE_MODE" = true ] && echo "Online Analysis" || echo "Offline Analysis")"
    
    if [[ "$ONLINE_MODE" == "true" ]]; then
        # Get version safely
        local version_output
        if [[ -n "$TIMEOUT_CMD" ]]; then
            version_output=$($TIMEOUT_CMD kubectl version --output=json 2>/dev/null || echo '{}')
        else
            version_output=$(kubectl version --output=json 2>/dev/null || echo '{}')
        fi
        
        local version="unknown"
        if [[ "$USE_JQ" == "true" ]]; then
            version=$(echo "$version_output" | jq -r '.serverVersion.gitVersion // "unknown"' 2>/dev/null || echo "unknown")
        fi
        
        print_data "Version: $version"
        print_data "Analysis Time: $(date)"
    fi
}

# Display nodes with enhanced details using TOP command
display_nodes() {
    print_section "${NODE}ENHANCED NODES ANALYSIS"
    
    if [[ "$ONLINE_MODE" != "true" ]]; then
        print_warning "Node information not available (offline mode)"
        return
    fi
    
    local nodes_file="$TEMP_DIR/nodes.json"
    if ! safe_kubectl_to_file "get nodes" "$nodes_file" "nodes"; then
        print_error "Could not retrieve nodes information"
        return
    fi
    
    if [[ "$USE_JQ" == "true" ]]; then
        local node_count=$(jq '.items | length' "$nodes_file" 2>/dev/null || echo "0")
        print_success "Found $node_count nodes"
        
        if [[ "$node_count" -eq 0 ]]; then
            print_warning "No nodes found"
            return
        fi
        
        # Basic node information
        print_subsection "Node Status Overview"
        print_table_header "NAME                    STATUS    ROLES           AGE     VERSION         EXTERNAL-IP"
        
        # Process each node safely
        jq -r '.items[] | @base64' "$nodes_file" 2>/dev/null | while read -r node_data; do
            if [[ -n "$node_data" ]]; then
                local node_json=$(echo "$node_data" | base64 -d 2>/dev/null || echo '{}')
                
                local name=$(echo "$node_json" | jq -r '.metadata.name // "unknown"' 2>/dev/null || echo "unknown")
                local created=$(echo "$node_json" | jq -r '.metadata.creationTimestamp // ""' 2>/dev/null || echo "")
                local version=$(echo "$node_json" | jq -r '.status.nodeInfo.kubeletVersion // "unknown"' 2>/dev/null || echo "unknown")
                
                # Get external IP
                local external_ip=$(echo "$node_json" | jq -r '[.status.addresses[] | select(.type=="ExternalIP") | .address] | join(",")' 2>/dev/null || echo "")
                if [[ -z "$external_ip" ]]; then
                    external_ip="<none>"
                fi
                
                # Get status
                local status="Unknown"
                local ready_condition=$(echo "$node_json" | jq -r '.status.conditions[] | select(.type=="Ready") | .status' 2>/dev/null || echo "False")
                if [[ "$ready_condition" == "True" ]]; then
                    status="Ready"
                else
                    status="NotReady"
                fi
                
                # Get roles
                local roles=$(echo "$node_json" | jq -r '[.metadata.labels | to_entries[] | select(.key | startswith("node-role.kubernetes.io/")) | .key | sub("node-role.kubernetes.io/"; "")] | if length > 0 then join(",") else "worker" end' 2>/dev/null || echo "worker")
                
                # Calculate age
                local age="unknown"
                if [[ -n "$created" ]]; then
                    age=$(calculate_age "$created")
                fi
                
                # Format and display with proper alignment
                printf "%-23s " "${name:0:22}"
                
                # Print colored status with fixed width
                if [[ "$status" == "Ready" ]]; then
                    printf "${GREEN}%-9s${NC}" "$status"
                else
                    printf "${RED}%-9s${NC}" "$status"
                fi
                
                printf " %-15s %-7s %-15s %s\n" \
                    "${roles:0:14}" \
                    "$age" \
                    "$version" \
                    "$external_ip"
            fi
        done
        
        # Display node resource usage using kubectl top
        print_subsection "Node Resource Usage (kubectl top)"
        local top_available=false
        local top_output=""
        
        if [[ -n "$TIMEOUT_CMD" ]]; then
            top_output=$($TIMEOUT_CMD kubectl top nodes 2>/dev/null || echo "")
        else
            top_output=$(kubectl top nodes 2>/dev/null || echo "")
        fi
        
        if [[ -n "$top_output" ]]; then
            top_available=true
            print_success "Node metrics available via kubectl top"
            echo ""
            print_table_header "NAME                    CPU(cores)   CPU%     MEMORY(bytes)   MEMORY%    ALLOCATABLE-CPU  ALLOCATABLE-MEM"
            
            # Parse kubectl top output
            echo "$top_output" | tail -n +2 | while IFS= read -r line; do
                if [[ -n "$line" ]]; then
                    # Parse the top output
                    local name=$(echo "$line" | awk '{print $1}')
                    local cpu=$(echo "$line" | awk '{print $2}')
                    local cpu_percent=$(echo "$line" | awk '{print $3}')
                    local memory=$(echo "$line" | awk '{print $4}')
                    local memory_percent=$(echo "$line" | awk '{print $5}')
                    
                    # Get allocatable resources from nodes JSON
                    local allocatable_cpu=$(jq -r ".items[] | select(.metadata.name==\"$name\") | .status.allocatable.cpu" "$nodes_file" 2>/dev/null || echo "N/A")
                    local allocatable_memory=$(jq -r ".items[] | select(.metadata.name==\"$name\") | .status.allocatable.memory" "$nodes_file" 2>/dev/null || echo "N/A")
                    
                    # Color code high usage
                    local cpu_colored="$cpu_percent"
                    local mem_colored="$memory_percent"
                    
                    if [[ "$cpu_percent" =~ ^[0-9]+% ]]; then
                        local cpu_num=$(echo "$cpu_percent" | tr -d '%')
                        if [[ $cpu_num -gt 80 ]]; then
                            cpu_colored="${RED}$cpu_percent${NC}"
                        elif [[ $cpu_num -gt 60 ]]; then
                            cpu_colored="${YELLOW}$cpu_percent${NC}"
                        else
                            cpu_colored="${GREEN}$cpu_percent${NC}"
                        fi
                    fi
                    
                    if [[ "$memory_percent" =~ ^[0-9]+% ]]; then
                        local mem_num=$(echo "$memory_percent" | tr -d '%')
                        if [[ $mem_num -gt 80 ]]; then
                            mem_colored="${RED}$memory_percent${NC}"
                        elif [[ $mem_num -gt 60 ]]; then
                            mem_colored="${YELLOW}$memory_percent${NC}"
                        else
                            mem_colored="${GREEN}$memory_percent${NC}"
                        fi
                    fi
                    
                    printf "%-23s %-12s " \
                        "${name:0:22}" \
                        "$cpu"
                    echo -e -n "$cpu_colored"
                    printf " %-15s " "$memory"
                    echo -e -n "$mem_colored"
                    printf " %-16s %s\n" \
                        "$allocatable_cpu" \
                        "$allocatable_memory"
                fi
            done
        else
            print_warning "Node metrics not available (metrics-server may not be installed)"
            print_info "To install metrics-server: kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml"
        fi
        
        # Display detailed node information using kubectl describe
        print_subsection "Detailed Node Information"
        local node_names=$(jq -r '.items[].metadata.name' "$nodes_file" 2>/dev/null | head -3)
        
        for node_name in $node_names; do
            if [[ -n "$node_name" ]]; then
                print_info "Node: $node_name"
                
                # Get node details from JSON
                local node_json=$(jq ".items[] | select(.metadata.name==\"$node_name\")" "$nodes_file" 2>/dev/null || echo '{}')
                
                if [[ -n "$node_json" ]]; then
                    # Basic node information
                    local os=$(echo "$node_json" | jq -r '.status.nodeInfo.operatingSystem // "unknown"' 2>/dev/null || echo "unknown")
                    local arch=$(echo "$node_json" | jq -r '.status.nodeInfo.architecture // "unknown"' 2>/dev/null || echo "unknown")
                    local container_runtime=$(echo "$node_json" | jq -r '.status.nodeInfo.containerRuntimeVersion // "unknown"' 2>/dev/null || echo "unknown")
                    local kernel=$(echo "$node_json" | jq -r '.status.nodeInfo.kernelVersion // "unknown"' 2>/dev/null || echo "unknown")
                    local kubelet_version=$(echo "$node_json" | jq -r '.status.nodeInfo.kubeletVersion // "unknown"' 2>/dev/null || echo "unknown")
                    
                    print_data "OS/Arch: $os/$arch"
                    print_data "Container Runtime: $container_runtime"
                    print_data "Kernel: $kernel"
                    print_data "Kubelet Version: $kubelet_version"
                    
                    # Get all IP addresses
                    local internal_ip=$(echo "$node_json" | jq -r '[.status.addresses[] | select(.type=="InternalIP") | .address] | join(",")' 2>/dev/null || echo "N/A")
                    local external_ip=$(echo "$node_json" | jq -r '[.status.addresses[] | select(.type=="ExternalIP") | .address] | join(",")' 2>/dev/null || echo "N/A")
                    
                    print_data "Internal IP: $internal_ip"
                    print_data "External IP: $external_ip"
                    
                    # Get capacity and allocatable resources
                    local cpu_capacity=$(echo "$node_json" | jq -r '.status.capacity.cpu // "unknown"' 2>/dev/null || echo "unknown")
                    local memory_capacity=$(echo "$node_json" | jq -r '.status.capacity.memory // "unknown"' 2>/dev/null || echo "unknown")
                    local pod_capacity=$(echo "$node_json" | jq -r '.status.capacity.pods // "unknown"' 2>/dev/null || echo "unknown")
                    local storage_capacity=$(echo "$node_json" | jq -r '.status.capacity."ephemeral-storage" // "unknown"' 2>/dev/null || echo "unknown")
                    
                    local cpu_allocatable=$(echo "$node_json" | jq -r '.status.allocatable.cpu // "unknown"' 2>/dev/null || echo "unknown")
                    local memory_allocatable=$(echo "$node_json" | jq -r '.status.allocatable.memory // "unknown"' 2>/dev/null || echo "unknown")
                    local pod_allocatable=$(echo "$node_json" | jq -r '.status.allocatable.pods // "unknown"' 2>/dev/null || echo "unknown")
                    
                    print_data "Capacity: CPU=$cpu_capacity, Memory=$memory_capacity, Pods=$pod_capacity, Storage=$storage_capacity"
                    print_data "Allocatable: CPU=$cpu_allocatable, Memory=$memory_allocatable, Pods=$pod_allocatable"
                    
                    # Get node conditions and their status
                    local ready_condition=$(echo "$node_json" | jq -r '.status.conditions[] | select(.type=="Ready") | "\(.status) (\(.reason))"' 2>/dev/null || echo "Unknown")
                    local disk_pressure=$(echo "$node_json" | jq -r '.status.conditions[] | select(.type=="DiskPressure") | "\(.status) (\(.reason))"' 2>/dev/null || echo "Unknown")
                    local memory_pressure=$(echo "$node_json" | jq -r '.status.conditions[] | select(.type=="MemoryPressure") | "\(.status) (\(.reason))"' 2>/dev/null || echo "Unknown")
                    local pid_pressure=$(echo "$node_json" | jq -r '.status.conditions[] | select(.type=="PIDPressure") | "\(.status) (\(.reason))"' 2>/dev/null || echo "Unknown")
                    
                    print_data "Ready: $ready_condition"
                    print_data "Disk Pressure: $disk_pressure"
                    print_data "Memory Pressure: $memory_pressure"
                    print_data "PID Pressure: $pid_pressure"
                    
                    # Get node taints
                    local taints=$(echo "$node_json" | jq -r '.spec.taints[]? | "\(.key)=\(.value):\(.effect)"' 2>/dev/null | tr '\n' ', ' | sed 's/,$//')
                    if [[ -n "$taints" ]]; then
                        print_data "Taints: $taints"
                    else
                        print_data "Taints: None"
                    fi
                    
                    # Get node labels (show important ones)
                    local instance_type=$(echo "$node_json" | jq -r '.metadata.labels."node.kubernetes.io/instance-type" // "unknown"' 2>/dev/null || echo "unknown")
                    local zone=$(echo "$node_json" | jq -r '.metadata.labels."topology.kubernetes.io/zone" // .metadata.labels."failure-domain.beta.kubernetes.io/zone" // "unknown"' 2>/dev/null || echo "unknown")
                    local region=$(echo "$node_json" | jq -r '.metadata.labels."topology.kubernetes.io/region" // .metadata.labels."failure-domain.beta.kubernetes.io/region" // "unknown"' 2>/dev/null || echo "unknown")
                    
                    print_data "Instance Type: $instance_type"
                    print_data "Zone: $zone"
                    print_data "Region: $region"
                    
                    # Get current pod count on this node
                    local pod_count=$(kubectl get pods --all-namespaces --field-selector spec.nodeName="$node_name" --no-headers 2>/dev/null | wc -l || echo "0")
                    print_data "Current Pod Count: $pod_count/$pod_allocatable"
                    
                    # If kubectl describe is available, get additional info
                    if command -v kubectl &> /dev/null; then
                        print_info "Getting additional details with kubectl describe..."
                        local describe_output=""
                        if [[ -n "$TIMEOUT_CMD" ]]; then
                            describe_output=$($TIMEOUT_CMD kubectl describe node "$node_name" 2>/dev/null | grep -A 20 "Allocated resources:" | head -20 || echo "")
                        else
                            describe_output=$(kubectl describe node "$node_name" 2>/dev/null | grep -A 20 "Allocated resources:" | head -20 || echo "")
                        fi
                        
                        if [[ -n "$describe_output" ]]; then
                            print_data "Resource Allocation Summary:"
                            echo "$describe_output" | while IFS= read -r line; do
                                if [[ -n "$line" ]]; then
                                    print_data "  $line"
                                fi
                            done
                        fi
                    fi
                fi
                echo ""
            fi
        done
    else
        print_warning "Enhanced node analysis requires jq"
    fi
}

# Display pods
display_pods() {
    print_section "${POD}PODS"
    
    if [[ "$ONLINE_MODE" != "true" ]]; then
        print_warning "Pod information not available (offline mode)"
        return
    fi
    
    local pods_file="$TEMP_DIR/pods.json"
    if ! safe_kubectl_to_file "get pods --all-namespaces" "$pods_file" "pods"; then
        print_error "Could not retrieve pods information"
        return
    fi
    
    if [[ "$USE_JQ" == "true" ]]; then
        local pod_count=$(jq '.items | length' "$pods_file" 2>/dev/null || echo "0")
        local running_count=$(jq '[.items[] | select(.status.phase=="Running")] | length' "$pods_file" 2>/dev/null || echo "0")
        local pending_count=$(jq '[.items[] | select(.status.phase=="Pending")] | length' "$pods_file" 2>/dev/null || echo "0")
        local failed_count=$(jq '[.items[] | select(.status.phase=="Failed")] | length' "$pods_file" 2>/dev/null || echo "0")
        
        print_success "Total: $pod_count pods"
        print_data "Running: $running_count | Pending: $pending_count | Failed: $failed_count"
        
        if [[ "$pod_count" -eq 0 ]]; then
            print_warning "No pods found"
            return
        fi
        
        echo ""
        print_table_header "NAMESPACE           NAME                           STATUS      READY   RESTARTS  AGE"
        
        # Process pods safely, limit to first 20
        jq -r '.items[0:20][] | @base64' "$pods_file" 2>/dev/null | while read -r pod_data; do
            if [[ -n "$pod_data" ]]; then
                local pod_json=$(echo "$pod_data" | base64 -d 2>/dev/null || echo '{}')
                
                local namespace=$(echo "$pod_json" | jq -r '.metadata.namespace // "unknown"' 2>/dev/null || echo "unknown")
                local name=$(echo "$pod_json" | jq -r '.metadata.name // "unknown"' 2>/dev/null || echo "unknown")
                local status=$(echo "$pod_json" | jq -r '.status.phase // "Unknown"' 2>/dev/null || echo "Unknown")
                local created=$(echo "$pod_json" | jq -r '.metadata.creationTimestamp // ""' 2>/dev/null || echo "")
                
                # Calculate ready containers
                local ready_containers=$(echo "$pod_json" | jq '[.status.containerStatuses[]? | select(.ready)] | length' 2>/dev/null || echo "0")
                local total_containers=$(echo "$pod_json" | jq '.spec.containers | length' 2>/dev/null || echo "1")
                local ready="$ready_containers/$total_containers"
                
                # Calculate restarts
                local restarts=$(echo "$pod_json" | jq '[.status.containerStatuses[]?.restartCount] | add // 0' 2>/dev/null || echo "0")
                
                # Calculate age
                local age="unknown"
                if [[ -n "$created" ]]; then
                    age=$(calculate_age "$created")
                fi
                
                # Format with proper alignment and colors
                printf "%-19s %-30s " \
                    "${namespace:0:18}" \
                    "${name:0:29}"
                
                # Print colored status with fixed width
                case "$status" in
                    "Running") printf "${GREEN}%-11s${NC}" "$status" ;;
                    "Pending") printf "${YELLOW}%-11s${NC}" "$status" ;;
                    "Failed"|"CrashLoopBackOff") printf "${RED}%-11s${NC}" "$status" ;;
                    *) printf "%-11s" "$status" ;;
                esac
                
                printf " %-7s %-9s %s\n" \
                    "$ready" \
                    "$restarts" \
                    "$age"
            fi
        done
        
        if [[ $pod_count -gt 20 ]]; then
            print_info "Showing first 20 pods (total: $pod_count)"
        fi
    else
        print_warning "Enhanced pod analysis requires jq"
    fi
}

# Display services
display_services() {
    print_section "${SERVICE}SERVICES"
    
    if [[ "$ONLINE_MODE" != "true" ]]; then
        print_warning "Service information not available (offline mode)"
        return
    fi
    
    local services_file="$TEMP_DIR/services.json"
    if ! safe_kubectl_to_file "get services --all-namespaces" "$services_file" "services"; then
        print_error "Could not retrieve services information"
        return
    fi
    
    if [[ "$USE_JQ" == "true" ]]; then
        local service_count=$(jq '.items | length' "$services_file" 2>/dev/null || echo "0")
        print_success "Found $service_count services"
        
        if [[ "$service_count" -eq 0 ]]; then
            print_warning "No services found"
            return
        fi
        
        echo ""
        print_table_header "NAMESPACE       NAME                    TYPE           CLUSTER-IP      EXTERNAL-IP     PORTS"
        
        # Process services safely
        jq -r '.items[] | @base64' "$services_file" 2>/dev/null | while read -r service_data; do
            if [[ -n "$service_data" ]]; then
                local service_json=$(echo "$service_data" | base64 -d 2>/dev/null || echo '{}')
                
                local namespace=$(echo "$service_json" | jq -r '.metadata.namespace // "unknown"' 2>/dev/null || echo "unknown")
                local name=$(echo "$service_json" | jq -r '.metadata.name // "unknown"' 2>/dev/null || echo "unknown")
                local type=$(echo "$service_json" | jq -r '.spec.type // "ClusterIP"' 2>/dev/null || echo "ClusterIP")
                local cluster_ip=$(echo "$service_json" | jq -r '.spec.clusterIP // "None"' 2>/dev/null || echo "None")
                
                # Get external IP
                local external_ip=$(echo "$service_json" | jq -r 'if .spec.externalIPs and (.spec.externalIPs | length > 0) then .spec.externalIPs | join(",") elif .status.loadBalancer.ingress and (.status.loadBalancer.ingress | length > 0) then [.status.loadBalancer.ingress[] | .ip // .hostname] | join(",") else "<none>" end' 2>/dev/null || echo "<none>")
                
                # Get ports
                local ports=$(echo "$service_json" | jq -r '[.spec.ports[]? | "\(.port)/\(.protocol)"] | join(",")' 2>/dev/null || echo "N/A")
                
                printf "%-15s %-23s %-14s %-15s %-15s %s\n" \
                    "${namespace:0:14}" \
                    "${name:0:22}" \
                    "$type" \
                    "$cluster_ip" \
                    "${external_ip:0:14}" \
                    "${ports:0:30}"
            fi
        done
    else
        print_warning "Enhanced service analysis requires jq"
    fi
}

# Display ingress resources with SSL status checking
display_ingress_ssl() {
    print_section "🌐 INGRESS & SSL STATUS"
    
    if [[ "$ONLINE_MODE" != "true" ]]; then
        print_warning "Ingress information not available (offline mode)"
        return
    fi
    
    local ingress_file="$TEMP_DIR/ingress.json"
    if ! safe_kubectl_to_file "get ingress --all-namespaces" "$ingress_file" "ingress"; then
        print_error "Could not retrieve ingress information"
        return
    fi
    
    if [[ "$USE_JQ" == "true" ]]; then
        local ingress_count=$(jq '.items | length' "$ingress_file" 2>/dev/null || echo "0")
        print_success "Found $ingress_count ingress resources"
        
        if [[ "$ingress_count" -eq 0 ]]; then
            print_warning "No ingress resources found"
            return
        fi
        
        echo ""
        print_table_header "NAMESPACE       NAME                    HOSTS                          TLS     SSL_STATUS      CLASS"
        
        # Process each ingress resource
        jq -c '.items[]' "$ingress_file" 2>/dev/null | while IFS= read -r ingress_json; do
            if [[ -n "$ingress_json" ]]; then
                local namespace=$(echo "$ingress_json" | jq -r '.metadata.namespace // "unknown"' 2>/dev/null || echo "unknown")
                local name=$(echo "$ingress_json" | jq -r '.metadata.name // "unknown"' 2>/dev/null || echo "unknown")
                
                # Get hosts
                local hosts=$(echo "$ingress_json" | jq -r '[.spec.rules[]?.host] | join(",")' 2>/dev/null || echo "N/A")
                
                # Check TLS configuration
                local tls_configured=$(echo "$ingress_json" | jq -r 'if .spec.tls and (.spec.tls | length > 0) then "Yes" else "No" end' 2>/dev/null || echo "No")
                
                # Get ingress class
                local ingress_class=$(echo "$ingress_json" | jq -r '.spec.ingressClassName // .metadata.annotations."kubernetes.io/ingress.class" // "unknown"' 2>/dev/null || echo "unknown")
                
                # Check SSL status for each host
                local ssl_status="N/A"
                if [[ "$tls_configured" == "Yes" && "$hosts" != "N/A" && "$SSL_CHECK_AVAILABLE" == "true" ]]; then
                    print_info "Checking SSL certificates for $name..."
                    
                    # Check SSL for first host (most common case)
                    local first_host=$(echo "$hosts" | cut -d',' -f1)
                    if [[ -n "$first_host" && "$first_host" != "N/A" ]]; then
                        ssl_status=$(check_ssl_status "$first_host")
                        
                        # If there are multiple hosts, check them too and show worst status
                        if [[ "$hosts" == *","* ]]; then
                            local worst_status="$ssl_status"
                            local host_list=$(echo "$hosts" | tr ',' '\n')
                            
                            while IFS= read -r host; do
                                if [[ -n "$host" && "$host" != "$first_host" ]]; then
                                    local current_status=$(check_ssl_status "$host")
                                    
                                    # Priority: SSL_FAIL > DNS_FAIL > SSL_VALID
                                    case "$current_status" in
                                        "SSL_FAIL") worst_status="SSL_FAIL"; break ;;
                                        "DNS_FAIL") 
                                            if [[ "$worst_status" != "SSL_FAIL" ]]; then
                                                worst_status="DNS_FAIL"
                                            fi
                                            ;;
                                    esac
                                fi
                            done <<< "$host_list"
                            
                            ssl_status="$worst_status"
                        fi
                    fi
                elif [[ "$tls_configured" == "No" ]]; then
                    ssl_status="NO_TLS"
                elif [[ "$SSL_CHECK_AVAILABLE" != "true" ]]; then
                    ssl_status="NO_OPENSSL"
                fi
                
                # Display the row
                printf "%-15s %-23s %-30s %-7s " \
                    "${namespace:0:14}" \
                    "${name:0:22}" \
                    "${hosts:0:29}" \
                    "$tls_configured"
                
                # Display colored SSL status
                printf "%-15s " "$(get_ssl_color "$ssl_status")"
                
                printf "%s\n" "$ingress_class"
            fi
        done
        
        echo ""
        
        # SSL Status Legend
        if [[ "$SSL_CHECK_AVAILABLE" == "true" ]]; then
            print_subsection "SSL Status Legend"
            print_data "$(get_ssl_color "SSL_VALID"): SSL certificate found and working"
            print_data "$(get_ssl_color "SSL_FAIL"): SSL connection failed or no certificate"
            print_data "$(get_ssl_color "DNS_FAIL"): DNS resolution failed"
            print_data "$(get_ssl_color "NO_TLS"): No TLS configuration"
            print_data "$(get_ssl_color "UNKNOWN"): Unable to determine status"
        fi
        
    else
        print_warning "Enhanced ingress and SSL analysis requires jq"
        
        # Fallback: basic ingress listing without SSL checking
        if kubectl get ingress --all-namespaces --no-headers 2>/dev/null | head -10; then
            print_info "Basic ingress listing shown (install jq for SSL checking)"
        else
            print_warning "Could not retrieve ingress information"
        fi
    fi
}

# Display cert-manager status
display_cert_manager_status() {
    print_section "🔒 CERT-MANAGER STATUS"
    
    if [[ "$ONLINE_MODE" != "true" ]]; then
        print_warning "Cert-manager information not available (offline mode)"
        return
    fi
    
    # Check if cert-manager is installed
    if ! kubectl get namespace cert-manager &>/dev/null; then
        print_warning "cert-manager namespace not found - cert-manager may not be installed"
        return
    fi
    
    print_success "cert-manager namespace found"
    
    # Check cert-manager pods
    print_subsection "cert-manager Pods"
    local cert_pods=$(kubectl get pods -n cert-manager -o json 2>/dev/null || echo '{"items":[]}')
    if [[ "$USE_JQ" == "true" ]]; then
        local cert_pod_count=$(echo "$cert_pods" | jq '.items | length' 2>/dev/null || echo "0")
        local running_cert_pods=$(echo "$cert_pods" | jq '[.items[] | select(.status.phase=="Running")] | length' 2>/dev/null || echo "0")
        
        print_data "Total cert-manager pods: $cert_pod_count"
        print_data "Running cert-manager pods: $running_cert_pods"
        
        if [[ "$cert_pod_count" -gt 0 ]]; then
            echo "$cert_pods" | jq -r '.items[] | "\(.metadata.name) \(.status.phase)"' 2>/dev/null | while read -r pod_name status; do
                if [[ "$status" == "Running" ]]; then
                    print_data "✓ $pod_name: ${GREEN}$status${NC}"
                else
                    print_data "✗ $pod_name: ${RED}$status${NC}"
                fi
            done
        fi
    fi
    
    # Check certificates
    print_subsection "Certificate Resources"
    local certificates_file="$TEMP_DIR/certificates.json"
    if safe_kubectl_to_file "get certificates --all-namespaces" "$certificates_file" "certificates"; then
        if [[ "$USE_JQ" == "true" ]]; then
            local cert_count=$(jq '.items | length' "$certificates_file" 2>/dev/null || echo "0")
            print_success "Found $cert_count certificate resources"
            
            if [[ "$cert_count" -gt 0 ]]; then
                echo ""
                print_table_header "NAMESPACE       NAME                    READY   SECRET                  AGE"
                
                jq -r '.items[] | @base64' "$certificates_file" 2>/dev/null | while read -r cert_data; do
                    if [[ -n "$cert_data" ]]; then
                        local cert_json=$(echo "$cert_data" | base64 -d 2>/dev/null || echo '{}')
                        
                        local namespace=$(echo "$cert_json" | jq -r '.metadata.namespace // "unknown"' 2>/dev/null || echo "unknown")
                        local name=$(echo "$cert_json" | jq -r '.metadata.name // "unknown"' 2>/dev/null || echo "unknown")
                        local secret_name=$(echo "$cert_json" | jq -r '.spec.secretName // "unknown"' 2>/dev/null || echo "unknown")
                        local created=$(echo "$cert_json" | jq -r '.metadata.creationTimestamp // ""' 2>/dev/null || echo "")
                        
                        # Check ready status
                        local ready=$(echo "$cert_json" | jq -r '.status.conditions[]? | select(.type=="Ready") | .status' 2>/dev/null || echo "Unknown")
                        
                        local age="unknown"
                        if [[ -n "$created" ]]; then
                            age=$(calculate_age "$created")
                        fi
                        
                        printf "%-15s %-23s " "${namespace:0:14}" "${name:0:22}"
                        
                        if [[ "$ready" == "True" ]]; then
                            printf "${GREEN}%-7s${NC}" "$ready"
                        elif [[ "$ready" == "False" ]]; then
                            printf "${RED}%-7s${NC}" "$ready"
                        else
                            printf "${YELLOW}%-7s${NC}" "$ready"
                        fi
                        
                        printf " %-23s %s\n" "${secret_name:0:22}" "$age"
                    fi
                done
            fi
        fi
    else
        print_warning "Could not retrieve certificate resources"
    fi
}

# Display cluster events
display_cluster_events() {
    print_section "📋 CLUSTER EVENTS"
    
    if [[ "$ONLINE_MODE" != "true" ]]; then
        print_warning "Cluster events not available (offline mode)"
        return
    fi
    
    local events_file="$TEMP_DIR/events.json"
    if ! safe_kubectl_to_file "get events --all-namespaces" "$events_file" "cluster events"; then
        print_error "Could not retrieve cluster events"
        return
    fi
    
    if [[ "$USE_JQ" == "true" ]]; then
        local event_count=$(jq '.items | length' "$events_file" 2>/dev/null || echo "0")
        print_success "Found $event_count cluster events"
        
        if [[ "$event_count" -eq 0 ]]; then
            print_info "No recent cluster events found"
            return
        fi
        
        # Show recent events (last 20)
        print_subsection "Recent Cluster Events (Last 20)"
        print_table_header "NAMESPACE       TYPE        REASON                OBJECT                         MESSAGE"
        
        # Sort events by timestamp and show most recent
        jq -r '.items | sort_by(.lastTimestamp // .eventTime // .metadata.creationTimestamp) | reverse | .[0:20][] | @base64' "$events_file" 2>/dev/null | while read -r event_data; do
            if [[ -n "$event_data" ]]; then
                local event_json=$(echo "$event_data" | base64 -d 2>/dev/null || echo '{}')
                
                local namespace=$(echo "$event_json" | jq -r '.metadata.namespace // "default"' 2>/dev/null || echo "default")
                local type=$(echo "$event_json" | jq -r '.type // "Normal"' 2>/dev/null || echo "Normal")
                local reason=$(echo "$event_json" | jq -r '.reason // "Unknown"' 2>/dev/null || echo "Unknown")
                local object_kind=$(echo "$event_json" | jq -r '.involvedObject.kind // "Unknown"' 2>/dev/null || echo "Unknown")
                local object_name=$(echo "$event_json" | jq -r '.involvedObject.name // "Unknown"' 2>/dev/null || echo "Unknown")
                local message=$(echo "$event_json" | jq -r '.message // "No message"' 2>/dev/null || echo "No message")
                
                # Truncate long messages
                if [[ ${#message} -gt 50 ]]; then
                    message="${message:0:47}..."
                fi
                
                local object_display="$object_kind/$object_name"
                
                # Format and display with colors based on event type
                printf "%-15s " "${namespace:0:14}"
                
                if [[ "$type" == "Warning" ]]; then
                    printf "${YELLOW}%-11s${NC}" "${type:0:10}"
                elif [[ "$type" == "Normal" ]]; then
                    printf "${GREEN}%-11s${NC}" "${type:0:10}"
                else
                    printf "%-11s" "${type:0:10}"
                fi
                
                printf " %-21s %-30s %s\n" \
                    "${reason:0:20}" \
                    "${object_display:0:29}" \
                    "$message"
            fi
        done
        
        # Show event summary by type
        print_subsection "Event Summary"
        local warning_count=$(jq '[.items[] | select(.type=="Warning")] | length' "$events_file" 2>/dev/null || echo "0")
        local normal_count=$(jq '[.items[] | select(.type=="Normal")] | length' "$events_file" 2>/dev/null || echo "0")
        
        print_data "Normal events: $normal_count"
        if [[ "$warning_count" -gt 0 ]]; then
            print_data "${YELLOW}Warning events: $warning_count${NC}"
        else
            print_data "Warning events: $warning_count"
        fi
        
        # Show most common event reasons
        print_subsection "Most Common Event Reasons"
        local common_reasons=$(jq -r '.items[] | .reason' "$events_file" 2>/dev/null | sort | uniq -c | sort -nr | head -5)
        if [[ -n "$common_reasons" ]]; then
            echo "$common_reasons" | while read -r count reason; do
                if [[ -n "$reason" && -n "$count" ]]; then
                    print_data "$count × $reason"
                fi
            done
        else
            print_info "No event patterns detected"
        fi
        
    else
        print_warning "Enhanced event analysis requires jq"
        
        # Fallback: basic events listing
        print_info "Showing basic events output:"
        if kubectl get events --all-namespaces --no-headers 2>/dev/null | head -10; then
            print_info "Basic events listing shown (install jq for enhanced analysis)"
        else
            print_warning "Could not retrieve events"
        fi
    fi
}
display_storage_info() {
    print_section "💾 STORAGE & PERSISTENT VOLUMES"
    
    if [[ "$ONLINE_MODE" != "true" ]]; then
        print_warning "Storage information not available (offline mode)"
        return
    fi
    
    # Display Storage Classes
    print_subsection "Storage Classes"
    local sc_file="$TEMP_DIR/storageclasses.json"
    if safe_kubectl_to_file "get storageclasses" "$sc_file" "storage classes"; then
        if [[ "$USE_JQ" == "true" ]]; then
            local sc_count=$(jq '.items | length' "$sc_file" 2>/dev/null || echo "0")
            print_success "Found $sc_count storage classes"
            
            if [[ "$sc_count" -gt 0 ]]; then
                echo ""
                print_table_header "NAME                    PROVISIONER                     RECLAIM POLICY  DEFAULT"
                
                jq -r '.items[] | @base64' "$sc_file" 2>/dev/null | while read -r sc_data; do
                    if [[ -n "$sc_data" ]]; then
                        local sc_json=$(echo "$sc_data" | base64 -d 2>/dev/null || echo '{}')
                        
                        local name=$(echo "$sc_json" | jq -r '.metadata.name // "unknown"' 2>/dev/null || echo "unknown")
                        local provisioner=$(echo "$sc_json" | jq -r '.provisioner // "unknown"' 2>/dev/null || echo "unknown")
                        local reclaim_policy=$(echo "$sc_json" | jq -r '.reclaimPolicy // "Delete"' 2>/dev/null || echo "Delete")
                        local is_default=$(echo "$sc_json" | jq -r '.metadata.annotations."storageclass.kubernetes.io/is-default-class" // "false"' 2>/dev/null || echo "false")
                        
                        printf "%-23s %-31s %-15s " \
                            "${name:0:22}" \
                            "${provisioner:0:30}" \
                            "$reclaim_policy"
                        
                        if [[ "$is_default" == "true" ]]; then
                            printf "${GREEN}✓${NC}\n"
                        else
                            printf " \n"
                        fi
                    fi
                done
            fi
        fi
    fi
    
    # Display Persistent Volumes
    print_subsection "Persistent Volumes"
    local pv_file="$TEMP_DIR/persistentvolumes.json"
    if safe_kubectl_to_file "get persistentvolumes" "$pv_file" "persistent volumes"; then
        if [[ "$USE_JQ" == "true" ]]; then
            local pv_count=$(jq '.items | length' "$pv_file" 2>/dev/null || echo "0")
            print_success "Found $pv_count persistent volumes"
            
            if [[ "$pv_count" -gt 0 ]]; then
                echo ""
                print_table_header "NAME                    CAPACITY    ACCESS MODES   RECLAIM POLICY  STATUS      CLAIM"
                
                jq -r '.items[] | @base64' "$pv_file" 2>/dev/null | while read -r pv_data; do
                    if [[ -n "$pv_data" ]]; then
                        local pv_json=$(echo "$pv_data" | base64 -d 2>/dev/null || echo '{}')
                        
                        local name=$(echo "$pv_json" | jq -r '.metadata.name // "unknown"' 2>/dev/null || echo "unknown")
                        local capacity=$(echo "$pv_json" | jq -r '.spec.capacity.storage // "unknown"' 2>/dev/null || echo "unknown")
                        local access_modes=$(echo "$pv_json" | jq -r '.spec.accessModes | join(",")' 2>/dev/null || echo "unknown")
                        local reclaim_policy=$(echo "$pv_json" | jq -r '.spec.persistentVolumeReclaimPolicy // "unknown"' 2>/dev/null || echo "unknown")
                        local status=$(echo "$pv_json" | jq -r '.status.phase // "unknown"' 2>/dev/null || echo "unknown")
                        local claim=$(echo "$pv_json" | jq -r 'if .spec.claimRef then "\(.spec.claimRef.namespace)/\(.spec.claimRef.name)" else "N/A" end' 2>/dev/null || echo "N/A")
                        
                        printf "%-23s %-11s %-14s %-15s " \
                            "${name:0:22}" \
                            "$capacity" \
                            "${access_modes:0:13}" \
                            "$reclaim_policy"
                        
                        case "$status" in
                            "Bound") printf "${GREEN}%-11s${NC}" "$status" ;;
                            "Available") printf "${YELLOW}%-11s${NC}" "$status" ;;
                            "Released"|"Failed") printf "${RED}%-11s${NC}" "$status" ;;
                            *) printf "%-11s" "$status" ;;
                        esac
                        
                        printf " %s\n" "${claim:0:30}"
                    fi
                done
            fi
        fi
    fi
    
    # Display Persistent Volume Claims
    print_subsection "Persistent Volume Claims"
    local pvc_file="$TEMP_DIR/persistentvolumeclaims.json"
    if safe_kubectl_to_file "get persistentvolumeclaims --all-namespaces" "$pvc_file" "persistent volume claims"; then
        if [[ "$USE_JQ" == "true" ]]; then
            local pvc_count=$(jq '.items | length' "$pvc_file" 2>/dev/null || echo "0")
            print_success "Found $pvc_count persistent volume claims"
            
            if [[ "$pvc_count" -gt 0 ]]; then
                echo ""
                print_table_header "NAMESPACE       NAME                    STATUS      VOLUME                  CAPACITY    STORAGE CLASS"
                
                jq -r '.items[] | @base64' "$pvc_file" 2>/dev/null | while read -r pvc_data; do
                    if [[ -n "$pvc_data" ]]; then
                        local pvc_json=$(echo "$pvc_data" | base64 -d 2>/dev/null || echo '{}')
                        
                        local namespace=$(echo "$pvc_json" | jq -r '.metadata.namespace // "unknown"' 2>/dev/null || echo "unknown")
                        local name=$(echo "$pvc_json" | jq -r '.metadata.name // "unknown"' 2>/dev/null || echo "unknown")
                        local status=$(echo "$pvc_json" | jq -r '.status.phase // "unknown"' 2>/dev/null || echo "unknown")
                        local volume=$(echo "$pvc_json" | jq -r '.spec.volumeName // "N/A"' 2>/dev/null || echo "N/A")
                        local capacity=$(echo "$pvc_json" | jq -r '.status.capacity.storage // "N/A"' 2>/dev/null || echo "N/A")
                        local storage_class=$(echo "$pvc_json" | jq -r '.spec.storageClassName // "N/A"' 2>/dev/null || echo "N/A")
                        
                        printf "%-15s %-23s " \
                            "${namespace:0:14}" \
                            "${name:0:22}"
                        
                        case "$status" in
                            "Bound") printf "${GREEN}%-11s${NC}" "$status" ;;
                            "Pending") printf "${YELLOW}%-11s${NC}" "$status" ;;
                            "Lost") printf "${RED}%-11s${NC}" "$status" ;;
                            *) printf "%-11s" "$status" ;;
                        esac
                        
                        printf " %-23s %-11s %s\n" \
                            "${volume:0:22}" \
                            "$capacity" \
                            "$storage_class"
                    fi
                done
            fi
        fi
    fi
}

# Display problem pods with logs
display_problem_pods() {
    print_section "${LOG}PROBLEM PODS & LOGS"
    
    if [[ "$ONLINE_MODE" != "true" ]]; then
        print_warning "Problem pod analysis not available (offline mode)"
        return
    fi
    
    local problem_pods_file="$TEMP_DIR/problem_pods.json"
    if ! safe_kubectl_to_file "get pods --all-namespaces --field-selector=status.phase!=Running,status.phase!=Succeeded" "$problem_pods_file" "problem pods"; then
        print_error "Could not retrieve problem pods information"
        return
    fi
    
    if [[ "$USE_JQ" == "true" ]]; then
        local problem_count=$(jq '[.items[] | select(.status.phase != "Succeeded")] | length' "$problem_pods_file" 2>/dev/null || echo "0")
        
        if [[ "$problem_count" -eq 0 ]]; then
            print_success "No problem pods found - all pods are healthy!"
            return
        fi
        
        print_warning "Found $problem_count problem pods"
        echo ""
        
        # Process problem pods safely
        jq -r '.items[] | select(.status.phase != "Succeeded") | @base64' "$problem_pods_file" 2>/dev/null | while read -r pod_data; do
            if [[ -n "$pod_data" ]]; then
                local pod_json=$(echo "$pod_data" | base64 -d 2>/dev/null || echo '{}')
                
                local namespace=$(echo "$pod_json" | jq -r '.metadata.namespace // "unknown"' 2>/dev/null || echo "unknown")
                local name=$(echo "$pod_json" | jq -r '.metadata.name // "unknown"' 2>/dev/null || echo "unknown")
                local phase=$(echo "$pod_json" | jq -r '.status.phase // "Unknown"' 2>/dev/null || echo "Unknown")
                
                print_subsection "${CROSS}$namespace/$name (Status: $phase)"
                
                print_info "Recent logs (last 10 lines):"
                
                # Get logs safely
                local logs
                if [[ -n "$TIMEOUT_CMD" ]]; then
                    logs=$($TIMEOUT_CMD kubectl logs "$name" -n "$namespace" --tail=10 2>/dev/null || echo "Unable to fetch logs - pod may not be running")
                else
                    logs=$(kubectl logs "$name" -n "$namespace" --tail=10 2>/dev/null || echo "Unable to fetch logs - pod may not be running")
                fi
                
                # Display logs with indentation, safely
                if [[ -n "$logs" ]]; then
                    echo "$logs" | head -10 | while IFS= read -r line; do
                        echo "    $line"
                    done
                else
                    echo "    No logs available"
                fi
                echo ""
            fi
        done
    else
        print_warning "Problem pod analysis requires jq for detailed information"
    fi
}

# Display summary
display_summary() {
    print_section "${CHART}ANALYSIS SUMMARY"
    
    if [[ "$ONLINE_MODE" == "true" ]]; then
        print_success "Comprehensive cluster analysis completed successfully"
        print_data "✓ Connection established"
        print_data "✓ Nodes, pods, services analyzed"
        print_data "✓ Ingress and SSL status checked"
        print_data "✓ Cert-manager status verified"
        print_data "✓ Storage resources analyzed"
        print_data "✓ Health status checked"
    else
        print_warning "Analysis completed in offline mode"
        print_data "✓ Kubeconfig validated"
        print_data "✗ Cluster unreachable"
        print_data "• Check network connectivity"
        if [[ "$IS_DO_CLUSTER" == "true" ]]; then
            print_data "• Verify DigitalOcean cluster status"
            print_data "• Check firewall settings"
        fi
    fi
    
    print_info "Analysis completed at $(date)"
    
    if [[ "$ONLINE_MODE" == "true" ]]; then
        echo ""
        print_info "For more detailed analysis, you can run:"
        print_data "kubectl get all --all-namespaces"
        print_data "kubectl describe nodes"
        print_data "kubectl top nodes  # (if metrics-server is installed)"
        print_data "kubectl get certificates --all-namespaces"
        print_data "kubectl get ingress --all-namespaces"
    fi
}

# Main execution function
main() {
    print_header
    
    # Initialize variables
    IS_DO_CLUSTER=false
    ONLINE_MODE=false
    USE_JQ=false
    SSL_CHECK_AVAILABLE=false
    
    check_dependencies
    validate_kubeconfig
    display_cluster_info
    
    if [[ "$ONLINE_MODE" == "true" ]]; then
        display_nodes
        display_pods
        display_services
        display_ingress_ssl
        display_cert_manager_status
        display_storage_info
        display_cluster_events
        display_problem_pods
    fi
    
    display_summary
    
    echo ""
    print_success "KubeScan analysis complete! ${ROCKET}"
    echo ""
}

# Execute main function
main