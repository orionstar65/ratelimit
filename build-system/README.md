# Container Build Script

A standardized tool for building and deploying container images to Google Container Registry (GCR) with semantic versioning support.

## Table of Contents

- [External Repository Usage](#external-repository-usage)
- [Features](#features)
- [Requirements](#requirements)
- [Setup](#setup)
- [Usage](#usage)
- [Environment Variables](#environment-variables)
- [](#build-process)Build Process

## External Repository Usage
READ-ONLY files

This directory is a local copy of the reference build system.
Changes MUST be made in the original repo found here:
https://bitbucket.org/pryoninc/build-reference/src/main/

Then be re-distributed (manually copied) to all repositories that build docker containers.


## Features

- Semantic versioning support for container images
- Google Container Registry integration
- Local development environment support
- Build metadata tracking through Docker labels
- Security scanning with Snyk
- Image optimization with squash option
- UTC timestamp logging

## Requirements

- Bash shell
- Google Cloud CLI (`gcloud`)
- Docker engine
- `set-version.sh` companion script
- Python 3 (for security scanning)

## Setup

1. Install required tools:
```bash
# Install Docker
curl -fsSL https://get.docker.com | sh

# Install Google Cloud SDK
curl https://sdk.cloud.google.com | bash

# Install Python 3
sudo apt-get update && sudo apt-get install python3
```


2. Configure authentication:
```bash
# Create service account key file
export GCLOUD_API_KEYFILE="path/to/service-key.json"

# Authenticate with GCP
gcloud auth configure-docker us-docker.pkg.dev
```


## Usage

Basic usage:

```bash
./container-build.sh [target]
```

Parameters:

- `target`: Optional build target name (defaults to all targets in IMAGES)

Example:

```bash
# Build single target
./container-build.sh api

# Build all targets
./container-build.sh
```

## Environment Variables

| Variable | Purpose | Required |
| --- | --- | --- |
| `GCLOUD_API_KEYFILE` | Path to GCP service account key | Yes |
| `GCLOUD_PROJECT` | GCP project ID | Yes |
| `DOCKER_ENDPOINT` | Registry endpoint URL | No |
| `DOCKER_TAG` | Image tag name | No |
| `DOCKERFILE_LOCATION` | Custom Dockerfile location | No |
| `DOCKER_DIRECTORY_CONTEXT` | Build context directory | No |
| `SNYK_ORG` | Snyk organization ID | No |
| `SNYK_MONITOR_BRANCH` | Enable/disable Snyk monitoring | No |
| `SET_GCLOUD_TOKEN_BUILD_ARG` |	Enables automatic generation of GCLOUD_TOKEN build argument for legacy React image builds |	No |
| `SQUASH_IMAGE` | Enable image layer squashing | No |

## Build Process

The script follows this workflow:

1. Authentication setup
2. Version computation
3. Docker build with metadata labels
4. Push to registry
5. Security scanning (if enabled)
6. Tag management
