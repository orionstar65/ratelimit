#!/bin/bash
# Common script for running container image builds w/ standard semantic versioning tags and pushing to Google Container Registry (GCR)

# Tooling Requirements:
# * bash
# * gcloud
# * docker
# * set-version.sh

# Exit if any of the intermediate steps fail
set -e


# https://support.atlassian.com/bitbucket-cloud/docs/run-docker-commands-in-bitbucket-pipelines/#Docker-BuildKit-restrictions
export DOCKER_BUILDKIT=0
export REGISTRY_WRITE_PORT=5443

# Use Bash source if exists for source in bash, else fallback
if [ -n "${BASH_SOURCE}" ]; then
    SCRIPT_PATH=$(dirname $(realpath "${BASH_SOURCE[0]}"))
else
    SCRIPT_PATH=$(dirname $(realpath "$0"))
fi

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

# local_registry_is_active will return a zero status code if the local registry
# is running, otherwise it returns false.
local_registry_is_active() {
    curl -s -o /dev/null -w "%{http_code}" https://localhost:5443/v2/
}

build_target=${1}

# Compute the version for the tag
source ${SCRIPT_PATH}/set-version.sh

if [ -n "${GCLOUD_API_KEYFILE}" ]; then
    # Configure gcloud
    echo "${GCLOUD_API_KEYFILE}" | base64 --decode > ${SCRIPT_PATH}/gcloud.json
    gcloud auth activate-service-account --key-file ${SCRIPT_PATH}/gcloud.json
    gcloud auth configure-docker "us-docker.pkg.dev"
    gcloud config set project "${GCLOUD_PROJECT}"
fi

# build_and_push_docker builds the specified target belonging to the optionally
# specified dockefile_location.
#
# If a dockerfile_location is specified, the target's Dockerfile will be
# assumed to be at ${dockerfile_location}/Dockerfile or
# ${dockerfile_location/${target}.Dockerfile.
#
# If only a target is specified, the target's Dockerfile will be assumed to be
# at ${target}/Dockerfile or ${target}/${target}.Dockerfile.
#
# If the BITBUCKET_BUILD_NUMBER is defined, docker will build and push the
# image to gcloud. Otherwise, a local build will be created.
build_and_push_docker() {
    target=${1}
    if [ -z ${target} ]; then
      printf '%s\n' "no target provided to build_and_push_docker" >&2
      return
    fi
    dockerfile_location=${2}

    directory_context=.
    if [ -n "${DOCKER_DIRECTORY_CONTEXT}" ]; then
        directory_context="${DOCKER_DIRECTORY_CONTEXT}"
    fi

    if [ ! -z ${dockerfile_location} ]; then
        dockerfile="${PWD}/${dockerfile_location}/${target}.Dockerfile"
        if [ ! -f "${dockerfile}" ]; then
          printf '%s - %s\n' "${dockerfile}" "no Dockerfile found" >&2
          return
        fi
    else
        dockerfile="${PWD}/${target}/Dockerfile"
        if [ ! -f "${dockerfile}" ]; then
          dockerfile="${PWD}/${target}.Dockerfile"
          if [ ! -f "${dockerfile}" ]; then
            printf '%s - %s\n' "${dockerfile}" "no Dockerfile found" >&2
            return
          fi
        fi
    fi

    msg "Dockerfile: ${dockerfile}, Image: ${target}:${DOCKER_TAG}"

    if [ "${DOCKER_ENDPOINT}" == "${GCR_ENDPOINT}" ]; then
        # Format for GCR repository
        IMAGE_PATH_PREFIX="/${GCLOUD_PROJECT:=operations-214718}/${target}"
    else
        # Assume it is GAR otherwise, which needs the repository name ("pryon") as well
        IMAGE_PATH_PREFIX="/${GCLOUD_PROJECT:=operations-214718}/pryon/${target}"
    fi

    # Initialize array to store Docker build arguments
    declare -a dockerBuildArgs

    # Specify Dockerfile path for the build
    dockerBuildArgs+=("-f" "${dockerfile}")
    # Ensure consistent architecture targeting across platforms
    dockerBuildArgs+=("--platform" "linux/amd64")
    # Track build metadata through Docker labels
    dockerBuildArgs+=("--label" "dockerfile=${dockerfile}")     # Store source Dockerfile reference
    dockerBuildArgs+=("--label" "built_at=$(date -u)")          # Record build timestamp in UTC
    dockerBuildArgs+=("--label" "docker_tag=${DOCKER_TAG}")     # Capture target image tag
    dockerBuildArgs+=("--label" "git_repo=${REPO}")             # Document source repository
    dockerBuildArgs+=("--label" "git_branch=${BRANCH}")         # Track branch information
    dockerBuildArgs+=("--label" "git_commit=$(git rev-parse HEAD)") # Store exact commit hash

    # Some of the React image builds require the `GCLOUD_TOKEN` build argument.
    # We use `SET_GCLOUD_TOKEN_BUILD_ARG` to tell this script to generate and add it
    if [ -n "${SET_GCLOUD_TOKEN_BUILD_ARG}" ]; then
        gcloud auth print-access-token > ui-gcloud.json
        GCLOUD_TOKEN=$(cat ui-gcloud.json)
        dockerBuildArgs+=("--build-arg" "GCLOUD_TOKEN=${GCLOUD_TOKEN}")
    fi

    if [ -n "${BITBUCKET_BUILD_NUMBER}" ]; then
        IMAGE_PATH="${DOCKER_ENDPOINT}${IMAGE_PATH_PREFIX}:${DOCKER_TAG}"
        
        # Bitbucket build
        docker build -t "${IMAGE_PATH}" "${directory_context}" \
            --label image_path="${IMAGE_PATH}" \
            --label build_by=pipeline \
            "${dockerBuildArgs[@]}"
        check_return
        docker push ${IMAGE_PATH}
        check_return

        # dump our image path so that we can scan it with trivy.
        echo ${IMAGE_PATH} > image_path

        if [ "${BRANCH}" == "main" ]; then
            # Tag most recent main branch build with "latest"
            LATEST_IMAGE_PATH="${DOCKER_ENDPOINT}${IMAGE_PATH_PREFIX}:latest"
        elif [ -n "${IS_RELEASE_BRANCH}" ] && [ ${IS_RELEASE_BRANCH} -eq 1 ]; then
            # Tag most recent release branch build with <branch>-latest. $BRANCH will have the "release/" portion stripped away.
            LATEST_IMAGE_PATH="${DOCKER_ENDPOINT}${IMAGE_PATH_PREFIX}:${BRANCH}-latest"
        fi

        if [ -n "${LATEST_IMAGE_PATH}" ]; then
            # Add the latest or ${BRANCH}-latest tag in GAR.
            gcloud artifacts docker tags add "${IMAGE_PATH}" "${LATEST_IMAGE_PATH}"
        fi
    else
        # Local build is always tagged "workstation-build" for simplicity and clarity.  To activate, just rebuild and delete pod(s).
        IMAGE_PATH="${target}:${DOCKER_TAG}"
        LATEST_IMAGE_PATH="${DOCKER_ENDPOINT}:${REGISTRY_WRITE_PORT}${IMAGE_PATH_PREFIX}-local:latest"
        docker build \
            -t "${IMAGE_PATH}" \
            -t "${LATEST_IMAGE_PATH}"\
            "${directory_context}" \
            --label image_path="${IMAGE_PATH}" \
            --label build_by="$(whoami)" \
            "${dockerBuildArgs[@]}"
        check_return
        if [ "${SQUASH_IMAGE}" == "true" ]; then
            msg "Squashing the image layers"
            pip install docker-squash
            check_return
            docker-squash -t ${IMAGE_PATH}-squashed ${IMAGE_PATH}
            check_return
            docker image rm ${IMAGE_PATH}
            check_return
            docker image tag ${IMAGE_PATH}-squashed ${IMAGE_PATH}
            check_return
            docker images
        fi
        check_return
        if local_registry_is_active; then
            docker push "${LATEST_IMAGE_PATH}"
            check_return
        fi
    fi   
}

for image in $IMAGES; do
    if [ "${build_target}" = "${image}" ] || [ -z "${build_target}" ]; then
        echo "building ${image} base image"

        # If the DOCKERFILE_LOCATION envvar is set, pass this to
        # build_and_push_docker. This allows more flexibility in where a
        # repository keeps its Dockerfiles.
        if [ ! -z $DOCKERFILE_LOCATION ];  then
          build_and_push_docker ${image} $DOCKERFILE_LOCATION
          continue
        fi

        # Build the target specified. If the DOCKERFILE_LOCATION envvar is not
        # defined, it is assumed that Dockerfile will exist in a directory
        # with same name as the target.
        build_and_push_docker ${image}
    fi
done
