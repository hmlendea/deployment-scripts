[![Donate](https://img.shields.io/badge/-%E2%99%A5%20Donate-%23ff69b4)](https://hmlendea.go.ro/funding)
[![License](https://img.shields.io/github/license/hmlendea/deployment-scripts)](https://github.com/hmlendea/deployment-scripts/blob/master/LICENSE)

# Deployment Scripts

Deployment-oriented shell scripts for Linux environments. The repository includes Raspberry Pi service deployment helpers that retrieve GitHub release artefacts and .NET release packaging scripts for multiple target runtime generations.

## 📑 Table of Contents

- [Capabilities](#-capabilities)
- [Use Cases](#-use-cases)
- [Usage](#-usage)
  - [Examples](#examples)
- [Command Reference](#️-command-reference)
- [Known Limitations](#️-known-limitations)
- [System Requirements](#️-system-requirements)
- [Installation](#-installation)
  - [Installation From Source](#installation-from-source)
- [Configuration](#️-configuration)
  - [Configuration Files](#configuration-files)
  - [Settings](#settings)
- [Compatibility](#-compatibility)
- [Project Structure](#️-project-structure)
  - [Directories](#directories)
- [Deployment](#-deployment)
- [Continuous Integration](#-continuous-integration)
- [Contributing](#-contributing)
- [Project Engagement](#-project-engagement)
- [License](#-license)

## ✨ Capabilities

- Package self-contained .NET release artefacts for Linux, macOS, and Windows from a local solution or project directory.
- Retrieve the latest GitHub release for a service, validate that the downloaded package is complete and usable, and only then replace the installed version as a single atomic swap.
- Generate and register `systemd` unit files for deployed services on Raspberry Pi or other Linux hosts.
- Apply post-deployment `appsettings*.json` substitutions for .NET and ASP.NET Core applications.
- Detect Rust binaries in downloaded artefacts, including executables nested under Cargo `target/<triple>/release/` paths, and launch them with forwarded arguments.
- Validate the syntax of every shell script through GitHub Actions.

## 🎯 Use Cases

- **.NET release packaging:** Produce versioned release archives or binaries for multiple runtimes from a local repository.
- **Service deployment:** Install or update a GitHub-hosted application release on a Raspberry Pi and expose it through `systemd`.

## 🚀 Usage

```bash
# Package a .NET release from the current solution or project directory
bash ./release/dotnet/10.0.sh 1.2.3

# Execute up to four .NET 10 runtime publishes concurrently
PUBLISH_CONCURRENCY=4 bash ./release/dotnet/10.0.sh 1.2.3

# Install or update the latest release of a GitHub-hosted service
cd raspberry-pi
bash ./start-service.sh owner/repository

# Register the deployed service with systemd
sudo bash ./install-service.sh repository

# Install or update the latest Rust release of a GitHub-hosted service (for example, tunnelkeeper)
bash ./start-service.sh hmlendea/tunnelkeeper
```

The .NET 10 release script executes two runtime publishes concurrently by default. `PUBLISH_CONCURRENCY` accepts any positive integer, although values greater than the available processor and memory capacity can reduce performance.

### Examples

```bash
# Deploy an ASP.NET Core release that should listen on port 8080
cd raspberry-pi
bash ./start-service.sh owner/web-service 8080
sudo bash ./install-service.sh web-service 8080
```

## ⌨️ Command Reference

| Command | Description |
|---------|-------------|
| `bash ./raspberry-pi/start-service.sh <repository-or-owner/repository> [port] [args...]` | Downloads the latest compatible GitHub release asset into a staging directory, validates it, atomically installs it over the current version, optionally patches `appsettings*.json`, and launches the application. |
| `sudo bash ./raspberry-pi/install-service.sh <service-name> [args...]` | Creates or refreshes a `systemd` unit that executes `start-service.sh` for the named service. |
| `bash ./release/dotnet/<dotnet-version>.sh <version>` | Publishes a self-contained .NET release for the runtime identifiers encoded in the selected script. |

## ⚠️ Known Limitations

- The deployment workflow expects GitHub releases tagged as `v<version>` and Linux assets whose names either match `<repository>_<version>_<platform>.zip`, `<repository>_<version>_<platform>.tar.gz`, or `<repository>_<version>_<platform>.tgz`, contain Linux and architecture markers, or contain a Rust target triple such as `x86_64-unknown-linux-gnu`, `aarch64-unknown-linux-gnu`, or `armv7-unknown-linux-gnueabihf`.
- The .NET release scripts assume the current repository contains a `.sln`, `.slnx`, or `.csproj` layout that can be resolved automatically.

## 🖥️ System Requirements

| Component | Minimum | Recommended |
|-----------|---------|-------------|
| Operating system | Linux | Raspberry Pi OS or another `systemd`-based Linux distribution for service deployment |
| Shell environment | Bash | Bash with `sudo` access |
| Core utilities | `git`, `curl`, `wget`, `unzip`, `zip`, `jq`, `find`, `sed`, `awk` | Current distribution packages |
| .NET SDK | Matching SDK for the selected release script and target project | Current supported SDK that matches the application being packaged |

## 📦 Installation

### Installation From Source

```bash
git clone https://github.com/hmlendea/deployment-scripts.git
cd deployment-scripts
chmod +x raspberry-pi/*.sh release/dotnet/*.sh
```

## ⚙️ Configuration

The Raspberry Pi deployment scripts read a small local configuration file and, for .NET services, can optionally apply post-deployment settings substitutions from a CSV file stored in the deployment root directory.

### Configuration Files

| File | Scope | Purpose |
|------|-------|---------|
| `raspberry-pi/config.conf` | Host-local | Declares the deployment root directory and default GitHub credentials used for release discovery and downloads. |
| `<DeploymentRootDirectory>/appsettings.csv` | Deployment root | Defines optional substitutions that are applied to `appsettings*.json` files after a service package is unpacked. |

Each `appsettings.csv` row uses the format `application,mode,key,value`. The supported modes are:

| Mode | Key format | Description |
|------|------------|-------------|
| `by-key` | JSON property name | Replaces values for matching property names. |
| `by-path` | Dot-separated JSON path, such as `settings.maxRetries` | Replaces a string value at the nested path. Numeric path segments address array elements, such as `settings.allowedScopes.0`. |
| `by-path-json` | Dot-separated JSON path, such as `settings.allowedScopes` | Replaces a value with parsed JSON, including arrays, objects, booleans, and numbers. |
| `by-val` | JSON value | Replaces matching values. |

For example, `ALL,by-path,settings.maxRetries,123` sets `settings.maxRetries` to the string value `123`, while `ALL,by-path-json,settings.allowedScopes,["memories","openid"]` sets an array.

### Settings

The subsequent settings are recognised:
| Section | Key | Type | Default | Required | Description |
|---------|-----|------|---------|----------|-------------|
| — | `DeploymentRootDirectory` | `string` | `—` | Yes | Root directory under which deployed services, temporary files, and generated launchers are stored. |
| — | `GitHubUsername` | `string` | `—` | Yes | Default GitHub owner used when `start-service.sh` is invoked with only a repository name. |
| — | `GitHubAccessToken` | `string` | `empty` | No | Optional token used for authenticated GitHub API requests and asset downloads. It is passed to `curl` through its configuration on standard input, never through process arguments, so it is not visible via `ps` or `systemctl status`. |

## 🧩 Compatibility

| Component | Supported Versions | Notes |
|-----------|--------------------|-------|
| .NET release packaging scripts | 2.2, 3.1, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0 | Each script targets a specific packaging workflow and publishes for multiple runtime identifiers. |
| Deployment host architectures | `x86_64`, `aarch64`, `arm` | `start-service.sh` selects `linux-x64`, `linux-arm64`, or `linux-arm` assets based on the detected CPU architecture. |
| Rust release artefacts | Cargo binary releases | `start-service.sh` extracts `.zip`, `.tar.gz`, `.tgz`, and `.tar` archives (for example, `tunnelkeeper_<version>_linux-arm64.tar.gz`), locates the executable at the package root or under `target/<triple>/release/`, and classifies binaries embedding `/rustc/` compiler paths as `RUST`. |

## 🗂️ Project Structure

The repository is organised by deployment scenario rather than by programming language or application.

### Directories

| Directory | Purpose |
|-----------|---------|
| `raspberry-pi/` | Service deployment and `systemd` registration scripts for Raspberry Pi and similar Linux hosts. |
| `release/dotnet/` | Version-specific .NET release packaging scripts for generating self-contained artefacts. |

## 🚢 Deployment

The deployment workflow is intended for Linux hosts that retrieve published GitHub release artefacts and execute them as services.

1. Create `raspberry-pi/config.conf` with at least `DeploymentRootDirectory` and `GitHubUsername`.
2. Optionally create `<DeploymentRootDirectory>/appsettings.csv` if deployed .NET applications require post-deployment configuration substitution.
3. Run `bash ./raspberry-pi/start-service.sh owner/repository [port]` to download the latest compatible artefact, unpack it, and generate a launcher.
4. Run `sudo bash ./raspberry-pi/install-service.sh <service-name> [args...]` to register or refresh the corresponding `systemd` service.

## 🔄 Continuous Integration

The [Bash syntax validation workflow](.github/workflows/bash.yml) executes `bash -n` for every `*.sh` file on pull requests, pushes to `master`, and manual dispatches.

## 🤝 Contributing

You are welcome to submit any suggestion, feedback, or modification to this project.

When doing so, please:
- Maintain cross-platform compatibility
- Submit focused pull requests that conform to the existing code style
- Maintain your branch synchronised with `master`
- Revise the documentation when functionality changes
- Raise a new [issue](https://github.com/hmlendea/deployment-scripts/issues) for problems or suggestions

## 💝 Project Engagement

Discovered a problem or have a suggestion? [Open an issue](https://github.com/hmlendea/deployment-scripts/issues)!

If you find this project useful, consider [funding it](https://hmlendea.go.ro/funding) or starring ⭐️ it on GitHub!

[![Donate](https://raw.githubusercontent.com/hmlendea/readme-assets/master/donate_generic.png)](https://hmlendea.go.ro/funding)

## 📄 License

This project is being distributed under the `GNU General Public License v3.0`.
See [LICENSE](./LICENSE) for further information.
