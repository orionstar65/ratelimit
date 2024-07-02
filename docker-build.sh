#!/bin/bash
# common script for running container image builds w/ standard semantic versioning tags and pushing to Google Container Registry (GCRå)

# Exit if any of the intermediate steps fail
set -e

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

msg "PWD is ${PWD}"

build_target=${1}

# This is used to determine if a fork of repo is being built or the base repo itself.  Repos reusing this script should set this to BITBUCKET_REPO_SLUG
if [ -z "${BASE_REPO_NAME}" ]; then
    BASE_REPO_NAME="docker-images"
fi

# support all 5 parts of https://semver.org/
# note that docker image tags do not support "+" so instead we'll use "-" as a separator between prerelease and metadata instead
# https://docs.docker.com/engine/reference/commandline/tag/
# https://github.com/docker/distribution/issues/1201
SEMVER_MAJOR=0
SEMVER_MINOR=1
# if semver patch number is undefined then assume zero
if [ -z "${SEMVER_PATCH}" ]; then
    SEMVER_PATCH=0
fi

# e.g. google-tts-golang:0.1.0-master.123 (master branch build 123) or
#      google-tts-golang:0.1.0-fork.feat-branch-name.567 (feat-branch-name build 567)
#      google-tts-golang:0.1.0-fork.pryon-entrypoint-luke.master.890 (pryon-entrypoint-fork master branch build 890)
#      per semver, "master" will always have precedence over "fork"
BRANCH=$(git rev-parse --abbrev-ref HEAD)
REPO=$(basename "$(git rev-parse --show-toplevel)")
if [ -n "${BITBUCKET_BUILD_NUMBER}" ]; then
    BRANCH=${BITBUCKET_BRANCH}
    REPO=${BITBUCKET_REPO_SLUG}
fi

# setup prerelease value
SEMVER_PRERELEASE=master
if [ "${BRANCH}" != "master" ]; then
    if [ "${BRANCH}" != "main" ]; then
        SEMVER_PRERELEASE=fork.${BRANCH}
    else
        SEMVER_PRERELEASE=main
    fi
fi
if [ "${REPO}" != "${BASE_REPO_NAME}" ]; then
    SEMVER_PRERELEASE=fork.${REPO}.${BRANCH}
fi
if [ -n "${BITBUCKET_BUILD_NUMBER}" ]; then
    SEMVER_PRERELEASE=${SEMVER_PRERELEASE}.${BITBUCKET_BUILD_NUMBER}
fi

SEMVER3=${SEMVER_MAJOR}.${SEMVER_MINOR}.${SEMVER_PATCH}
SEMVER4=${SEMVER3}-${SEMVER_PRERELEASE}

# Default to Google Artifact Registry, allow opt-in for Google Container Registry via env var
GCR_ENDPOINT="us.gcr.io"
GAR_ENDPOINT="us-docker.pkg.dev"
if [ -z ${DOCKER_ENDPOINT} ]; then
    DOCKER_ENDPOINT=${GAR_ENDPOINT}
fi

# If running from a Bitbucket pipeline, publish docker images w/ 4 part semver to our GCP project.
# Otherwise, create images in local docker registry.
if [ -n "${BITBUCKET_BUILD_NUMBER}" ]; then
    # Configure gcloud
    echo "${GCLOUD_API_KEYFILE}" | base64 --decode > gcloud.json
    gcloud auth activate-service-account --key-file gcloud.json
    gcloud auth configure-docker "${DOCKER_ENDPOINT}"
    if [ "${DOCKER_ENDPOINT}" != "${GCR_ENDPOINT}" ]; then
        # Make sure we always auth to GCR since some images still need old base images from it
        gcloud auth configure-docker "${GCR_ENDPOINT}"
    fi
    gcloud config set project "${GCLOUD_PROJECT}"

    DOCKER_TAG=${SEMVER4}
else
    # Local build is always tagged "workstation-build" for simplicity and clarity.  To activate, just rebuild and delete pod(s).
    DOCKER_TAG=workstation-build
fi

export BASE_REPO_NAME
export BRANCH
export REPO
export SEMVER4
export DOCKER_TAG
msg "BASE_REPO_NAME is ${BASE_REPO_NAME}"
msg "BRANCH is ${BRANCH}"
msg "REPO is ${REPO}"
msg "SEMVER4 is ${SEMVER4}"
msg "DOCKER_TAG is ${DOCKER_TAG}"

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

    # see https://github.com/RedCoolBeans/dockerlint - running informational only for now but may switch to treat warnings as errors
    docker run -i --rm -v "${dockerfile}":/Dockerfile:ro redcoolbeans/dockerlint

    gcloud auth print-access-token > ui-gcloud.json
    GCLOUD_TOKEN=$(cat ui-gcloud.json)

    if [ -n "${BITBUCKET_BUILD_NUMBER}" ]; then
        # Bitbucket build
        if [ "${DOCKER_ENDPOINT}" == "${GCR_ENDPOINT}" ]; then
            # Format for GCR repository
            IMAGE_PRE_PATH="${DOCKER_ENDPOINT}/${GCLOUD_PROJECT}/${target}"
        else
            # Assume it is GAR otherwise, which needs the repository name ("pryon") as well
            IMAGE_PRE_PATH="${DOCKER_ENDPOINT}/${GCLOUD_PROJECT}/pryon/${target}"
        fi
        IMAGE_PATH="${IMAGE_PRE_PATH}:${DOCKER_TAG}"
        docker build -t ${IMAGE_PATH} -f "${dockerfile}" "${directory_context}" --platform linux/amd64 \
            --build-arg IMAGE_SRC_ARG="${IMAGE_PATH}" \
            --build-arg SRC_DIR_ARG="${dockerfile_location}" \
            --build-arg BUILT_BY_ARG=bitbucket-pipeline \
            --build-arg BUILT_AT_ARG="$(date -u '+%F %T.%3N')" \
            --build-arg SEMVER_ARG=${DOCKER_TAG} \
            --build-arg GIT_REPO_ARG="${REPO}" \
            --build-arg GIT_BRANCH_ARG="${BRANCH}" \
            --build-arg GIT_COMMIT_ARG="$(git rev-parse HEAD)" \
            --build-arg GIT_STATUS_ARG="$(git status -s)" \
            --build-arg GCLOUD_TOKEN="${GCLOUD_TOKEN}"
        check_return
        docker push ${IMAGE_PATH}
        check_return

        # dump our image path so that we can scan it with trivy.
        echo ${IMAGE_PATH} > image_path

        # Additionally tags most recent build with "latest"
        if [ "${BRANCH}" = "master" ] || [ "${BRANCH}" = "main" ]; then
            gcloud artifacts docker tags add "${IMAGE_PATH}" "${IMAGE_PRE_PATH}:latest"
        fi
    else
        # Local build is always tagged "workstation-build" for simplicity and clarity.  To activate, just rebuild and delete pod(s).
        docker build -t "${target}:${DOCKER_TAG}" -f "${dockerfile}" "${directory_context}" --platform linux/amd64 \
            --build-arg IMAGE_SRC_ARG="$(hostname)/${target}:${DOCKER_TAG}" \
            --build-arg SRC_DIR_ARG="${dockerfile_location}" \
            --build-arg BUILT_BY_ARG="$(whoami)" \
            --build-arg BUILT_AT_ARG="$(date -u '+%F %T.%3N')" \
            --build-arg SEMVER_ARG=${DOCKER_TAG} \
            --build-arg GIT_REPO_ARG="${REPO}" \
            --build-arg GIT_BRANCH_ARG="${BRANCH}" \
            --build-arg GIT_COMMIT_ARG="$(git rev-parse HEAD)" \
            --build-arg GIT_STATUS_ARG="$(git status -s)" \
            --build-arg GCLOUD_TOKEN="${GCLOUD_TOKEN}"
        check_return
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
