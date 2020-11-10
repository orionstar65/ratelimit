#!/bin/bash

# Exit if any of the intermediate steps fail
set -e

export BASE_REPO_NAME=ratelimit
export IMAGES=ratelimit

if [ -n "${BITBUCKET_BUILD_NUMBER}" ]; then
    # use relative path to local clone of docker-images repo
    docker-images/docker-build.sh
else
    # use relative path to local clone of docker-images repo
    ../docker-images/docker-build.sh
fi
