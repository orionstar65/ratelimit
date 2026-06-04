#!/bin/bash

# Tooling Requirements:
# * bash
# * git

# Exit if any of the intermediate steps fail
set -e

# Use Bash source if exists for source in bash, else fallback
if [ -n "${BASH_SOURCE}" ]; then
	SCRIPT_PATH=$(dirname $(realpath "${BASH_SOURCE[0]}"))
else
	SCRIPT_PATH=$(dirname $(realpath "$0"))
fi

# Load the anchor MAJOR and if on a support release branch MINOR version parts
source ${SCRIPT_PATH}/../build-system.env

# https://support.atlassian.com/bitbucket-cloud/docs/run-docker-commands-in-bitbucket-pipelines/#Docker-BuildKit-restrictions
export DOCKER_BUILDKIT=0

check_return() {
    retval=$?
    if [ $retval -ne 0 ]; then
        echo "Error: $retval"
        exit $retval
    fi
}

# print messages with UTC timestamp prefix w/ millisec granularity
msg() {
    echo >&2 -e "$(date -u "+%F %T.%3N")" "$@"
}

# support all 5 parts of https://semver.org/
# note that docker image tags do not support "+" so instead we'll use "-" as a separator between prerelease and metadata instead
# Docker/OCI tags only allow [a-zA-Z0-9._-]; branch names may contain "/" (e.g. fix/foo) which must not appear in the tag or image references break
# https://docs.docker.com/engine/reference/commandline/tag/
# https://github.com/docker/distribution/issues/1201
#
# Follow RFC for Pryon Versioning
# https://pryoninc.atlassian.net/wiki/spaces/PCS/pages/2164588597/RFC+Support+Release+Versioning+of+Software+Artifacts

# NOTE: Sort based on semver with and use -V to make v0.10.0 sorted after v0.9.0
CUR_GIT_TAG=$(git tag -l "v${SEMVER_MAJOR}.*.0" | sort -V | tail -n1)
# Main branch tip development if SEMVER_MINOR is NOT set
if [ -z "${SEMVER_MINOR}" ]; then
    git_tag_minor=`echo $CUR_GIT_TAG | cut -d. -f2`
    if [ "${git_tag_minor}" == "" ]; then
        git_tag_minor=0
    fi
    git_tag_patch=`echo $CUR_GIT_TAG | cut -d. -f3`
    if [ "${git_tag_patch}" == "" ]; then
        git_tag_patch=0
    fi
    SEMVER_MINOR=${git_tag_minor}
    SEMVER_PATCH=${git_tag_patch}
else
    # Support Release branch if SEMVER_MINOR is set
    CUR_GIT_TAG=$(git tag -l "v${SEMVER_MAJOR}.${SEMVER_MINOR}.*" | sort -V | tail -n1)
    git_tag_patch=`echo $CUR_GIT_TAG | cut -d. -f3`
    git_tag_patch=`echo $CUR_GIT_TAG | cut -d. -f3`
    if [ "${git_tag_patch}" == "" ]; then
        git_tag_patch=1
    fi
    SEMVER_PATCH=${git_tag_patch}
fi

if [ "${CUR_GIT_TAG}" == "" ]; then
    CUR_GIT_TAG="MISSING"
fi

# e.g. google-tts-golang:0.1.0-main.123 (main branch build 123) or
#      google-tts-golang:0.1.0-fork.feat-branch-name.567 (feat-branch-name build 567)
#      google-tts-golang:0.1.0-fork.pryon-entrypoint-luke.main.890 (pryon-entrypoint-fork main branch build 890)
#      per semver, "main" will always have precedence over "fork"
BRANCH=$(git rev-parse --abbrev-ref HEAD)
if [ -n "${BITBUCKET_BRANCH}" ]; then
    BRANCH="${BITBUCKET_BRANCH}"
fi

# Convert branch to lowercase for downstream references
BRANCH=$(echo $BRANCH | tr '[:upper:]' '[:lower:]')

IS_RELEASE_BRANCH=0
if [[ "${BRANCH}" = release/* ]]; then
    IS_RELEASE_BRANCH=1
fi

# For release branches strip off the prefix for 'release/'
BRANCH=${BRANCH#"release/"}

REPO=$(basename "$(git rev-parse --show-toplevel)")
if [ -n "${BITBUCKET_BUILD_NUMBER}" ]; then
    REPO=${BITBUCKET_REPO_SLUG}
fi

# setup prerelease value
if [ "${BRANCH}" != "main" ] && [[ ${BRANCH} != rel-* ]]; then
    SEMVER_PRERELEASE=fork.${BRANCH}
else
    SEMVER_PRERELEASE=${BRANCH}
fi

# Detect and set BASE_REPO_NAME e.g. 'build-reference'
BASE_REPO_NAME=$(basename $(git config --get remote.origin.url | sed -e 's/^git@.*:\([[:graph:]]*\).git/\1/'))
export BASE_REPO_NAME

if [ "${REPO}" != "${BASE_REPO_NAME}" ]; then
    SEMVER_PRERELEASE=fork.${REPO}.${BRANCH}
fi

SEMVER_BUILD=0
if [ -n "${BITBUCKET_BUILD_NUMBER}" ]; then
    SEMVER_BUILD=${BITBUCKET_BUILD_NUMBER}
    SEMVER_PRERELEASE=${SEMVER_PRERELEASE}.${BITBUCKET_BUILD_NUMBER}
fi

SEMVER3=${SEMVER_MAJOR}.${SEMVER_MINOR}.${SEMVER_PATCH}
SEMVER4=${SEMVER3}-${SEMVER_PRERELEASE}
GIT_TAG_VER=v${SEMVER3}.${SEMVER_BUILD}

# If running from a Bitbucket pipeline, publish docker images w/ 4 part semver to our GCP project.
# Otherwise, create images in local docker registry.
if [ -n "${BITBUCKET_BUILD_NUMBER}" ]; then
    DOCKER_TAG=${SEMVER4}
    # Sanitize: SEMVER_PRERELEASE embeds BRANCH; '/' and other chars are invalid in tags and break "registry/repo:tag".
    DOCKER_TAG=$(printf '%s' "${DOCKER_TAG}" | sed 's/[^a-zA-Z0-9._-]/-/g' | tr -s '-' | sed 's/^-*//;s/-*$//')
else
    # Local build is always tagged "workstation-build" for simplicity and clarity.  To activate, just rebuild and delete pod(s).
    DOCKER_TAG=workstation-build
fi

if [ -n "${BITBUCKET_BUILD_NUMBER}" ]; then
    # Helm pipelines will follow two paths so we can GC the artifact registry based on the '-fork' part of the version for feature branches, both local and pipeline
    if [ "${BRANCH}" != "main" ] && [[ ${BRANCH} != rel-* ]]; then
        # Helm does not like symbols in the 'alpha tag' part of the version so strip them out
        SEMVER_PRERELEASE_NO_SYMBOLS=${SEMVER_PRERELEASE//[^[:alnum:]]/}
        HELM_TAG=${SEMVER3}-${SEMVER_PRERELEASE_NO_SYMBOLS}
    else
        # Helm only takes a SemVer with MAJOR.MINOR.PATCH-ALPHA format
        HELM_TAG=${SEMVER3}-${SEMVER_BUILD}
    fi
else
    # Helm does not like symbols in the 'alpha tag' part of the version so strip them out
    SEMVER_PRERELEASE_NO_SYMBOLS=${SEMVER_PRERELEASE//[^[:alnum:]]/}
    HELM_TAG=${SEMVER3}-${SEMVER_PRERELEASE_NO_SYMBOLS}
fi

# Compute version without 'v' prefix that is on the git tag
BUILD_VERSION=${GIT_TAG_VER#"v"}

if [ -z "${BASE_REPO_NAME}" ]; then
    echo "FAILED to set BASE_REPO_NAME=${BASE_REPO_NAME}"
    exit 1
fi
if [ -z "${BRANCH}" ]; then
    echo "FAILED to set BRANCH=${BRANCH}"
    exit 1
fi
if [ -z "$REPO" ]; then
    echo "FAILED to set REPO=${REPO}"
    exit 1
fi
if [ -z "$SEMVER4" ]; then
    echo "FAILED to set SEMVER4=${SEMVER4}"
    exit 1
fi
if [ -z "$DOCKER_TAG" ]; then
    echo "FAILED to set DOCKER_TAG=${DOCKER_TAG}"
    exit 1
fi
if [ -z "$HELM_TAG" ]; then
    echo "FAILED to set HELM_TAG=${HELM_TAG}"
    exit 1
fi
if [ -z "$GIT_TAG_VER" ]; then
    echo "FAILED to set GIT_TAG_VER=${GIT_TAG_VER}"
    exit 1
fi

export BASE_REPO_NAME
export IS_RELEASE_BRANCH
export BRANCH
export REPO
export SEMVER4
export DOCKER_TAG
export HELM_TAG
export GIT_TAG_VER
export BUILD_VERSION
if [ -z $SET_VERSION_QUIET ]; then
    msg "           PWD: ${PWD}"
    msg "BASE_REPO_NAME: ${BASE_REPO_NAME}"
    msg "   CUR_GIT_TAG: ${CUR_GIT_TAG}"
    msg "        BRANCH: ${BRANCH}"
    msg "          REPO: ${REPO}"
    msg "       SEMVER4: ${SEMVER4}"
    msg "    DOCKER_TAG: ${DOCKER_TAG}"
    msg "      HELM_TAG: ${HELM_TAG}"
    msg "   GIT_TAG_VER: ${GIT_TAG_VER}"
    msg " BUILD_VERSION: ${BUILD_VERSION}"
fi
