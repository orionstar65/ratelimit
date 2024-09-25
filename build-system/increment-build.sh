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

# print messages with UTC timestamp prefix w/ millisec granularity
msg() {
    echo >&2 -e "$(date -u "+%F %T.%3N")" "$@"
}

# Main branch tip development if SEMVER_MINOR is NOT set
if [ -z "${SEMVER_MINOR}" ]; then
    BRANCH_TYPE=DEVELOPMENT
    # NOTE: Sort based on semver with and use -V to make v0.10.0 sorted after v0.9.0
    CUR_GIT_TAG=$(git tag -l "v${SEMVER_MAJOR}.*.0" | sort -V | tail -n1)
    git_tag_minor=`echo $CUR_GIT_TAG | cut -d. -f2`
    git_tag_patch=`echo $CUR_GIT_TAG | cut -d. -f3`
    NEW_GIT_TAG="v${SEMVER_MAJOR}.$((git_tag_minor+1)).${git_tag_patch}"
else
    # Support Release branch if SEMVER_MINOR is set
    BRANCH_TYPE=RELEASE
    # NOTE: Sort based on semver with and use -V to make v0.10.0 sorted after v0.9.0
    CUR_GIT_TAG=$(git tag -l "v${SEMVER_MAJOR}.${SEMVER_MINOR}.*" | sort -V | tail -n1)
    git_tag_patch=`echo $CUR_GIT_TAG | cut -d. -f3`
    NEW_GIT_TAG="v${SEMVER_MAJOR}.${SEMVER_MINOR}.$((git_tag_patch+1))"
fi

if [ -z "${NEW_GIT_TAG}" ]; then
    msg "Failed to compute NEW_GIT_TAG"
    exit 1
fi

DATE_TIME_NOW=$(date -u "+%F %T.%3N")
GIT_COMMIT_ARG="$(git rev-parse HEAD)"
COMMIT_MSG="branch-type:${BRANCH_TYPE} version:${NEW_GIT_TAG} date-time:${DATE_TIME_NOW} commit-hash:${GIT_COMMIT_ARG}"
msg "${COMMIT_MSG}"

git tag -a ${NEW_GIT_TAG} -m "${COMMIT_MSG}"
git push origin ${NEW_GIT_TAG}