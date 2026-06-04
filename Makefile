SHELL := /bin/bash

.PHONY: auth
auth:	## Use GKE to authenticate with our helm repository
	gcloud auth application-default print-access-token | helm registry login -u oauth2accesstoken --password-stdin https://us-docker.pkg.dev

.PHONY: show-tags
show-tags:
	@git fetch --tags
	@git tag | grep -v origin | sort -V

.PHONY: version
version:
	build-system/set-version.sh

.PHONY: increment-build
increment-build:
	build-system/increment-build.sh

.PHONY: helm-clean
helm-clean:
	@cd helm; make clean
.PHONY: helm-version
helm-version:
	@cd helm; make version
.PHONY: helm-build
helm-build:
	@cd helm; make build
.PHONY: helm-push
helm-push:
	@cd helm; make push
.PHONY: helm
helm: auth
	@cd helm; make version build

.PHONY: build-img
build-img:
	IMAGES=ratelimit DOCKER_ENDPOINT=us-docker.pkg.dev DOCKER_BUILDKIT=0 build-system/docker-build.sh
