# Enhanced OpenVPN Installation Script

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)
[![GitHub last commit](https://img.shields.io/github/last-commit/ageborn-dev/enhanced-openvpn-install)](https://github.com/ageborn-dev/enhanced-openvpn-install/commits/main)

## Description

This script provides an enhanced and user-friendly way to set up and manage an OpenVPN server on various Linux distributions. Building upon the robust foundations of existing OpenVPN installers, this version focuses on improving security, performance, user experience, and maintainability. It automates the entire process, from dependency installation and certificate generation to firewall configuration and client management, with added features like configuration preview, port conflict detection, and comprehensive backup/restore capabilities.

## Features

*   **Automated Installation:** Installs OpenVPN server with minimal user interaction.
*   **Comprehensive Client Management:** Easily add, list, revoke, and export client `.ovpn` configuration files.
*   **Robust OS Detection:** Supports Ubuntu, Debian, CentOS/RHEL, Fedora, openSUSE, and Amazon Linux 2.
*   **Secure Defaults:** Utilizes strong ciphers (AES-256-GCM), authentication (SHA384), and TLS 1.3 by default.
*   **System Optimizations:** Configures IP forwarding, kernel parameters, and optionally TCP BBR for improved performance.
*   **Firewall Integration:** Automatically configures `firewalld` or `iptables` rules.
*   **IPv6 Support:** Includes options for dual-stack IPv4/IPv6 configuration.
*   **Structured Logging:** Provides clear, timestamped, and colored output for better readability and debugging.
*   **Error Handling & Rollback:** Enhanced error recovery with automatic rollback mechanisms for failed installations.
*   **Configuration Preview:** Displays a summary of chosen settings before installation to prevent misconfigurations.
*   **Port Conflict Detection:** Checks if the selected OpenVPN port is already in use, suggesting alternatives.
*   **Interactive Prompts with Defaults:** User-friendly prompts with intelligent default suggestions.
*   **Backup and Restore:** Easily backup your entire OpenVPN server configuration and restore it from a tarball.
*   **Diagnostics Tool:** Built-in checks to diagnose common OpenVPN server issues.

## Prerequisites

*   A fresh server instance running a supported Linux distribution (Ubuntu 20.04+, Debian 10+, CentOS/RHEL 8+, Fedora, openSUSE, Amazon Linux 2).
*   Root privileges (the script must be run with `sudo`).
*   Minimum 100MB disk space.
*   TUN device enabled (usually enabled by default on most VPS providers).

## Installation

To install OpenVPN, simply download and run the script as root:

```bash
wget https://raw.githubusercontent.com/ageborn-dev/enhanced-openvpn-install/main/enchanced-openvpn-install.sh -O openvpn-install.sh
chmod +x openvpn-install.sh
sudo ./openvpn-install.sh
```

The script will guide you through an interactive setup process.

## Usage

The script can be run in interactive mode or with command-line arguments for specific actions.

### Interactive Mode

Run the script without any arguments to enter the interactive menu:

```bash
sudo ./openvpn-install.sh
```

From the menu, you can:
*   Add new clients
*   Revoke existing clients
*   List all clients
*   Export client configurations
*   Show server status
*   Backup OpenVPN configuration
*   Restore OpenVPN configuration
*   Run diagnostics
*   Uninstall OpenVPN

### Command-Line Options

```bash
sudo bash ./openvpn-install.sh [options]
```

| Option                      | Description                                                              |
| :-------------------------- | :----------------------------------------------------------------------- |
| `--auto`                    | Run in non-interactive mode, assuming 'yes' to all prompts.              |
| `--add-client [name]`       | Add a new OpenVPN client. Optionally specify client name.                |
| `--export-client [name]`    | Export an existing client's `.ovpn` configuration. Requires client name. |
| `--list-clients`            | List all existing OpenVPN clients.                                       |
| `--revoke-client [name]`    | Revoke an existing client's certificate. Requires client name.           |
| `--remove`                  | Uninstall OpenVPN server and all configurations.                         |
| `--backup`                  | Backup current OpenVPN server configuration.                             |
| `--restore [path]`          | Restore OpenVPN server configuration from a backup file.                 |
| `--status`                  | Show current OpenVPN server status and connected clients.                |
| `--diagnostics`             | Run a series of checks to diagnose common OpenVPN issues.                |
| `--yes`                     | Assume 'yes' to all prompts (use with caution).                          |
| `--help`, `-h`              | Show this help message.                                                  |

**Examples:**

```bash
# Add a client named "myclient"
sudo ./openvpn-install.sh --add-client myclient

# Backup configuration
sudo ./openvpn-install.sh --backup

# Restore configuration from a specific file
sudo ./openvpn-install.sh --restore /var/backups/openvpn/openvpn_config_20250101_120000.tar.gz

# Show server status
sudo ./openvpn-install.sh --status
```

## Configuration Options

During installation, you will be prompted for the following:

*   **Public IP Address:** Automatically detected, but you can specify a different one if needed.
*   **Protocol:** UDP (recommended) or TCP.
*   **Port:** Default is 1194, but you can choose any available port.
*   **Client Name:** A name for the first OpenVPN client.
*   **DNS Servers:** Choose from popular public DNS providers or use your system's resolvers.
*   **IPv6 Support:** Option to enable or disable IPv6 for the VPN.

## Security & Performance

*   **Strong Ciphers:** Uses AES-256-GCM for data encryption.
*   **Robust Authentication:** Employs SHA384 for HMAC.
*   **TLS 1.3:** Enforces the latest TLS version for secure handshakes.
*   **Diffie-Hellman Parameters:** Uses a strong 4096-bit DH group (RFC 7919).
*   **Kernel Optimizations:** Includes TCP BBR congestion control (if supported) and various network buffer tuning.

## Troubleshooting

*   **OpenVPN service not starting:** Run `sudo ./openvpn-install.sh --diagnostics` to check for common issues. Review `/var/log/openvpn/openvpn.log` for detailed errors.
*   **Clients cannot connect:** Ensure firewall rules are correctly applied and the server's public IP is reachable. Check client logs for connection errors.
*   **Port already in use:** The script will detect this during installation. If it happens after manual changes, use `sudo lsof -i :PORT` to find the conflicting process.

## Contributing

Contributions are welcome! Please feel free to open issues or submit pull requests on the [GitHub repository](https://github.com/ageborn-dev/enhanced-openvpn-install).

## License

This project is licensed under the MIT License - see the [LICENSE.txt](LICENSE.txt) file for details.

## Acknowledgements

This script is based on the excellent work of hwdsl2 and Nyr contributors.
*   [hwdsl2/openvpn-install](https://github.com/hwdsl2/openvpn-install)
*   [Nyr/openvpn-install](https://github.com/Nyr/openvpn-install)
