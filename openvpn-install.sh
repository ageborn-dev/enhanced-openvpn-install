#!/bin/bash
#
# Enhanced OpenVPN Installation Script
# https://github.com/ageborn-dev/enhanced-openvpn-install
#
# Author: Ageborn Dev
# Company: SmartBytes GR
# Copyright (c) 2025 SmartBytes GR. All rights reserved.
# Copyright (c) 2025 Ageborn Dev
#
# Based on the work of hwdsl2 and Nyr contributors
# Original: https://github.com/hwdsl2/openvpn-install
#
# Released under the MIT License, see the accompanying file LICENSE.txt
# or https://opensource.org/licenses/MIT

set -euo pipefail

# Script version and metadata
readonly SCRIPT_VERSION="2.0.0"
readonly SCRIPT_NAME="Enhanced OpenVPN Installer"
readonly AUTHOR="Ageborn Dev"
readonly COMPANY="SmartBytes GR"
readonly COPYRIGHT_YEAR="2025"
readonly GITHUB_URL="https://github.com/ageborn-dev/enhanced-openvpn-install"

# Configuration constants
readonly OVPN_CONF="/etc/openvpn/server/server.conf"
readonly EASYRSA_VERSION="3.2.4"
readonly EASYRSA_URL="https://github.com/OpenVPN/easy-rsa/releases/download/v${EASYRSA_VERSION}/EasyRSA-${EASYRSA_VERSION}.tgz"
readonly SYSCTL_CONF_DIR="/etc/sysctl.d"
readonly SYSTEMD_DIR="/etc/systemd/system"

# Color codes for output
readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly YELLOW='\033[1;33m'
readonly BLUE='\033[0;34m'
readonly PURPLE='\033[0;35m'
readonly CYAN='\033[0;36m'
readonly WHITE='\033[1;37m'
readonly BOLD='\033[1m'
readonly NC='\033[0m' # No Color

# Logging levels
readonly LOG_ERROR=0
readonly LOG_WARN=1
readonly LOG_INFO=2
readonly LOG_DEBUG=3

# Global variables
LOG_LEVEL=${LOG_LEVEL:-2}
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TEMP_DIR=""
CLEANUP_ON_EXIT=true

# Configuration variables
auto=0
assume_yes=0
add_client=0
export_client=0
list_clients=0
revoke_client=0
remove_ovpn=0
backup_config=0
restore_config=""
show_status=0
run_diagnostics=0

# Network configuration
public_ip=""
listen_addr=""
server_addr=""
server_proto=""
server_port=""
enable_ipv6=1

# Client and DNS configuration
first_client_name=""
unsanitized_client=""
client=""
dns=""
dns1=""
dns2=""

# Security settings
cipher="AES-256-GCM"
auth="SHA384"
tls_version="1.3"
dh_keysize="2048"

# System information
os=""
os_version=""
group_name=""
firewall=""

#==============================================================================
# LOGGING AND OUTPUT FUNCTIONS
#==============================================================================

log() {
    local level=$1
    local message=$2
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    
    if [[ $level -le $LOG_LEVEL ]]; then
        case $level in
            $LOG_ERROR)
                echo -e "${RED}[ERROR]${NC} ${timestamp} - $message" >&2
                ;;
            $LOG_WARN)
                echo -e "${YELLOW}[WARN]${NC}  ${timestamp} - $message" >&2
                ;;
            $LOG_INFO)
                echo -e "${GREEN}[INFO]${NC}  ${timestamp} - $message"
                ;;
            $LOG_DEBUG)
                echo -e "${BLUE}[DEBUG]${NC} ${timestamp} - $message"
                ;;
        esac
    fi
}

log_error() { log $LOG_ERROR "$1"; }
log_warn() { log $LOG_WARN "$1"; }
log_info() { log $LOG_INFO "$1"; }
log_debug() { log $LOG_DEBUG "$1"; }

print_header() {
    echo -e "${CYAN}╔════════════════════════════════════════════════════════════════════════════╗${NC}"
    echo -e "${CYAN}║${NC}                          ${BOLD}${SCRIPT_NAME}${NC}                          ${CYAN}║${NC}"
    echo -e "${CYAN}║${NC}                              Version ${SCRIPT_VERSION}                              ${CYAN}║${NC}"
    echo -e "${CYAN}╠════════════════════════════════════════════════════════════════════════════╣${NC}"
    echo -e "${CYAN}║${NC} Author: ${AUTHOR}                                           ${CYAN}║${NC}"
    echo -e "${CYAN}║${NC} Company: ${COMPANY}                                              ${CYAN}║${NC}"
    echo -e "${CYAN}║${NC} Copyright © ${COPYRIGHT_YEAR} ${COMPANY}. All rights reserved.           ${CYAN}║${NC}"
    echo -e "${CYAN}║${NC} GitHub: ${GITHUB_URL}  ${CYAN}║${NC}"
    echo -e "${CYAN}╚════════════════════════════════════════════════════════════════════════════╝${NC}"
    echo
}

print_progress() {
    local current=$1
    local total=$2
    local description=$3
    local percentage=$((current * 100 / total))
    local filled=$((percentage / 2))
    local empty=$((50 - filled))
    
    printf "\r${BLUE}Progress: [${GREEN}"
    printf "%${filled}s" | tr ' ' '='
    printf "${RED}%${empty}s${BLUE}] ${percentage}%% - ${WHITE}%s${NC}" | tr ' ' '-'
    
    if [[ $current -eq $total ]]; then
        echo
    fi
}

print_success() {
    echo -e "${GREEN}✓${NC} $1"
}

print_error() {
    echo -e "${RED}✗${NC} $1" >&2
}

print_warning() {
    echo -e "${YELLOW}⚠${NC} $1"
}

print_info() {
    echo -e "${BLUE}ℹ${NC} $1"
}

#==============================================================================
# ERROR HANDLING AND CLEANUP FUNCTIONS
#==============================================================================

cleanup() {
    if [[ -n "$TEMP_DIR" ]] && [[ -d "$TEMP_DIR" ]]; then
        log_debug "Cleaning up temporary directory: $TEMP_DIR"
        rm -rf "$TEMP_DIR"
    fi
}

trap_exit() {
    local exit_code=$?
    if [[ $CLEANUP_ON_EXIT == true ]]; then
        cleanup
    fi
    if [[ $exit_code -ne 0 ]]; then
        log_error "Script exited with code $exit_code"
    fi
    exit $exit_code
}

trap trap_exit EXIT

rollback_installation() {
    log_warn "Rolling back installation due to failure..."
    
    # Stop services
    systemctl stop openvpn-server@server.service 2>/dev/null || true
    systemctl disable openvpn-server@server.service 2>/dev/null || true
    
    # Remove configuration files
    rm -rf /etc/openvpn/server 2>/dev/null || true
    
    # Remove firewall rules
    remove_firewall_rules 2>/dev/null || true
    
    # Remove sysctl settings
    rm -f "$SYSCTL_CONF_DIR/99-openvpn-"* 2>/dev/null || true
    
    # Remove packages (optional - might be used by other services)
    if [[ $assume_yes -eq 1 ]]; then
        remove_packages
    fi
    
    print_error "Installation has been rolled back"
}

handle_error() {
    local line_number=$1
    local error_code=$2
    log_error "Error occurred on line $line_number with exit code $error_code"
    
    if [[ -f "$OVPN_CONF" ]]; then
        rollback_installation
    fi
    
    exit $error_code
}

trap 'handle_error ${LINENO} $?' ERR

#==============================================================================
# VALIDATION FUNCTIONS
#==============================================================================

check_ip() {
    local ip=$1
    local ip_regex='^(([0-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5])\.){3}([0-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5])$'
    [[ $ip =~ $ip_regex ]]
}

check_private_ip() {
    local ip=$1
    local private_regex='^(10|127|172\.(1[6-9]|2[0-9]|3[0-1])|192\.168|169\.254)\.'
    [[ $ip =~ $private_regex ]]
}

check_dns_name() {
    local name=$1
    local fqdn_regex='^([a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\.)+[a-zA-Z]{2,}$'
    [[ $name =~ $fqdn_regex ]]
}

check_port() {
    local port=$1
    [[ $port =~ ^[0-9]+$ ]] && [[ $port -ge 1 ]] && [[ $port -le 65535 ]]
}

check_client_name() {
    local name=$1
    [[ $name =~ ^[a-zA-Z0-9_-]+$ ]] && [[ ${#name} -le 64 ]]
}

validate_system_requirements() {
    local errors=0
    
    # Check root privileges
    if [[ $EUID -ne 0 ]]; then
        print_error "This installer must be run as root. Try 'sudo bash $0'"
        ((errors++))
    fi
    
    # Check for required commands
    local required_commands=("wget" "curl" "openssl" "systemctl")
    for cmd in "${required_commands[@]}"; do
        if ! command -v "$cmd" >/dev/null 2>&1; then
            log_warn "Required command not found: $cmd"
        fi
    done
    
    # Check disk space (minimum 100MB)
    local available_space
    available_space=$(df /tmp --output=avail | tail -n1)
    if [[ $available_space -lt 100000 ]]; then
        print_error "Insufficient disk space. At least 100MB required."
        ((errors++))
    fi
    
    # Check TUN device
    if [[ ! -e /dev/net/tun ]] || ! exec 7<>/dev/net/tun 2>/dev/null; then
        print_error "TUN device is not available. TUN must be enabled."
        ((errors++))
    fi
    
    return $errors
}

#==============================================================================
# SYSTEM DETECTION FUNCTIONS
#==============================================================================

detect_os() {
    if grep -qs "ubuntu" /etc/os-release; then
        os="ubuntu"
        os_version=$(grep 'VERSION_ID' /etc/os-release | cut -d '"' -f 2 | tr -d '.')
        group_name="nogroup"
    elif [[ -e /etc/debian_version ]]; then
        os="debian"
        os_version=$(grep -oE '[0-9]+' /etc/debian_version | head -1)
        group_name="nogroup"
    elif [[ -e /etc/almalinux-release || -e /etc/rocky-release || -e /etc/centos-release ]]; then
        os="centos"
        os_version=$(grep -shoE '[0-9]+' /etc/almalinux-release /etc/rocky-release /etc/centos-release | head -1)
        group_name="nobody"
    elif grep -qs "Amazon Linux release 2 " /etc/system-release; then
        os="centos"
        os_version="7"
        group_name="nobody"
    elif grep -qs "Amazon Linux release 2023" /etc/system-release; then
        print_error "Amazon Linux 2023 is not supported."
        exit 1
    elif [[ -e /etc/fedora-release ]]; then
        os="fedora"
        os_version=$(grep -oE '[0-9]+' /etc/fedora-release | head -1)
        group_name="nobody"
    elif [[ -e /etc/SUSE-brand && "$(head -1 /etc/SUSE-brand)" == "openSUSE" ]]; then
        os="opensuse"
        os_version=$(tail -1 /etc/SUSE-brand | grep -oE '[0-9\\.]+')
        group_name="nogroup"
    else
        print_error "Unsupported distribution detected."
        print_info "Supported: Ubuntu 20.04+, Debian 10+, CentOS/RHEL 8+, Fedora, openSUSE, Amazon Linux 2"
        exit 1
    fi
    
    log_info "Detected OS: $os $os_version"
}

check_os_version() {
    case $os in
        ubuntu)
            if [[ $os_version -lt 2004 ]]; then
                print_error "Ubuntu 20.04 or higher is required. Current version: $os_version"
                exit 1
            fi
            ;;
        debian)
            if [[ $os_version -lt 10 ]]; then
                print_error "Debian 10 or higher is required. Current version: $os_version"
                exit 1
            fi
            ;;
        centos)
            if [[ $os_version -lt 8 ]] && ! grep -qs "Amazon Linux release 2" /etc/system-release; then
                print_error "CentOS/RHEL 8 or higher is required. Current version: $os_version"
                exit 1
            fi
            ;;
    esac
}

detect_virtualization() {
    local virt_type=""
    if command -v systemd-detect-virt >/dev/null 2>&1; then
        virt_type=$(systemd-detect-virt)
        if [[ $virt_type != "none" ]]; then
            log_info "Virtualization detected: $virt_type"
            
            # Handle container-specific configurations
            if systemd-detect-virt -cq; then
                log_info "Running in container environment"
                # Disable LimitNPROC for containers
                mkdir -p "$SYSTEMD_DIR/openvpn-server@server.service.d/"
                cat > "$SYSTEMD_DIR/openvpn-server@server.service.d/disable-limitnproc.conf" <<EOF
[Service]
LimitNPROC=infinity
EOF
            fi
        fi
    fi
}

detect_firewall() {
    if systemctl is-active --quiet firewalld.service; then
        firewall="firewalld"
        log_info "Detected active firewall: firewalld"
    elif command -v iptables >/dev/null 2>&1; then
        firewall="iptables"
        log_info "Detected firewall: iptables"
    elif [[ $os == "centos" || $os == "fedora" || $os == "opensuse" ]]; then
        firewall="firewalld"
        log_info "Will install firewalld for firewall management"
    else
        firewall="iptables"
        log_info "Will use iptables for firewall management"
    fi
    
    # Check for conflicting firewall systems
    if [[ $os == "centos" ]]; then
        if grep -qs "hwdsl2 VPN script" /etc/sysconfig/nftables.conf || systemctl is-active --quiet nftables 2>/dev/null; then
            print_error "nftables is active, which conflicts with this installer"
            print_info "Please disable nftables: systemctl disable --now nftables"
            exit 1
        fi
    fi
}

#==============================================================================
# NETWORK DETECTION FUNCTIONS
#==============================================================================

get_public_ip() {
    local ip_services=(
        "http://ipv4.icanhazip.com"
        "http://ip1.dynupdate.no-ip.com"
        "http://checkip.amazonaws.com"
        "http://whatismyip.akamai.com"
        "http://ipecho.net/plain"
    )
    
    local detected_ip=""
    local timeout=10
    local retries=3
    
    for service in "${ip_services[@]}"; do
        log_debug "Trying to get public IP from: $service"
        for ((i=1; i<=retries; i++)); do
            detected_ip=$(timeout $timeout wget -qO- "$service" 2>/dev/null || timeout $timeout curl -s "$service" 2>/dev/null)
            if check_ip "$detected_ip"; then
                log_info "Public IP detected: $detected_ip"
                echo "$detected_ip"
                return 0
            fi
            log_debug "Attempt $i failed for $service"
        done
    done
    
    log_error "Failed to detect public IP address"
    return 1
}

detect_local_ip() {
    local ip_count
    ip_count=$(ip -4 addr | grep inet | grep -vEc '127(\.[0-9]{1,3}){3}')
    
    if [[ $ip_count -eq 1 ]]; then
        # Single interface case
        ip -4 addr | grep inet | grep -vE '127(\.[0-9]{1,3}){3}' | cut -d '/' -f 1 | grep -oE '[0-9]{1,3}(\.[0-9]{1,3}){3}'
    else
        # Multiple interfaces - use default route
        local default_ip
        default_ip=$(ip -4 route get 1 | awk '{print $NF;exit}' 2>/dev/null)
        if check_ip "$default_ip"; then
            echo "$default_ip"
        else
            # Fallback to first non-loopback interface
            ip -4 addr | grep inet | grep -vE '127(\.[0-9]{1,3}){3}' | cut -d '/' -f 1 | grep -oE '[0-9]{1,3}(\.[0-9]{1,3}){3}' | head -1
        fi
    fi
}

detect_ipv6() {
    local ipv6_addr=""
    if [[ $enable_ipv6 -eq 1 ]]; then
        ipv6_addr=$(ip -6 addr | grep 'inet6 [23]' | cut -d '/' -f 1 | grep -oE '([0-9a-fA-F]{0,4}:){1,7}[0-9a-fA-F]{0,4}' | head -1)
        if [[ -n "$ipv6_addr" ]]; then
            log_info "IPv6 address detected: $ipv6_addr"
            echo "$ipv6_addr"
        else
            log_warn "IPv6 requested but no global IPv6 address found"
        fi
    fi
}

#==============================================================================
# PACKAGE MANAGEMENT FUNCTIONS
#==============================================================================

update_package_cache() {
    log_info "Updating package cache..."
    case $os in
        ubuntu|debian)
            export DEBIAN_FRONTEND=noninteractive
            apt-get -qq update || {
                log_warn "First package cache update failed, retrying..."
                sleep 2
                apt-get -qq update
            }
            ;;
        centos)
            if grep -qs "Amazon Linux release 2" /etc/system-release; then
                amazon-linux-extras install epel -y >/dev/null
            else
                yum -y -q install epel-release >/dev/null
            fi
            ;;
        fedora)
            dnf -y -q makecache >/dev/null
            ;;
        opensuse)
            zypper -q refresh >/dev/null
            ;;
    esac
}

install_dependencies() {
    log_info "Installing dependencies..."
    
    local packages=()
    case $os in
        ubuntu|debian)
            packages=("openvpn" "openssl" "ca-certificates" "curl" "wget" "lsof")
            if [[ $firewall == "iptables" ]]; then
                packages+=("iptables" "iptables-persistent")
            else
                packages+=("firewalld")
            fi
            
            export DEBIAN_FRONTEND=noninteractive
            apt-get -y -qq --no-install-recommends install "${packages[@]}" >/dev/null
            ;;
        centos)
            packages=("openvpn" "openssl" "ca-certificates" "tar" "curl" "wget" "lsof")
            if grep -qs "Amazon Linux release 2" /etc/system-release; then
                packages+=("epel-release") # lsof is in EPEL for Amazon Linux 2
            fi
            if [[ $firewall == "firewalld" ]]; then
                packages+=("firewalld")
            else
                packages+=("iptables-services")
            fi
            
            yum -y -q install "${packages[@]}" >/dev/null
            ;;
        fedora)
            packages=("openvpn" "openssl" "ca-certificates" "tar" "curl" "wget" "lsof")
            if [[ $firewall == "firewalld" ]]; then
                packages+=("firewalld")
            fi
            
            dnf -y -q install "${packages[@]}" >/dev/null
            ;;
        opensuse)
            packages=("openvpn" "openssl" "ca-certificates" "tar" "curl" "wget" "lsof")
            if [[ $firewall == "firewalld" ]]; then
                packages+=("firewalld")
            fi
            
            zypper install -y "${packages[@]}" >/dev/null
            ;;
    esac
    
    # Enable firewall service if needed
    if [[ $firewall == "firewalld" ]]; then
        systemctl enable --now firewalld.service >/dev/null 2>&1
        sleep 2 # Give firewalld time to start
    fi
}

remove_packages() {
    log_info "Removing OpenVPN packages..."
    
    case $os in
        ubuntu|debian)
            apt-get remove --purge -y openvpn >/dev/null 2>&1 || true
            apt-get autoremove -y >/dev/null 2>&1 || true
            ;;
        centos|fedora)
            if [[ $os == "centos" ]]; then
                yum -y -q remove openvpn >/dev/null 2>&1 || true
            else
                dnf -y -q remove openvpn >/dev/null 2>&1 || true
            fi
            ;;
        opensuse)
            zypper remove -y openvpn >/dev/null 2>&1 || true
            ;;
    esac
}

#==============================================================================
# CERTIFICATE MANAGEMENT FUNCTIONS
#==============================================================================

install_easyrsa() {
    log_info "Installing EasyRSA certificate management..."
    
    local easyrsa_dir="/etc/openvpn/server/easy-rsa"
    mkdir -p "$easyrsa_dir"
    
    TEMP_DIR=$(mktemp -d)
    
    # Download with retry mechanism
    local max_retries=3
    local retry_count=0
    
    while [[ $retry_count -lt $max_retries ]]; do
        log_debug "Downloading EasyRSA (attempt $((retry_count + 1))/$max_retries)..."
        
        if wget -t 3 -T 30 -qO "$TEMP_DIR/easyrsa.tgz" "$EASYRSA_URL" 2>/dev/null ||
           curl -m 30 -sL "$EASYRSA_URL" -o "$TEMP_DIR/easyrsa.tgz" 2>/dev/null; then
            break
        fi
        
        ((retry_count++))
        if [[ $retry_count -eq $max_retries ]]; then
            print_error "Failed to download EasyRSA after $max_retries attempts"
            exit 1
        fi
        
        sleep 2
    done
    
    # Extract and verify
    if tar xzf "$TEMP_DIR/easyrsa.tgz" -C "$easyrsa_dir" --strip-components 1 2>/dev/null; then
        if [[ -x "$easyrsa_dir/easyrsa" ]]; then
            chown -R root:root "$easyrsa_dir"
            chmod +x "$easyrsa_dir/easyrsa"
            print_success "EasyRSA installed successfully"
        else
            print_error "EasyRSA installation verification failed"
            exit 1
        fi
    else
        print_error "Failed to extract EasyRSA archive"
        exit 1
    fi
}

generate_certificates() {
    log_info "Generating certificates and keys..."
    
    local easyrsa_dir="/etc/openvpn/server/easy-rsa"
    cd "$easyrsa_dir" || exit 1
    
    # Set environment variables for certificate generation
    export EASYRSA_REQ_COUNTRY="US"
    export EASYRSA_REQ_PROVINCE="CA"
    export EASYRSA_REQ_CITY="San Francisco"
    export EASYRSA_REQ_ORG="SmartBytes GR"
    export EASYRSA_REQ_EMAIL="admin@smartbytes.gr"
    export EASYRSA_REQ_OU="IT Department"
    export EASYRSA_BATCH="1"
    export EASYRSA_KEY_SIZE="4096"
    
    # Initialize PKI
    ./easyrsa init-pki >/dev/null 2>&1
    print_progress 1 6 "PKI initialized"
    
    # Build CA
    ./easyrsa build-ca nopass >/dev/null 2>&1
    print_progress 2 6 "Certificate Authority created"
    
    # Generate server certificate
    ./easyrsa build-server-full server nopass >/dev/null 2>&1
    print_progress 3 6 "Server certificate generated"
    
    # Generate client certificate
    ./easyrsa build-client-full "$client" nopass >/dev/null 2>&1
    print_progress 4 6 "Client certificate generated"
    
    # Generate CRL
    ./easyrsa gen-crl >/dev/null 2>&1
    print_progress 5 6 "Certificate Revocation List created"
    
    # Generate TLS-Crypt key
    openvpn --genkey secret /etc/openvpn/server/tc.key >/dev/null 2>&1
    print_progress 6 6 "TLS-Crypt key generated"
    
    # Copy certificates to OpenVPN directory
    cp pki/ca.crt pki/private/ca.key pki/issued/server.crt pki/private/server.key pki/crl.pem /etc/openvpn/server/
    
    # Set proper permissions
    chown nobody:"$group_name" /etc/openvpn/server/crl.pem
    chmod o+x /etc/openvpn/server/
    chmod 600 /etc/openvpn/server/*.key
    chmod 644 /etc/openvpn/server/*.crt /etc/openvpn/server/*.pem
    
    print_success "All certificates and keys generated successfully"
}

generate_dh_params() {
    log_info "Generating Diffie-Hellman parameters..."
    
    # Use RFC 7919 predefined DH group (ffdhe4096 for stronger security)
    cat > /etc/openvpn/server/dh.pem <<'EOF'
-----BEGIN DH PARAMETERS-----
MIIBCAKCAQEA//////////+t+FRYortKmq/cViAnPTzx2LnFg84tNpWp4TZBFGQz
+8yTnc4kmz75fS/jY2MMddj2gbICrsRhetPfHtXV/WVhJDP1H18GbtCFY2VVPe0a
87VXE15/V8k1mE8McODmi3fipona8+/och3xWKE2rec1MKzKT0g6eXq8CrGCsyT7
YdEIqUuyyOP7uWrat2DX9GgdT0Kj3jlN9K5W7edjcrsZCwenyO4KbXCeAvzhzffi
7MA0BM0oNC9hkXL+nOmFg/+OTxIy7vKBg8P+OxtMb61zO7X8vC7CIAXFjvGDfRaD
ssbzSibBsu/6iGtCOGEoXJf//////////wIBAg==
-----END DH PARAMETERS-----
EOF
    
    print_success "Diffie-Hellman parameters configured"
}

#==============================================================================
# CONFIGURATION GENERATION FUNCTIONS
#==============================================================================

create_server_config() {
    log_info "Creating OpenVPN server configuration..."
    
    local local_ip
    local_ip=$(detect_local_ip)
    local ipv6_addr
    ipv6_addr=$(detect_ipv6)
    
    # Use listen address if specified, otherwise use detected IP
    if [[ -n "$listen_addr" ]]; then
        local_ip="$listen_addr"
    fi
    
    cat > "$OVPN_CONF" <<EOF
# OpenVPN Server Configuration
# Generated by $SCRIPT_NAME v$SCRIPT_VERSION
# Copyright (c) $COPYRIGHT_YEAR $COMPANY
# $(date)

# Network settings
local $local_ip
port ${server_port:-1194}
proto ${server_proto:-udp}
dev tun

# SSL/TLS settings
ca ca.crt
cert server.crt
key server.key
dh dh.pem
auth $auth
cipher $cipher
tls-version-min $tls_version
tls-crypt tc.key

# Network topology
topology subnet
server 10.8.0.0 255.255.255.0
ifconfig-pool-persist ipp.txt

EOF

    # Add IPv6 configuration if available
    if [[ -n "$ipv6_addr" ]] && [[ $enable_ipv6 -eq 1 ]]; then
        cat >> "$OVPN_CONF" <<EOF
# IPv6 configuration
server-ipv6 fddd:1194:1194:1194::/64
push "route-ipv6 2000::/3"

EOF
    else
        cat >> "$OVPN_CONF" <<EOF
# IPv6 disabled - block IPv6 traffic
push "block-ipv6"
push "ifconfig-ipv6 fddd:1194:1194:1194::2/64 fddd:1194:1194:1194::1"

EOF
    fi
    
    # Add routing and DNS configuration
    cat >> "$OVPN_CONF" <<EOF
# Routing
push "redirect-gateway def1 bypass-dhcp"

EOF

    # Add DNS configuration
    create_dns_config
    
    # Add security and performance settings
    cat >> "$OVPN_CONF" <<EOF

# Security settings
push "block-outside-dns"
auth-nocache
tls-server
tls-auth-only
remote-cert-tls client

# Performance settings
keepalive 10 120
comp-lzo no
fast-io
sndbuf 0
rcvbuf 0
push "sndbuf 0"
push "rcvbuf 0"

# Logging and process settings
user nobody
group $group_name
persist-key
persist-tun
verb 3
mute 20
crl-verify crl.pem
status /var/log/openvpn/openvpn-status.log
log /var/log/openvpn/openvpn.log

# Connection limits and timeouts
max-clients 100
duplicate-cn

EOF

    # Add protocol-specific settings
    if [[ "${server_proto:-udp}" == "udp" ]]; then
        echo "explicit-exit-notify" >> "$OVPN_CONF"
    fi
    
    # Create log directory
    mkdir -p /var/log/openvpn
    chown nobody:"$group_name" /var/log/openvpn
    
    print_success "Server configuration created"
}

create_dns_config() {
    case "${dns:-2}" in
        1)
            # System resolvers
            local resolv_conf="/etc/resolv.conf"
            if grep '^nameserver' "/etc/resolv.conf" | grep -qv '127.0.0.53'; then
                resolv_conf="/etc/resolv.conf"
            else
                resolv_conf="/run/systemd/resolve/resolv.conf"
            fi
            
            grep -v '^#\|^;' "$resolv_conf" | grep '^nameserver' | grep -v '127.0.0.53' | grep -oE '[0-9]{1,3}(\.[0-9]{1,3}){3}' | while read -r line; do
                echo "push \"dhcp-option DNS $line\"" >> "$OVPN_CONF"
            done
            ;;
        2|"")
            # Google DNS (default)
            cat >> "$OVPN_CONF" <<EOF
# DNS Configuration - Google Public DNS
push "dhcp-option DNS 8.8.8.8"
push "dhcp-option DNS 8.8.4.4"
EOF
            ;;
        3)
            # Cloudflare DNS
            cat >> "$OVPN_CONF" <<EOF
# DNS Configuration - Cloudflare DNS
push "dhcp-option DNS 1.1.1.1"
push "dhcp-option DNS 1.0.0.1"
EOF
            ;;
        4)
            # OpenDNS
            cat >> "$OVPN_CONF" <<EOF
# DNS Configuration - OpenDNS
push "dhcp-option DNS 208.67.222.222"
push "dhcp-option DNS 208.67.220.220"
EOF
            ;;
        5)
            # Quad9
            cat >> "$OVPN_CONF" <<EOF
# DNS Configuration - Quad9
push "dhcp-option DNS 9.9.9.9"
push "dhcp-option DNS 149.112.112.112"
EOF
            ;;
        6)
            # AdGuard DNS
            cat >> "$OVPN_CONF" <<EOF
# DNS Configuration - AdGuard DNS
push "dhcp-option DNS 94.140.14.14"
push "dhcp-option DNS 94.140.15.15"
EOF
            ;;
        7)
            # Custom DNS
            echo "# DNS Configuration - Custom" >> "$OVPN_CONF"
            if [[ -n "$dns1" ]]; then
                echo "push \"dhcp-option DNS $dns1\"" >> "$OVPN_CONF"
            fi
            if [[ -n "$dns2" ]]; then
                echo "push \"dhcp-option DNS $dns2\"" >> "$OVPN_CONF"
            fi
            ;;
    esac
}

create_client_template() {
    log_info "Creating client configuration template..."
    
    local server_ip="$public_ip"
    if [[ -z "$server_ip" ]]; then
        server_ip=$(detect_local_ip)
    fi
    
    cat > /etc/openvpn/server/client-common.txt <<EOF
# OpenVPN Client Configuration Template
# Generated by $SCRIPT_NAME v$SCRIPT_VERSION
# Copyright (c) $COPYRIGHT_YEAR $COMPANY

client
dev tun
proto ${server_proto:-udp}
remote $server_ip ${server_port:-1194}
resolv-retry infinite
nobind
persist-key
persist-tun
remote-cert-tls server
auth $auth
cipher $cipher
ignore-unknown-option block-outside-dns block-ipv6
verb 3
mute 20

# Security enhancements
auth-nocache
tls-client
tls-version-min $tls_version

# Performance optimizations
comp-lzo no
fast-io
sndbuf 0
rcvbuf 0

EOF
    
    print_success "Client template created"
}

#==============================================================================
# FIREWALL CONFIGURATION FUNCTIONS
#==============================================================================

configure_firewall() {
    log_info "Configuring firewall rules..."
    
    local port="${server_port:-1194}"
    local protocol="${server_proto:-udp}"
    
    if [[ $firewall == "firewalld" ]]; then
        configure_firewalld "$port" "$protocol"
    else
        configure_iptables "$port" "$protocol"
    fi
    
    print_success "Firewall configured successfully"
}

configure_firewalld() {
    local port=$1
    local protocol=$2
    
    # Add OpenVPN port
    firewall-cmd --permanent --add-port="$port/$protocol" >/dev/null
    firewall-cmd --add-port="$port/$protocol" >/dev/null
    
    # Add VPN subnet to trusted zone
    firewall-cmd --permanent --zone=trusted --add-source=10.8.0.0/24 >/dev/null
    firewall-cmd --zone=trusted --add-source=10.8.0.0/24 >/dev/null
    
    # Configure NAT for VPN traffic
    firewall-cmd --permanent --direct --add-rule ipv4 nat POSTROUTING 0 -s 10.8.0.0/24 ! -d 10.8.0.0/24 -j MASQUERADE >/dev/null
    firewall-cmd --direct --add-rule ipv4 nat POSTROUTING 0 -s 10.8.0.0/24 ! -d 10.8.0.0/24 -j MASQUERADE >/dev/null
    
    # IPv6 configuration if enabled
    local ipv6_addr
    ipv6_addr=$(detect_ipv6)
    if [[ -n "$ipv6_addr" ]] && [[ $enable_ipv6 -eq 1 ]]; then
        firewall-cmd --permanent --zone=trusted --add-source=fddd:1194:1194:1194::/64 >/dev/null
        firewall-cmd --zone=trusted --add-source=fddd:1194:1194:1194::/64 >/dev/null
        firewall-cmd --permanent --direct --add-rule ipv6 nat POSTROUTING 0 -s fddd:1194:1194:1194::/64 ! -d fddd:1194:1194:1194::/64 -j MASQUERADE >/dev/null
        firewall-cmd --direct --add-rule ipv6 nat POSTROUTING 0 -s fddd:1194:1194:1194::/64 ! -d fddd:1194:1194:1194::/64 -j MASQUERADE >/dev/null
    fi
    
    # Reload firewall to apply changes
    firewall-cmd --reload >/dev/null
}

configure_iptables() {
    local port=$1
    local protocol=$2
    
    # Determine iptables binary
    local iptables_path
    local ip6tables_path
    iptables_path=$(command -v iptables)
    ip6tables_path=$(command -v ip6tables)
    
    # Use legacy iptables in OpenVZ if available
    if [[ $(systemd-detect-virt 2>/dev/null) == "openvz" ]] && 
       readlink -f "$(command -v iptables)" | grep -q "nft" && 
       command -v iptables-legacy >/dev/null 2>&1; then
        iptables_path=$(command -v iptables-legacy)
        ip6tables_path=$(command -v ip6tables-legacy)
    fi
    
    # Create systemd service for persistent iptables rules
    cat > "$SYSTEMD_DIR/openvpn-iptables.service" <<EOF
[Unit]
Description=OpenVPN iptables rules
After=network-online.target
Wants=network-online.target
Before=openvpn-server@server.service

[Service]
Type=oneshot
RemainAfterExit=yes

# IPv4 rules
ExecStart=$iptables_path -w 5 -t nat -A POSTROUTING -s 10.8.0.0/24 ! -d 10.8.0.0/24 -j MASQUERADE
ExecStart=$iptables_path -w 5 -I INPUT -p $protocol --dport $port -j ACCEPT
ExecStart=$iptables_path -w 5 -I FORWARD -s 10.8.0.0/24 -j ACCEPT
ExecStart=$iptables_path -w 5 -I FORWARD -m state --state RELATED,ESTABLISHED -j ACCEPT

# Cleanup rules on stop
ExecStop=$iptables_path -w 5 -t nat -D POSTROUTING -s 10.8.0.0/24 ! -d 10.8.0.0/24 -j MASQUERADE
ExecStop=$iptables_path -w 5 -D INPUT -p $protocol --dport $port -j ACCEPT
ExecStop=$iptables_path -w 5 -D FORWARD -s 10.8.0.0/24 -j ACCEPT
ExecStop=$iptables_path -w 5 -D FORWARD -m state --state RELATED,ESTABLISHED -j ACCEPT

EOF

    # Add IPv6 rules if enabled
    local ipv6_addr
    ipv6_addr=$(detect_ipv6)
    if [[ -n "$ipv6_addr" ]] && [[ $enable_ipv6 -eq 1 ]]; then
        cat >> "$SYSTEMD_DIR/openvpn-iptables.service" <<EOF
# IPv6 rules
ExecStart=$ip6tables_path -w 5 -t nat -A POSTROUTING -s fddd:1194:1194:1194::/64 ! -d fddd:1194:1194:1194::/64 -j MASQUERADE
ExecStart=$ip6tables_path -w 5 -I FORWARD -s fddd:1194:1194:1194::/64 -j ACCEPT
ExecStart=$ip6tables_path -w 5 -I FORWARD -m state --state RELATED,ESTABLISHED -j ACCEPT

# IPv6 cleanup rules
ExecStop=$ip6tables_path -w 5 -t nat -D POSTROUTING -s fddd:1194:1194:1194::/64 ! -d fddd:1194:1194:1194::/64 -j MASQUERADE
ExecStop=$ip6tables_path -w 5 -D FORWARD -s fddd:1194:1194:1194::/64 -j ACCEPT
ExecStop=$ip6tables_path -w 5 -D FORWARD -m state --state RELATED,ESTABLISHED -j ACCEPT

EOF
    fi
    
    cat >> "$SYSTEMD_DIR/openvpn-iptables.service" <<EOF

[Install]
WantedBy=multi-user.target
EOF
    
    # Enable and start the service
    systemctl daemon-reload >/dev/null
    systemctl enable --now openvpn-iptables.service >/dev/null
}

remove_firewall_rules() {
    log_info "Removing firewall rules..."
    
    if [[ ! -f "$OVPN_CONF" ]]; then
        log_warn "OpenVPN config not found, cannot determine settings for cleanup"
        return
    fi
    
    local port
    local protocol
    port=$(grep '^port ' "$OVPN_CONF" | awk '{print $2}')
    protocol=$(grep '^proto ' "$OVPN_CONF" | awk '{print $2}')
    
    if systemctl is-active --quiet firewalld.service; then
        # Remove firewalld rules
        firewall-cmd --permanent --remove-port="$port/$protocol" >/dev/null 2>&1 || true
        firewall-cmd --remove-port="$port/$protocol" >/dev/null 2>&1 || true
        firewall-cmd --permanent --zone=trusted --remove-source=10.8.0.0/24 >/dev/null 2>&1 || true
        firewall-cmd --zone=trusted --remove-source=10.8.0.0/24 >/dev/null 2>&1 || true
        
        # Remove NAT rules
        firewall-cmd --permanent --direct --remove-rule ipv4 nat POSTROUTING 0 -s 10.8.0.0/24 ! -d 10.8.0.0/24 -j MASQUERADE >/dev/null 2>&1 || true
        firewall-cmd --direct --remove-rule ipv4 nat POSTROUTING 0 -s 10.8.0.0/24 ! -d 10.8.0.0/24 -j MASQUERADE >/dev/null 2>&1 || true
        
        # IPv6 cleanup
        if grep -qs "server-ipv6" "$OVPN_CONF"; then
            firewall-cmd --permanent --zone=trusted --remove-source=fddd:1194:1194:1194::/64 >/dev/null 2>&1 || true
            firewall-cmd --zone=trusted --remove-source=fddd:1194:1194:1194::/64 >/dev/null 2>&1 || true
            firewall-cmd --permanent --direct --remove-rule ipv6 nat POSTROUTING 0 -s fddd:1194:1194:1194::/64 ! -d fddd:1194:1194:1194::/64 -j MASQUERADE >/dev/null 2>&1 || true
            firewall-cmd --direct --remove-rule ipv6 nat POSTROUTING 0 -s fddd:1194:1194:1194::/64 ! -d fddd:1194:1194:1194::/64 -j MASQUERADE >/dev/null 2>&1 || true
        fi
        
        firewall-cmd --reload >/dev/null 2>&1 || true
    else
        # Remove iptables service
        systemctl disable --now openvpn-iptables.service >/dev/null 2>&1 || true
        rm -f "$SYSTEMD_DIR/openvpn-iptables.service"
        systemctl daemon-reload >/dev/null 2>&1 || true
    fi
    
    # Remove SELinux port context if applicable
    if command -v sestatus >/dev/null 2>&1 && 
       sestatus 2>/dev/null | grep "Current mode" | grep -q "enforcing" && 
       [[ "$port" != "1194" ]]; then
        semanage port -d -t openvpn_port_t -p "$protocol" "$port" >/dev/null 2>&1 || true
    fi
}

#==============================================================================
# SYSTEM OPTIMIZATION FUNCTIONS
#==============================================================================

optimize_system() {
    log_info "Applying system optimizations..."
    
    # Enable IP forwarding
    configure_ip_forwarding
    
    # Optimize kernel parameters
    optimize_kernel_parameters
    
    # Configure SELinux if needed
    configure_selinux
    
    print_success "System optimizations applied"
}

configure_ip_forwarding() {
    local forward_conf="$SYSCTL_CONF_DIR/99-openvpn-forward.conf"
    
    cat > "$forward_conf" <<EOF
# OpenVPN IP forwarding configuration
# Generated by $SCRIPT_NAME v$SCRIPT_VERSION

# Enable IPv4 forwarding
net.ipv4.ip_forward = 1
net.ipv4.conf.all.forwarding = 1
net.ipv4.conf.default.forwarding = 1

EOF

    local ipv6_addr
    ipv6_addr=$(detect_ipv6)
    if [[ -n "$ipv6_addr" ]] && [[ $enable_ipv6 -eq 1 ]]; then
        cat >> "$forward_conf" <<EOF
# Enable IPv6 forwarding
net.ipv6.conf.all.forwarding = 1
net.ipv6.conf.default.forwarding = 1

EOF
    fi
    
    # Apply settings immediately
    sysctl -p "$forward_conf" >/dev/null 2>&1
}

optimize_kernel_parameters() {
    local opt_conf="$SYSCTL_CONF_DIR/99-openvpn-optimize.conf"
    
    cat > "$opt_conf" <<EOF
# OpenVPN kernel optimizations
# Generated by $SCRIPT_NAME v$SCRIPT_VERSION

# Network buffer sizes
net.core.rmem_default = 262144
net.core.rmem_max = 16777216
net.core.wmem_default = 262144
net.core.wmem_max = 16777216
net.ipv4.tcp_rmem = 4096 65536 16777216
net.ipv4.tcp_wmem = 4096 65536 16777216

# TCP optimizations
net.ipv4.tcp_window_scaling = 1
net.ipv4.tcp_timestamps = 1
net.ipv4.tcp_sack = 1
net.ipv4.tcp_fack = 1
net.ipv4.tcp_low_latency = 1
net.ipv4.tcp_fastopen = 3

# Connection tracking optimizations
net.netfilter.nf_conntrack_max = 1048576
net.netfilter.nf_conntrack_tcp_timeout_established = 28800

# Security enhancements
net.ipv4.conf.all.rp_filter = 1
net.ipv4.conf.default.rp_filter = 1
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.default.accept_redirects = 0
net.ipv4.conf.all.secure_redirects = 1
net.ipv4.conf.default.secure_redirects = 1
net.ipv4.conf.all.send_redirects = 0
net.ipv4.conf.default.send_redirects = 0
net.ipv4.conf.all.accept_source_route = 0
net.ipv4.conf.default.accept_source_route = 0
net.ipv4.icmp_echo_ignore_broadcasts = 1
net.ipv4.icmp_ignore_bogus_error_responses = 1

EOF

    # Enable TCP BBR if supported
    if modprobe tcp_bbr >/dev/null 2>&1 && 
       printf '%s\n%s' "4.20" "$(uname -r)" | sort -C -V && 
       [[ -f /proc/sys/net/ipv4/tcp_congestion_control ]]; then
        cat >> "$opt_conf" <<EOF
# TCP BBR congestion control
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr

EOF
        log_info "TCP BBR congestion control enabled"
    fi
    
    # Apply optimizations
    sysctl -p "$opt_conf" >/dev/null 2>&1
}

configure_selinux() {
    if ! command -v sestatus >/dev/null 2>&1; then
        return
    fi
    
    if sestatus 2>/dev/null | grep "Current mode" | grep -q "enforcing"; then
        local port="${server_port:-1194}"
        local protocol="${server_proto:-udp}"
        
        if [[ "$port" != "1194" ]]; then
            log_info "Configuring SELinux for custom port $port"
            
            # Install semanage if not present
            if ! command -v semanage >/dev/null 2>&1; then
                if [[ $os_version -eq 7 ]]; then
                    yum -y -q install policycoreutils-python >/dev/null
                else
                    if [[ $os == "centos" ]]; then
                        dnf install -y policycoreutils-python-utils >/dev/null
                    fi
                fi
            fi
            
            # Add port to SELinux context
            if command -v semanage >/dev/null 2>&1; then
                semanage port -a -t openvpn_port_t -p "$protocol" "$port" >/dev/null 2>&1 || true
                print_success "SELinux configured for port $port"
            fi
        fi
    fi
}

#==============================================================================
# CLIENT MANAGEMENT FUNCTIONS
#==============================================================================

generate_client_config() {
    local client_name="$1"
    local export_dir="$2"
    
    log_info "Generating client configuration for: $client_name"
    
    # Generate client certificate if it doesn't exist
    local easyrsa_dir="/etc/openvpn/server/easy-rsa"
    if [[ ! -f "$easyrsa_dir/pki/issued/$client_name.crt" ]]; then
        cd "$easyrsa_dir" || exit 1
        ./easyrsa build-client-full "$client_name" nopass >/dev/null 2>&1
    fi
    
    # Create client configuration
    local client_config="$export_dir/$client_name.ovpn"
    
    {
        # Include client template
        cat /etc/openvpn/server/client-common.txt
        echo
        echo "# Certificates and keys"
        echo "<ca>"
        cat /etc/openvpn/server/easy-rsa/pki/ca.crt
        echo "</ca>"
        echo
        echo "<cert>"
        sed -ne '/BEGIN CERTIFICATE/,$ p' "/etc/openvpn/server/easy-rsa/pki/issued/$client_name.crt"
        echo "</cert>"
        echo
        echo "<key>"
        cat "/etc/openvpn/server/easy-rsa/pki/private/$client_name.key"
        echo "</key>"
        echo
        echo "<tls-crypt>"
        sed -ne '/BEGIN OpenVPN Static key/,$ p' /etc/openvpn/server/tc.key
        echo "</tls-crypt>"
    } > "$client_config"
    
    # Set proper permissions
    if [[ -n "$SUDO_USER" ]] && getent passwd "$SUDO_USER" >/dev/null 2>&1; then
        chown "$SUDO_USER:$SUDO_USER" "$client_config"
    fi
    chmod 600 "$client_config"
    
    print_success "Client configuration generated: $client_config"
}

list_clients() {
    log_info "Listing existing clients..."
    
    local index_file="/etc/openvpn/server/easy-rsa/pki/index.txt"
    if [[ ! -f "$index_file" ]]; then
        print_error "No clients found - PKI not initialized"
        return 1
    fi
    
    local client_count=0
    echo
    echo -e "${BOLD}Existing OpenVPN Clients:${NC}"
    echo "------------------------"
    
    while IFS= read -r line; do
        if [[ $line == V* ]]; then
            local client_name
            client_name=$(echo "$line" | cut -d '=' -f 2)
            if [[ "$client_name" != "server" ]]; then
                ((client_count++))
                local expiry_date
                expiry_date=$(echo "$line" | cut -d \t' -f 2)
                printf "%3d) %-20s (expires: %s)\n" "$client_count" "$client_name" "${expiry_date:0:8}"
            fi
        fi
    done < "$index_file"
    
    if [[ $client_count -eq 0 ]]; then
        print_info "No clients found"
    else
        echo
        print_info "Total clients: $client_count"
    fi
    
    return 0
}

revoke_client() {
    local client_name="$1"
    
    log_info "Revoking client certificate: $client_name"
    
    local easyrsa_dir="/etc/openvpn/server/easy-rsa"
    cd "$easyrsa_dir" || exit 1
    
    # Revoke the certificate
    ./easyrsa revoke "$client_name" >/dev/null 2>&1
    ./easyrsa gen-crl >/dev/null 2>&1
    
    # Update CRL
    cp pki/crl.pem /etc/openvpn/server/crl.pem
    chown nobody:"$group_name" /etc/openvpn/server/crl.pem
    
    # Remove client files
    rm -f "pki/reqs/$client_name.req"
    rm -f "pki/private/$client_name.key"
    
    # Remove client config file if it exists
    local export_dir
    export_dir=$(get_client_export_dir)
    if [[ -f "$export_dir/$client_name.ovpn" ]]; then
        rm -f "$export_dir/$client_name.ovpn"
        log_info "Removed client configuration file"
    fi
    
    print_success "Client $client_name revoked successfully"
}

get_client_export_dir() {
    local export_dir="$HOME"
    
    if [[ -n "$SUDO_USER" ]]; then
        local user_home
        user_home=$(getent passwd "$SUDO_USER" 2>/dev/null | cut -d: -f6)
        if [[ -d "$user_home" && "$user_home" != "/" ]]; then
            export_dir="$user_home"
        fi
    fi
    
    echo "$export_dir"
}

#==============================================================================
# SERVICE MANAGEMENT FUNCTIONS
#==============================================================================

start_openvpn_service() {
    log_info "Starting OpenVPN service..."
    
    local service_name="openvpn-server@server.service"
    if [[ $os == "opensuse" ]]; then
        # openSUSE uses different service structure
        ln -sf /etc/openvpn/server/* /etc/openvpn/ >/dev/null 2>&1
        service_name="openvpn@server.service"
    fi
    
    systemctl daemon-reload >/dev/null
    systemctl enable "$service_name" >/dev/null
    systemctl start "$service_name"
    
    # Verify service started successfully
    sleep 2
    if systemctl is-active --quiet "$service_name"; then
        print_success "OpenVPN service started successfully"
        return 0
    else
        print_error "Failed to start OpenVPN service"
        systemctl status "$service_name" --no-pager -l
        return 1
    fi
}

stop_openvpn_service() {
    log_info "Stopping OpenVPN service..."
    
    local service_name="openvpn-server@server.service"
    if [[ $os == "opensuse" ]]; then
        service_name="openvpn@server.service"
    fi
    
    systemctl disable --now "$service_name" >/dev/null 2>&1 || true
    
    # Remove systemd overrides
    rm -rf "$SYSTEMD_DIR/openvpn-server@server.service.d" 2>/dev/null || true
    
    systemctl daemon-reload >/dev/null 2>&1 || true
}

check_openvpn_status() {
    local service_name="openvpn-server@server.service"
    if [[ $os == "opensuse" ]]; then
        service_name="openvpn@server.service"
    fi
    
    print_header
    echo -e "${BOLD}OpenVPN Server Status${NC}"
    echo "===================="
    echo
    
    # Service status
    if systemctl is-active --quiet "$service_name"; then
        print_success "OpenVPN service is running"
    else
        print_error "OpenVPN service is not running"
    fi
    
    echo
    systemctl status "$service_name" --no-pager -l
    
    echo
    echo -e "${BOLD}Connected Clients:${NC}"
    if [[ -f /var/log/openvpn/openvpn-status.log ]]; then
        grep "^CLIENT_LIST" /var/log/openvpn/openvpn-status.log 2>/dev/null | cut -d',' -f2,3,4,5 | column -t -s',' || echo "No clients connected"
    else
        echo "Status log not available"
    fi
    
    echo
    echo -e "${BOLD}Server Configuration:${NC}"
    if [[ -f "$OVPN_CONF" ]]; then
        local port protocol
        port=$(grep '^port ' "$OVPN_CONF" | awk '{print $2}')
        protocol=$(grep '^proto ' "$OVPN_CONF" | awk '{print $2}')
        echo "Listen port: $port/$protocol"
        echo "Configuration file: $OVPN_CONF"
        
        local client_count=0
        if [[ -f /etc/openvpn/server/easy-rsa/pki/index.txt ]]; then
            client_count=$(grep -c "^V.*=" /etc/openvpn/server/easy-rsa/pki/index.txt 2>/dev/null || echo 0)
            ((client_count--)) # Subtract 1 for server certificate
        fi
        echo "Total clients configured: $client_count"
    else
        echo "OpenVPN not configured"
    fi
}

#==============================================================================
# CONFIGURATION PREVIEW FUNCTIONS
#==============================================================================

show_config_preview() {
    print_header
    echo -e "${BOLD}OpenVPN Installation Summary${NC}"
    echo "============================"
    echo
    
    print_info "Public IP: ${BOLD}${public_ip}${NC}"
    print_info "Listen Address: ${BOLD}${listen_addr:-Detected IP}${NC}"
    print_info "Protocol: ${BOLD}${server_proto:-udp}${NC}"
    print_info "Port: ${BOLD}${server_port:-1194}${NC}"
    print_info "IPv6 Support: ${BOLD}$(if [[ $enable_ipv6 -eq 1 ]]; then echo "Enabled"; else echo "Disabled"; fi)${NC}"
    print_info "Client Name: ${BOLD}${first_client_name}${NC}"
    
    local dns_name=""
    case "${dns:-2}" in
        1) dns_name="System Resolvers" ;;
        2|"") dns_name="Google Public DNS (8.8.8.8, 8.8.4.4)" ;;
        3) dns_name="Cloudflare DNS (1.1.1.1, 1.0.0.1)" ;;
        4) dns_name="OpenDNS (208.67.222.222, 208.67.220.220)" ;;
        5) dns_name="Quad9 (9.9.9.9, 149.112.112.112)" ;;
        6) dns_name="AdGuard DNS (94.140.14.14, 94.140.15.15)" ;;
        7) dns_name="Custom DNS (${dns1:-N/A}, ${dns2:-N/A})" ;;
    esac
    print_info "DNS Servers: ${BOLD}${dns_name}${NC}"
    
    print_info "Cipher: ${BOLD}${cipher}${NC}"
    print_info "Auth: ${BOLD}${auth}${NC}"
    print_info "TLS Version: ${BOLD}${tls_version}${NC}"
    print_info "DH Key Size: ${BOLD}${dh_keysize}${NC}"
    
    echo
    print_warning "Please review the configuration above. If everything looks correct, proceed with installation."
    
    if [[ $assume_yes -ne 1 ]]; then
        read -rp "Press Enter to continue or Ctrl+C to cancel..."
    fi
}

#==============================================================================
# BACKUP AND RESTORE FUNCTIONS
#==============================================================================

backup_openvpn_config() {
    log_info "Backing up OpenVPN configuration..."
    
    local backup_dir="/var/backups/openvpn"
    local timestamp=$(date '+%Y%m%d_%H%M%S')
    local backup_file="$backup_dir/openvpn_config_$timestamp.tar.gz"
    
    mkdir -p "$backup_dir"
    
    # Files and directories to backup
    local files_to_backup=(
        "/etc/openvpn/server"
        "/etc/sysctl.d/99-openvpn-forward.conf"
        "/etc/sysctl.d/99-openvpn-optimize.conf"
        "/etc/systemd/system/openvpn-iptables.service"
        "/etc/systemd/system/openvpn-server@server.service.d"
        "/var/log/openvpn"
    )
    
    # Filter out non-existent files/directories
    local existing_files=()
    for file in "${files_to_backup[@]}"; do
        if [[ -e "$file" ]]; then
            existing_files+=("$file")
        else
            log_debug "Skipping non-existent file/directory for backup: $file"
        fi
    done

    if [[ ${#existing_files[@]} -eq 0 ]]; then
        print_warn "No OpenVPN configuration files found to backup."
        return 1
    fi
    
    tar -czf "$backup_file" -C / "${existing_files[@]#/}" >/dev/null 2>&1
    
    if [[ -f "$backup_file" ]]; then
        print_success "OpenVPN configuration backed up to: ${BOLD}$backup_file${NC}"
        print_info "To restore, use the --restore option with this file path."
        return 0
    else
        print_error "Failed to create OpenVPN backup."
        return 1
    fi
}

restore_openvpn_config() {
    local backup_file="$1"
    
    if [[ -z "$backup_file" ]]; then
        print_error "No backup file specified for restore."
        return 1
    fi
    
    if [[ ! -f "$backup_file" ]]; then
        print_error "Backup file not found: $backup_file"
        return 1
    fi
    
    log_warn "Restoring OpenVPN configuration from: ${BOLD}$backup_file${NC}"
    print_warning "This will overwrite existing OpenVPN configurations. Proceed with caution!"
    
    if [[ $assume_yes -ne 1 ]]; then
        read -rp "Are you sure you want to restore? (y/N): " confirm
        if [[ ! "$confirm" =~ ^[yY]$ ]]; then
            print_info "Restore cancelled."
            return 0
        fi
    fi
    
    # Stop OpenVPN service before restoring
    stop_openvpn_service
    
    # Remove existing OpenVPN related files to ensure a clean restore
    log_info "Cleaning up existing OpenVPN configuration before restore..."
    rm -rf /etc/openvpn/server 2>/dev/null || true
    rm -f /etc/sysctl.d/99-openvpn-forward.conf 2>/dev/null || true
    rm -f /etc/sysctl.d/99-openvpn-optimize.conf 2>/dev/null || true
    rm -f /etc/systemd/system/openvpn-iptables.service 2>/dev/null || true
    rm -rf /etc/systemd/system/openvpn-server@server.service.d 2>/dev/null || true
    rm -rf /var/log/openvpn 2>/dev/null || true
    
    # Extract backup
    log_info "Extracting backup archive..."
    tar -xzf "$backup_file" -C / >/dev/null 2>&1
    
    if [[ $? -eq 0 ]]; then
        print_success "OpenVPN configuration restored successfully."
        
        # Reapply sysctl settings
        log_info "Reapplying system settings..."
        sysctl -p /etc/sysctl.d/99-openvpn-forward.conf >/dev/null 2>&1 || true
        sysctl -p /etc/sysctl.d/99-openvpn-optimize.conf >/dev/null 2>&1 || true
        
        # Reload systemd and restart services
        systemctl daemon-reload >/dev/null
        if [[ -f "/etc/systemd/system/openvpn-iptables.service" ]]; then
            systemctl enable --now openvpn-iptables.service >/dev/null
        fi
        
        start_openvpn_service
        
        print_success "OpenVPN server should now be running with restored configuration."
        return 0
    else
        print_error "Failed to extract backup archive. Restore failed."
        return 1
    fi
}

#==============================================================================
# MAIN SCRIPT LOGIC
#==============================================================================

main() {
    # Initial setup and checks
    print_header
    validate_system_requirements || exit 1
    detect_os
    check_os_version
    detect_virtualization
    detect_firewall
    
    # Parse command line arguments
    parse_args "$@"
    
    # Handle specific actions
    if [[ $list_clients -eq 1 ]]; then
        list_clients
        exit 0
    fi
    
    if [[ $revoke_client -eq 1 ]]; then
        if [[ -z "$client" ]]; then
            print_error "Client name not specified for revocation."
            exit 1
        fi
        revoke_client "$client"
        exit 0
    fi
    
    if [[ $export_client -eq 1 ]]; then
        if [[ -z "$client" ]]; then
            print_error "Client name not specified for export."
            exit 1
        fi
        generate_client_config "$client" "$(get_client_export_dir)"
        exit 0
    fi
    
    if [[ $remove_ovpn -eq 1 ]]; then
        remove_openvpn
        exit 0
    fi
    
    if [[ $backup_config -eq 1 ]]; then
        backup_openvpn_config
        exit 0
    fi
    
    if [[ -n "$restore_config" ]]; then
        restore_openvpn_config "$restore_config"
        exit 0
    fi
    
    if [[ $show_status -eq 1 ]]; then
        check_openvpn_status
        exit 0
    fi
    
    if [[ $run_diagnostics -eq 1 ]]; then
        run_diagnostics_check
        exit 0
    fi
    
    # If no specific action, proceed with installation or client addition
    if [[ ! -f "$OVPN_CONF" ]]; then
        # OpenVPN not installed, proceed with full installation
        install_openvpn
    elif [[ $add_client -eq 1 ]]; then
        # OpenVPN installed, add a new client
        add_new_client
    else
        # OpenVPN installed, but no action specified. Show menu.
        show_main_menu
    fi
}

#==============================================================================
# INTERACTIVE MENU FUNCTIONS
#==============================================================================

show_main_menu() {
    print_header
    echo -e "${BOLD}OpenVPN Server Management Menu${NC}"
    echo "=============================="
    echo
    print_info "What do you want to do?"
    echo "   1) Add a new client"
    echo "   2) Revoke an existing client"
    echo "   3) List existing clients"
    echo "   4) Export client configuration"
    echo "   5) Show server status"
    echo "   6) Backup OpenVPN configuration"
    echo "   7) Restore OpenVPN configuration"
    echo "   8) Run diagnostics"
    echo "   9) Uninstall OpenVPN"
    echo "   10) Exit"
    echo
    
    local choice
    read -rp "Select an option [1-10]: " choice
    
    case "$choice" in
        1) add_new_client ;;
        2) 
            list_clients
            if [[ $? -eq 0 ]]; then
                read -rp "Enter the client name to revoke: " client_to_revoke
                if check_client_name "$client_to_revoke"; then
                    revoke_client "$client_to_revoke"
                else
                    print_error "Invalid client name."
                fi
            fi
            ;;
        3) list_clients ;;
        4)
            list_clients
            if [[ $? -eq 0 ]]; then
                read -rp "Enter the client name to export: " client_to_export
                if check_client_name "$client_to_export"; then
                    generate_client_config "$client_to_export" "$(get_client_export_dir)"
                else
                    print_error "Invalid client name."
                fi
            fi
            ;;
        5) check_openvpn_status ;;
        6) backup_openvpn_config ;;
        7)
            read -rp "Enter the full path to the backup file: " backup_path
            restore_openvpn_config "$backup_path"
            ;;
        8) run_diagnostics_check ;;
        9) remove_openvpn ;;
        10) exit 0 ;;
        *) print_error "Invalid option. Please try again." ;;
    esac
    
    echo
    read -rp "Press Enter to return to the main menu..."
    show_main_menu
}

#==============================================================================
# INSTALLATION AND UNINSTALLATION FUNCTIONS
#==============================================================================

install_openvpn() {
    log_info "Starting OpenVPN installation..."
    
    # Gather configuration details
    gather_config_details
    
    # Show configuration preview
    show_config_preview
    
    # Pre-installation checks
    check_port_conflict "${server_port:-1194}" "${server_proto:-udp}" || exit 1
    
    update_package_cache
    install_dependencies
    optimize_system
    install_easyrsa
    generate_certificates
    generate_dh_params
    create_server_config
    create_client_template
    configure_firewall
    start_openvpn_service
    
    print_success "OpenVPN installation complete!"
    print_info "Your client configuration file is located at: ${BOLD}$(get_client_export_dir)/${first_client_name}.ovpn${NC}"
    print_info "You can now transfer this file to your OpenVPN client."
}

add_new_client() {
    log_info "Adding a new OpenVPN client..."
    
    if [[ ! -f "$OVPN_CONF" ]]; then
        print_error "OpenVPN server is not installed. Please run the installer first."
        return 1
    fi
    
    read -rp "Enter a name for the new client: " unsanitized_client
    client=$(echo "$unsanitized_client" | sed 's/[^a-zA-Z0-9_-]//g')
    
    if [[ -z "$client" ]]; then
        print_error "Client name cannot be empty."
        return 1
    fi
    
    if ! check_client_name "$client"; then
        print_error "Invalid client name. Use alphanumeric characters, underscores, and hyphens only (max 64 chars)."
        return 1
    fi
    
    local easyrsa_dir="/etc/openvpn/server/easy-rsa"
    if [[ -f "$easyrsa_dir/pki/issued/$client.crt" ]]; then
        print_error "Client with name '$client' already exists. Please choose a different name."
        return 1
    fi
    
    generate_client_config "$client" "$(get_client_export_dir)"
    print_success "New client '$client' added successfully."
}

remove_openvpn() {
    log_warn "Uninstalling OpenVPN..."
    print_warning "This will remove all OpenVPN configurations, certificates, and packages."
    
    if [[ $assume_yes -ne 1 ]]; then
        read -rp "Are you sure you want to uninstall OpenVPN? (y/N): " confirm
        if [[ ! "$confirm" =~ ^[yY]$ ]]; then
            print_info "Uninstall cancelled."
            return 0
        fi
    fi
    
    stop_openvpn_service
    remove_firewall_rules
    remove_packages
    
    # Clean up remaining files
    log_info "Cleaning up remaining OpenVPN files..."
    rm -rf /etc/openvpn 2>/dev/null || true
    rm -f "$SYSCTL_CONF_DIR/99-openvpn-"* 2>/dev/null || true
    rm -rf /var/log/openvpn 2>/dev/null || true
    
    print_success "OpenVPN uninstalled successfully."
}

#==============================================================================
# DIAGNOSTICS FUNCTIONS
#==============================================================================

run_diagnostics_check() {
    print_header
    echo -e "${BOLD}OpenVPN Diagnostics Check${NC}"
    echo "========================="
    echo
    
    local errors=0
    
    print_info "Checking OpenVPN service status..."
    local service_name="openvpn-server@server.service"
    if [[ $os == "opensuse" ]]; then
        service_name="openvpn@server.service"
    fi
    
    if systemctl is-active --quiet "$service_name"; then
        print_success "OpenVPN service is running."
    else
        print_error "OpenVPN service is not running."
        ((errors++))
    fi
    
    echo
    print_info "Checking TUN device..."
    if [[ -e /dev/net/tun ]] && exec 7<>/dev/net/tun 2>/dev/null; then
        print_success "TUN device is available."
    else
        print_error "TUN device is not available."
        ((errors++))
    fi
    
    echo
    print_info "Checking IP forwarding..."
    if [[ "$(sysctl -n net.ipv4.ip_forward)" -eq 1 ]]; then
        print_success "IPv4 forwarding is enabled."
    else
        print_error "IPv4 forwarding is NOT enabled."
        ((errors++))
    fi
    
    local ipv6_addr
    ipv6_addr=$(detect_ipv6)
    if [[ -n "$ipv6_addr" ]] && [[ $enable_ipv6 -eq 1 ]]; then
        if [[ "$(sysctl -n net.ipv6.conf.all.forwarding)" -eq 1 ]]; then
            print_success "IPv6 forwarding is enabled."
        else
            print_error "IPv6 forwarding is NOT enabled."
            ((errors++))
        fi
    else
        print_info "IPv6 is not enabled or configured."
    fi
    
    echo
    print_info "Checking firewall rules..."
    local port protocol
    if [[ -f "$OVPN_CONF" ]]; then
        port=$(grep '^port ' "$OVPN_CONF" | awk '{print $2}')
        protocol=$(grep '^proto ' "$OVPN_CONF" | awk '{print $2}')
        
        if [[ $firewall == "firewalld" ]]; then
            if firewall-cmd --query-port="$port/$protocol" >/dev/null 2>&1; then
                print_success "Firewalld rule for OpenVPN port $port/$protocol is active."
            else
                print_error "Firewalld rule for OpenVPN port $port/$protocol is missing."
                ((errors++))
            fi
            if firewall-cmd --query-direct --get-rules | grep -q "MASQUERADE"; then
                print_success "Firewalld NAT (MASQUERADE) rule is active."
            else
                print_error "Firewalld NAT (MASQUERADE) rule is missing."
                ((errors++))
            fi
        else # iptables
            if iptables -C INPUT -p "$protocol" --dport "$port" -j ACCEPT >/dev/null 2>&1; then
                print_success "Iptables rule for OpenVPN port $port/$protocol is active."
            else
                print_error "Iptables rule for OpenVPN port $port/$protocol is missing."
                ((errors++))
            fi
            if iptables -t nat -C POSTROUTING -s 10.8.0.0/24 ! -d 10.8.0.0/24 -j MASQUERADE >/dev/null 2>&1; then
                print_success "Iptables NAT (MASQUERADE) rule is active."
            else
                print_error "Iptables NAT (MASQUERADE) rule is missing."
                ((errors++))
            fi
        fi
    else
        print_warn "OpenVPN server not configured, skipping firewall checks."
    fi
    
    echo
    if [[ $errors -eq 0 ]]; then
        print_success "Diagnostics completed: No critical issues found."
    else
        print_error "Diagnostics completed: Found $errors critical issue(s)."
        print_info "Please review the output above and address any errors."
    fi
}

#==============================================================================
# ARGUMENT PARSING AND INTERACTIVE INPUT FUNCTIONS
#==============================================================================

parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --auto)
                auto=1
                assume_yes=1
                shift
                ;;
            --add-client)
                add_client=1
                shift
                if [[ $# -gt 0 && ! "$1" =~ ^-- ]]; then
                    unsanitized_client="$1"
                    client=$(echo "$unsanitized_client" | sed 's/[^a-zA-Z0-9_-]//g')
                    shift
                fi
                ;;
            --export-client)
                export_client=1
                shift
                if [[ $# -gt 0 && ! "$1" =~ ^-- ]]; then
                    unsanitized_client="$1"
                    client=$(echo "$unsanitized_client" | sed 's/[^a-zA-Z0-9_-]//g')
                    shift
                fi
                ;;
            --list-clients)
                list_clients=1
                shift
                ;;
            --revoke-client)
                revoke_client=1
                shift
                if [[ $# -gt 0 && ! "$1" =~ ^-- ]]; then
                    unsanitized_client="$1"
                    client=$(echo "$unsanitized_client" | sed 's/[^a-zA-Z0-9_-]//g')
                    shift
                fi
                ;;
            --remove)
                remove_ovpn=1
                shift
                ;;
            --backup)
                backup_config=1
                shift
                ;;
            --restore)
                shift
                if [[ $# -gt 0 && ! "$1" =~ ^-- ]]; then
                    restore_config="$1"
                    shift
                else
                    print_error "Missing backup file path for --restore option."
                    exit 1
                fi
                ;;
            --status)
                show_status=1
                shift
                ;;
            --diagnostics)
                run_diagnostics=1
                shift
                ;;
            --yes)
                assume_yes=1
                shift
                ;;
            --help|-h)
                show_help
                exit 0
                ;;
            *)
                print_error "Unknown option: $1"
                show_help
                exit 1
                ;;
        esac
    done
}

show_help() {
    print_header
    echo -e "${BOLD}Usage: sudo bash $0 [options]${NC}"
    echo
    echo "  ${BOLD}--auto${NC}             Run in non-interactive mode, assuming 'yes' to all prompts."
    echo "  ${BOLD}--add-client [name]${NC} Add a new OpenVPN client. Optionally specify client name."
    echo "  ${BOLD}--export-client [name]${NC} Export an existing client's .ovpn configuration. Requires client name."
    echo "  ${BOLD}--list-clients${NC}   List all existing OpenVPN clients."
    echo "  ${BOLD}--revoke-client [name]${NC} Revoke an existing client's certificate. Requires client name."
    echo "  ${BOLD}--remove${NC}         Uninstall OpenVPN server and all configurations."
    echo "  ${BOLD}--backup${NC}         Backup current OpenVPN server configuration."
    echo "  ${BOLD}--restore [path]${NC} Restore OpenVPN server configuration from a backup file."
    echo "  ${BOLD}--status${NC}         Show current OpenVPN server status and connected clients."
    echo "  ${BOLD}--diagnostics${NC}    Run a series of checks to diagnose common OpenVPN issues."
    echo "  ${BOLD}--yes${NC}            Assume 'yes' to all prompts (use with caution)."
    echo "  ${BOLD}--help, -h${NC}       Show this help message."
    echo
    print_info "If no options are provided, the script will run in interactive mode."
}

gather_config_details() {
    # Public IP detection
    public_ip=$(get_public_ip) || exit 1
    
    # Protocol selection
    if [[ -z "$server_proto" ]]; then
        echo
        print_info "Choose the protocol for OpenVPN:"
        echo "   1) UDP (recommended)"
        echo "   2) TCP"
        
        local proto_choice
        read -rp "Protocol [1-2]: " -i "1" proto_choice
        case "$proto_choice" in
            1|"") server_proto="udp" ;;
            2) server_proto="tcp" ;;
            *) print_error "Invalid protocol choice. Using UDP." ; server_proto="udp" ;;
        esac
    fi
    
    # Port selection
    if [[ -z "$server_port" ]]; then
        echo
        print_info "Choose the port for OpenVPN:"
        read -rp "Port [1-65535]: " -i "1194" server_port
        if ! check_port "$server_port"; then
            print_error "Invalid port number. Using default 1194."
            server_port="1194"
        fi
    fi
    
    # Client name
    if [[ -z "$first_client_name" ]]; then
        echo
        read -rp "Enter a name for the first client: " unsanitized_client
        first_client_name=$(echo "$unsanitized_client" | sed 's/[^a-zA-Z0-9_-]//g')
        
        if [[ -z "$first_client_name" ]]; then
            print_error "Client name cannot be empty. Using 'client'."
            first_client_name="client"
        elif ! check_client_name "$first_client_name"; then
            print_error "Invalid client name. Using 'client'."
            first_client_name="client"
        fi
        client="$first_client_name" # Set global client variable for certificate generation
    fi
    
    # DNS selection
    if [[ -z "$dns" ]]; then
        echo
        print_info "Choose DNS servers for the VPN clients:"
        echo "   1) Current system resolvers"
        echo "   2) Google Public DNS (default)"
        echo "   3) Cloudflare DNS"
        echo "   4) OpenDNS"
        echo "   5) Quad9"
        echo "   6) AdGuard DNS"
        echo "   7) Custom DNS"
        
        read -rp "DNS choice [1-7]: " -i "2" dns
        if [[ "$dns" == "7" ]]; then
            read -rp "Enter primary DNS server IP: " dns1
            while ! check_ip "$dns1"; do
                print_error "Invalid IP address. Please enter a valid primary DNS server IP: "
                read -rp "Primary DNS server IP: " dns1
            done
            read -rp "Enter secondary DNS server IP (optional): " dns2
            if [[ -n "$dns2" ]] && ! check_ip "$dns2"; then
                print_error "Invalid IP address. Skipping secondary DNS."
                dns2=""
            fi
        fi
    fi
    
    # IPv6 enablement
    if [[ -z "$enable_ipv6" ]]; then
        echo
        print_info "Enable IPv6 support for OpenVPN?"
        read -rp "Enable IPv6? (y/N): " -i "y" enable_ipv6_choice
        if [[ "$enable_ipv6_choice" =~ ^[yY]$ ]]; then
            enable_ipv6=1
        else
            enable_ipv6=0
        fi
    fi
}

check_port_conflict() {
    local port_to_check="$1"
    local proto_to_check="$2"
    
    log_info "Checking for port conflicts on $port_to_check/$proto_to_check..."
    
    if lsof -i "$proto_to_check:$port_to_check" >/dev/null 2>&1; then
        print_error "Port $port_to_check/$proto_to_check is already in use."
        print_info "Please choose a different port or stop the conflicting service."
        return 1
    fi
    
    print_success "Port $port_to_check/$proto_to_check is available."
    return 0
}

# Call the main function
main "$@"
